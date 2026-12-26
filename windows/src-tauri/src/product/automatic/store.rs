use super::super::files::{write_backup, MAX_BACKUP};
use crate::{
    db::{
        backup::Backup,
        models::{Id, Timestamp},
        Database,
    },
    settings::atomic_write,
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashSet,
    fs,
    io::Read,
    path::{Path, PathBuf},
};

const INDEX_ERROR: &str = "无法读取自动备份索引，已有文件已保留。";
const CHANGED: &str = "该备份缺失、内容已改变或校验失败，请选择其他日期。";
const WRITE_ERROR: &str = "自动备份写入失败，请检查磁盘空间和文件夹权限。";
const STALE: &str = "备份期间数据已变动，保留上一份备份，稍后重试。";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(super) struct Entry {
    pub id: Id,
    pub day: i64,
    pub created_at: Timestamp,
    pub size: u64,
    fingerprint: uuid::Uuid,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Index {
    entries: Vec<Entry>,
}

pub(super) struct Store {
    pub root: PathBuf,
}

// Bound the read even when a file grows during I/O. Use the same version
// fingerprint as the vocabulary manifest to detect accidental file changes.
fn bytes(path: &Path) -> Result<Vec<u8>, String> {
    let read = || -> std::io::Result<Vec<u8>> {
        let meta = fs::symlink_metadata(path)?;
        if !meta.is_file() || meta.len() > MAX_BACKUP {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        let mut data = Vec::with_capacity(meta.len() as usize);
        fs::File::open(path)?
            .take(MAX_BACKUP + 1)
            .read_to_end(&mut data)?;
        Ok(data)
    };
    read().map_err(|_| CHANGED.into()).and_then(|data| {
        if data.len() as u64 > MAX_BACKUP {
            Err(CHANGED.into())
        } else {
            Ok(data)
        }
    })
}
fn fingerprint(data: &[u8]) -> uuid::Uuid {
    uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, data)
}

impl Store {
    pub fn new(directory: &Path) -> Self {
        Self {
            root: directory.join("automatic-backups"),
        }
    }
    fn path(&self, id: Id) -> PathBuf {
        self.root.join(format!("Kotoba-{id}.json"))
    }
    fn index(&self) -> PathBuf {
        self.root.join("index.json")
    }
    pub fn entries(&self) -> Result<Vec<Entry>, String> {
        let file = match fs::File::open(self.index()) {
            Ok(file) => file,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(_) => return Err(INDEX_ERROR.into()),
        };
        let index: Index =
            serde_json::from_reader(file.take(64 * 1024)).map_err(|_| INDEX_ERROR)?;
        let mut days = HashSet::new();
        let mut ids = HashSet::new();
        if index.entries.len() > 7
            || index
                .entries
                .iter()
                .any(|e| e.size > MAX_BACKUP || !days.insert(e.day) || !ids.insert(e.id))
        {
            return Err(INDEX_ERROR.into());
        }
        Ok(index.entries)
    }

    fn matches(&self, entry: &Entry) -> Result<Vec<u8>, String> {
        let data = bytes(&self.path(entry.id))?;
        if data.len() as u64 != entry.size || fingerprint(&data) != entry.fingerprint {
            return Err(CHANGED.into());
        }
        Ok(data)
    }

    pub fn load(&self, id: Id) -> Result<Backup, String> {
        let entry = self
            .entries()?
            .into_iter()
            .find(|e| e.id == id)
            .ok_or(CHANGED)?;
        let data = self.matches(&entry)?;
        Backup::parse(&data).map_err(|_| CHANGED.into())
    }

    pub fn check_destination(&self, path: &Path) -> Result<(), String> {
        if self.root.exists() {
            let root = self.root.canonicalize().map_err(|_| WRITE_ERROR)?;
            let parent = path
                .parent()
                .ok_or(WRITE_ERROR)?
                .canonicalize()
                .map_err(|_| WRITE_ERROR)?;
            if parent.starts_with(root) {
                return Err("请另存到自动备份文件夹以外的位置。".into());
            }
        }
        Ok(())
    }

    pub fn save(
        &self,
        db: &Database,
        day: i64,
        now: Timestamp,
        manual: bool,
    ) -> Result<(), String> {
        self.save_with(db, day, now, manual, |path, b| {
            write_backup(path, b, MAX_BACKUP)
        })
    }

    fn save_with(
        &self,
        db: &Database,
        day: i64,
        now: Timestamp,
        manual: bool,
        write: impl FnOnce(&Path, &Backup) -> Result<(), String>,
    ) -> Result<(), String> {
        let (state, snapshot) = db
            .product_transaction(|db| Ok((db.backup_schedule()?, db.read_backup(now)?)))
            .map_err(|_| "无法读取一致的词库快照，未替换历史备份。")?;
        fs::create_dir_all(&self.root).map_err(|_| WRITE_ERROR)?;
        let id = Id::new_local();
        let path = self.path(id);
        let mut published = false;
        let result = (|| {
            write(&path, &snapshot)?;
            let data = bytes(&path)?;
            let restored = Backup::parse(&data).map_err(|_| CHANGED)?;
            if snapshot != restored {
                return Err(CHANGED.into());
            }
            drop(restored);
            let entry = Entry {
                id,
                day,
                created_at: now,
                size: data.len() as u64,
                fingerprint: fingerprint(&data),
            };
            drop(data);

            // SQLite serializes publishers across app instances. A failed index
            // replacement rolls back the job acknowledgment. An interruption
            // after publishing can at worst repeat the same day's backup.
            let tx = db
                .connection
                .unchecked_transaction()
                .map_err(|_| WRITE_ERROR)?;
            if !db
                .finish_backup(state.revision, manual)
                .map_err(|_| WRITE_ERROR)?
            {
                return Err(STALE.into());
            }
            let mut kept = vec![entry];
            let mut retired = vec![];
            for old in self.entries()? {
                if old.day == day || kept.len() >= 7 {
                    retired.push(old)
                } else {
                    kept.push(old)
                }
            }
            let index = serde_json::to_vec(&Index { entries: kept }).map_err(|_| WRITE_ERROR)?;
            atomic_write(&self.index(), &index).map_err(|_| WRITE_ERROR)?;
            published = true;
            tx.commit().map_err(|_| WRITE_ERROR)?;
            // Never glob or remove an unknown, edited, or manually exported file.
            for old in retired {
                if self.matches(&old).is_ok() {
                    let _ = fs::remove_file(self.path(old.id));
                }
            }
            Ok(())
        })();
        if !published {
            let _ = fs::remove_file(path);
        }
        result
    }
}

#[cfg(test)]
mod tests;
