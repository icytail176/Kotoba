//! Single background writer. Only the snapshot and the final revision claim
//! use SQLite. JSON encoding, verification and rotation stay off the UI thread.
mod store;
use super::{
    files::{self, Preview},
    lock, now,
};
use crate::{
    db::{models::Id, Database},
    study::time::{LocalTimeContextProvider, SystemLocalTimeContextProvider},
};
use serde::Serialize;
use std::{
    path::Path,
    sync::{Arc, Mutex, MutexGuard},
    thread,
    time::{Duration, Instant},
};
use tauri::{AppHandle, Manager};
use tauri_plugin_dialog::DialogExt;

const UNAVAILABLE: &str = "本机备份暂时不可用，请稍后重试。";
const BUSY: &str = "正在备份或导入，请稍后再试。";

pub(crate) struct Automatic {
    store: store::Store,
    // A second connection keeps serialization and readback off the study connection.
    worker: Mutex<Database>,
    error: Mutex<Option<String>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Status {
    enabled: bool,
    pending: bool,
    busy: bool,
    error: Option<String>,
    entries: Vec<store::Entry>,
}

impl Automatic {
    pub fn start(directory: &Path) -> Result<Arc<Self>, String> {
        let service = Arc::new(Self {
            worker: Mutex::new(Database::open_app_data(directory).map_err(|_| UNAVAILABLE)?),
            store: store::Store::new(directory),
            error: Mutex::new(None),
        });
        let weak = Arc::downgrade(&service);
        thread::Builder::new()
            .name("kotoba-backup".into())
            .spawn(move || {
                let mut next = Instant::now();
                loop {
                    thread::sleep(Duration::from_secs(1));
                    let Some(service) = weak.upgrade() else { break };
                    if Instant::now() >= next && service.run(false).is_err() {
                        // Bound automatic retries on a full disk. A manual retry is always allowed.
                        next = Instant::now() + Duration::from_secs(30);
                    }
                }
            })
            .map_err(|_| UNAVAILABLE)?;
        Ok(service)
    }

    pub(super) fn pause(&self) -> Result<MutexGuard<'_, Database>, String> {
        self.worker.lock().map_err(|_| UNAVAILABLE.into())
    }

    pub(super) fn check_destination(&self, path: &Path) -> Result<(), String> {
        self.store.check_destination(path)
    }

    fn run(&self, manual: bool) -> Result<(), String> {
        let db = match self.worker.try_lock() {
            Ok(db) => db,
            Err(std::sync::TryLockError::WouldBlock) if !manual => return Ok(()),
            Err(_) => return Err(BUSY.into()),
        };
        let now = now()?;
        if !manual
            && !db
                .backup_schedule()
                .map_err(|_| UNAVAILABLE)?
                .due(now.0 / 1000)
        {
            return Ok(());
        }
        let saved = (|| {
            let context = SystemLocalTimeContextProvider
                .context(now)
                .map_err(|_| "无法读取本地时区。")?;
            let day = context
                .calendar
                .day_index(now)
                .map_err(|_| "无法确定本地日期。")?;
            self.store.save(&db, day, now, manual)
        })();
        *self.error.lock().map_err(|_| UNAVAILABLE)? = saved.as_ref().err().cloned();
        saved
    }
}

#[tauri::command]
pub(crate) fn automatic_status(
    database: tauri::State<'_, Mutex<Database>>,
    automatic: tauri::State<'_, Arc<Automatic>>,
) -> Result<Status, String> {
    let schedule = lock(&database)?
        .backup_schedule()
        .map_err(|_| UNAVAILABLE)?;
    let mut error = automatic.error.lock().map_err(|_| UNAVAILABLE)?.clone();
    let entries = automatic.store.entries().unwrap_or_else(|message| {
        error = Some(message);
        vec![]
    });
    Ok(Status {
        enabled: schedule.enabled,
        pending: schedule.first.is_some(),
        busy: automatic.worker.try_lock().is_err(),
        error,
        entries,
    })
}

#[tauri::command]
pub(crate) fn automatic_enable(
    enabled: bool,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<(), String> {
    lock(&database)?
        .set_automatic(enabled)
        .map_err(|_| UNAVAILABLE.into())
}

#[tauri::command]
pub(crate) async fn automatic_save(app: AppHandle) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || app.state::<Arc<Automatic>>().run(true))
        .await
        .map_err(|_| UNAVAILABLE)?
}

#[tauri::command]
pub(crate) async fn automatic_preview(app: AppHandle, id: Id) -> Result<Preview, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let service = app.state::<Arc<Automatic>>();
        let backup = service.store.load(id)?;
        let (preview, plan) = files::backup_plan(Id::new_local(), "自动备份".into(), backup);
        let staging = app.state::<Mutex<files::Staging>>();
        staging
            .lock()
            .map_err(|_| UNAVAILABLE)?
            .stage(&preview, plan);
        Ok(preview)
    })
    .await
    .map_err(|_| UNAVAILABLE)?
}

#[tauri::command]
pub(crate) async fn automatic_export(app: AppHandle, id: Id) -> Result<Option<String>, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let service = app.state::<Arc<Automatic>>();
        let Some(file) = app
            .dialog()
            .file()
            .set_title("另存自动备份")
            .set_file_name("Kotoba-backup.json")
            .add_filter("Windows 本地备份", &["json"])
            .blocking_save_file()
        else {
            return Ok(None);
        };
        let path = file.into_path().map_err(|_| "请选择本机位置。")?;
        files::safe_file(&path, "json")?;
        service.check_destination(&path)?;
        let backup = service.store.load(id)?;
        files::write_backup(&path, &backup, files::MAX_BACKUP)?;
        Ok(path.file_name().map(|s| s.to_string_lossy().into_owned()))
    })
    .await
    .map_err(|_| UNAVAILABLE)?
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::{models::Timestamp, tests::book};

    #[test]
    fn import_pauses_worker_and_pending_work_runs_on_other_connection(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let app = Database::open_app_data(dir.path())?;
        app.track_backup_changes()?;
        let book = book()?;
        app.upsert_book(&book)?;
        app.connection.execute(
            "UPDATE automatic_backup SET first_change=0,last_change=0",
            [],
        )?;
        let service = Automatic {
            worker: Mutex::new(Database::open_app_data(dir.path())?),
            store: store::Store::new(dir.path()),
            error: Mutex::new(None),
        };
        let pause = service.pause()?;
        service.run(false)?;
        assert!(service.run(true).is_err());
        assert!(service.store.entries()?.is_empty());
        app.edit_book(Some(book.id), "导入完成", "", Timestamp(600))?;
        drop(pause);
        service.run(false)?;
        let entry = service.store.entries()?.remove(0);
        assert_eq!(service.store.load(entry.id)?.books[0].name, "导入完成");
        assert!(app.backup_schedule()?.first.is_none());
        Ok(())
    }
}
