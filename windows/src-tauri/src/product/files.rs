//! Native dialog access and opaque staged import plans. Frontend never supplies paths.
use super::{automatic::Automatic, lock, now, result};
use crate::{
    db::{self, backup::*, csv::*, models::*},
    settings::{atomic_write, atomic_write_with},
};
use serde::{Deserialize, Serialize};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::sync::Arc;
use std::{path::Path, sync::Mutex};
use tauri::Manager;
use tauri_plugin_dialog::DialogExt;
const MAX_CSV: u64 = 64 * 1024 * 1024;
pub(super) const MAX_BACKUP: u64 = 256 * 1024 * 1024;
const BACKUP_TOO_LARGE: &str = "Windows 本地备份超过 256 MiB，操作已停止，原文件已保留。";
#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum FileKind {
    Csv,
    Backup,
}
impl FileKind {
    fn extension(self) -> &'static str {
        match self {
            Self::Csv => "csv",
            Self::Backup => "json",
        }
    }
    fn title(self) -> &'static str {
        match self {
            Self::Csv => "CSV 词库",
            Self::Backup => "Windows 本地备份",
        }
    }
}
pub(super) enum Plan {
    Csv(CsvPlan, ImportTarget, db::quality::QualityReport),
    Backup(Backup, Option<(RestorePolicy, i64)>),
}
#[derive(Default)]
pub(crate) struct Staging {
    plan: Option<(Id, Plan)>,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Preview {
    token: Id,
    kind: &'static str,
    file_name: String,
    valid_rows: usize,
    duplicate_rows: u32,
    errors: Vec<CsvError>,
    error_count: usize,
    sample: Vec<CsvRow>,
    books: usize,
    words: usize,
    progress: usize,
    logs: usize,
    deleted_builtins: usize,
    quality: Option<db::quality::QualityReport>,
}
pub(super) fn safe_file(path: &Path, extension: &str) -> Result<(), String> {
    if path
        .extension()
        .and_then(|e| e.to_str())
        .is_none_or(|e| !e.eq_ignore_ascii_case(extension))
    {
        return Err(format!("请选择 .{extension} 文件。"));
    }
    Ok(())
}
fn read_csv(path: &Path) -> Result<String, String> {
    let file = std::fs::File::open(path).map_err(|_| "CSV 文件无法读取。")?;
    let meta = file.metadata().map_err(|_| "无法读取 CSV 文件信息。")?;
    if !meta.is_file() || meta.len() > MAX_CSV {
        return Err("请选择不超过 64 MiB 的 CSV 文件。".into());
    }
    let mut buf = Vec::new();
    file.take(MAX_CSV + 1)
        .read_to_end(&mut buf)
        .map_err(|_| "CSV 文件无法读取。")?;
    if buf.len() as u64 > MAX_CSV {
        return Err("CSV 文件超过 64 MiB。".into());
    }
    String::from_utf8(buf).map_err(|_| "CSV 必须使用 UTF-8 编码。".into())
}

// Limit the reader itself as well as the initial file size (the file may grow).
pub(super) fn read_backup(path: &Path, limit: u64) -> Result<Backup, String> {
    let file = std::fs::File::open(path).map_err(|_| "备份文件无法读取。")?;
    let metadata = file.metadata().map_err(|_| "无法读取备份文件信息。")?;
    if !metadata.is_file() {
        return Err("请选择本地备份文件。".into());
    }
    if metadata.len() > limit {
        return Err(BACKUP_TOO_LARGE.into());
    }
    let mut source = BufReader::new(file).take(limit + 1);
    let decoded = serde_json::from_reader::<_, Backup>(&mut source);
    if source.limit() == 0 {
        return Err(BACKUP_TOO_LARGE.into());
    }
    let invalid = "备份校验失败。仅支持 Kotoba Windows 本地格式，无法恢复 Mac V3 文件。";
    let backup = decoded.map_err(|_| invalid)?;
    backup.validate().map_err(|_| invalid)?;
    Ok(backup)
}

struct BoundedWriter<W> {
    inner: W,
    remaining: u64,
}
impl<W: Write> Write for BoundedWriter<W> {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        if buf.len() as u64 > self.remaining {
            return Err(io::ErrorKind::FileTooLarge.into());
        }
        let written = self.inner.write(buf)?;
        self.remaining -= written as u64;
        Ok(written)
    }
    fn flush(&mut self) -> io::Result<()> {
        self.inner.flush()
    }
}

pub(super) fn write_backup(path: &Path, backup: &Backup, limit: u64) -> Result<(), String> {
    backup
        .validate()
        .map_err(|_| "备份校验失败，原文件已保留。")?;
    atomic_write_with(path, |file| {
        let mut out = BufWriter::new(BoundedWriter {
            inner: file,
            remaining: limit,
        });
        serde_json::to_writer(&mut out, backup)?;
        out.flush()
    })
    .map_err(|e| {
        if e.kind() == io::ErrorKind::FileTooLarge {
            BACKUP_TOO_LARGE.to_string()
        } else {
            "备份保存失败，原文件已保留，请检查磁盘空间与权限。".to_string()
        }
    })
}

#[tauri::command]
pub(crate) async fn product_pick_import(
    app: tauri::AppHandle,
    kind: FileKind,
    target: Option<ImportTarget>,
) -> Result<Option<Preview>, String> {
    app.state::<Mutex<Staging>>()
        .lock()
        .map_err(|_| "导入服务暂时不可用。".to_string())?
        .plan = None;
    let app_copy = app.clone();
    let chosen = tauri::async_runtime::spawn_blocking(move || {
        app_copy
            .dialog()
            .file()
            .set_title(kind.title())
            .add_filter(kind.title(), &[kind.extension()])
            .blocking_pick_file()
    })
    .await
    .map_err(|_| "文件选择未完成。".to_string())?;
    let Some(chosen) = chosen else {
        return Ok(None);
    };
    let path = chosen
        .into_path()
        .map_err(|_| "请选择本地文件。".to_string())?;
    safe_file(&path, kind.extension())?;
    let token = Id::new_local();
    let file_name = path
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let (preview, plan) = match kind {
        FileKind::Csv => {
            let target = target.ok_or("请先选择导入词书。")?;
            if target.book_id.is_some() == target.new_book_name.is_some() {
                return Err("请选择现有词书或填写新词书名称。".into());
            }
            let plan = tauri::async_runtime::spawn_blocking(move || {
                read_csv(&path).map(|text| parse(&text))
            })
            .await
            .map_err(|_| "CSV 读取未完成。".to_string())??;
            let duplicate_rows = result(
                lock(&app.state::<Mutex<db::Database>>())?.csv_duplicate_count(&plan, &target),
            )?;
            let quality = result(
                lock(&app.state::<Mutex<db::Database>>())?.csv_quality(&plan, target.book_id),
            )?;
            let mut preview_quality = quality.clone();
            preview_quality.issues.truncate(100);
            (
                Preview {
                    token,
                    kind: "csv",
                    file_name,
                    valid_rows: plan.rows.len(),
                    duplicate_rows,
                    errors: plan.errors.iter().take(100).cloned().collect(),
                    error_count: plan.errors.len(),
                    sample: plan.rows.iter().take(20).cloned().collect(),
                    books: 0,
                    words: 0,
                    progress: 0,
                    logs: 0,
                    deleted_builtins: 0,
                    quality: Some(preview_quality),
                },
                Plan::Csv(plan, target, quality),
            )
        }
        FileKind::Backup => {
            let backup =
                tauri::async_runtime::spawn_blocking(move || read_backup(&path, MAX_BACKUP))
                    .await
                    .map_err(|_| "备份读取未完成。".to_string())??;
            backup_plan(token, file_name, backup)
        }
    };
    app.state::<Mutex<Staging>>()
        .lock()
        .map_err(|_| "导入服务暂时不可用。".to_string())?
        .plan = Some((token, plan));
    Ok(Some(preview))
}
pub(super) fn backup_plan(token: Id, file_name: String, backup: Backup) -> (Preview, Plan) {
    (
        Preview {
            token,
            kind: "backup",
            file_name,
            valid_rows: 0,
            duplicate_rows: 0,
            errors: vec![],
            error_count: 0,
            sample: vec![],
            books: backup.books.len(),
            words: backup.words.len(),
            progress: backup.progress.len(),
            logs: backup.logs.len(),
            deleted_builtins: backup.deleted_builtin_ids.len(),
            quality: None,
        },
        Plan::Backup(backup, None),
    )
}
impl Staging {
    pub(super) fn stage(&mut self, preview: &Preview, plan: Plan) {
        self.plan = Some((preview.token, plan));
    }
}

#[tauri::command]
pub(crate) async fn product_restore_preview(
    app: tauri::AppHandle,
    token: Id,
    policy: RestorePolicy,
) -> Result<RestoreSummary, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let staging = app.state::<Mutex<Staging>>();
        let mut staged = staging.lock().map_err(|_| "导入服务暂时不可用。")?;
        let Some((id, Plan::Backup(backup, reviewed))) = &mut staged.plan else {
            return Err("预览已失效，请重新选择备份。".into());
        };
        if *id != token {
            return Err("预览已失效，请重新选择备份。".into());
        }
        *reviewed = None;
        let database = app.state::<Mutex<db::Database>>();
        let (revision, summary) = result(lock(&database)?.restore_preview(backup, policy))?;
        *reviewed = Some((policy, revision));
        Ok(summary)
    })
    .await
    .map_err(|_| "预览未完成。")?
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct FileSummary {
    pub csv: Option<ImportSummary>,
    pub backup: Option<RestoreSummary>,
}
#[tauri::command]
pub(crate) async fn product_confirm_import(
    token: Id,
    confirmed: bool,
    duplicate_policy: Option<DuplicatePolicy>,
    restore_policy: Option<RestorePolicy>,
    app: tauri::AppHandle,
) -> Result<FileSummary, String> {
    if !confirmed {
        return Err("请先确认导入或恢复。".into());
    }
    tauri::async_runtime::spawn_blocking(move || {
        let staging = app.state::<Mutex<Staging>>();
        let database = app.state::<Mutex<db::Database>>();
        let mut staged = staging
            .lock()
            .map_err(|_| "导入服务暂时不可用。".to_string())?;
        let Some((id, plan)) = &staged.plan else {
            return Err("预览已失效，请重新选择文件。".into());
        };
        if *id != token {
            return Err("预览已失效，请重新选择文件。".into());
        }
        let automatic = app.state::<Arc<Automatic>>();
        let _pause = automatic.pause()?;
        let db = lock(&database)?;
        let summary = match plan {
            Plan::Csv(plan, target, _) => FileSummary {
                csv: Some(result(db.csv_import(
                    plan,
                    target.clone(),
                    duplicate_policy.ok_or("请选择重复单词处理方式。")?,
                    true,
                    now()?,
                ))?),
                backup: None,
            },
            Plan::Backup(plan, Some((policy, revision))) if Some(*policy) == restore_policy => {
                FileSummary {
                    csv: None,
                    backup: Some(result(db.restore_reviewed(plan, *policy, *revision))?),
                }
            }
            Plan::Backup(..) => return Err("请先核对当前恢复方式的预览。".into()),
        };
        staged.plan = None;
        Ok(summary)
    })
    .await
    .map_err(|_| "导入任务意外中断，请重新检查词库。".to_string())?
}
#[tauri::command]
pub(crate) fn product_cancel_import(
    staging: tauri::State<'_, Mutex<Staging>>,
) -> Result<(), String> {
    staging
        .lock()
        .map_err(|_| "导入服务暂时不可用。".to_string())?
        .plan = None;
    Ok(())
}
#[tauri::command]
pub(crate) async fn product_export_file(
    app: tauri::AppHandle,
    kind: FileKind,
    book_id: Option<Id>,
) -> Result<Option<String>, String> {
    let app_copy = app.clone();
    let chosen = tauri::async_runtime::spawn_blocking(move || {
        app_copy
            .dialog()
            .file()
            .set_title(kind.title())
            .add_filter(kind.title(), &[kind.extension()])
            .set_file_name(format!("Kotoba.{}", kind.extension()))
            .blocking_save_file()
    })
    .await
    .map_err(|_| "文件选择未完成。".to_string())?;
    let Some(chosen) = chosen else {
        return Ok(None);
    };
    let path = chosen
        .into_path()
        .map_err(|_| "请选择本地保存位置。".to_string())?;
    safe_file(&path, kind.extension())?;
    let name = path
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<Mutex<db::Database>>();
        match kind {
            FileKind::Csv => {
                let text = result(lock(&state)?.csv_export(book_id.ok_or("请选择导出词书。")?))?;
                if text.len() as u64 > MAX_CSV {
                    return Err("CSV 文件超过 64 MiB，原文件已保留。".to_string());
                }
                atomic_write(&path, text.as_bytes())
                    .map_err(|_| "文件保存失败，原文件已保留，请检查权限。".to_string())
            }
            FileKind::Backup => {
                app.state::<Arc<Automatic>>().check_destination(&path)?;
                // Drop the database guard before validation, encoding or disk I/O.
                let backup = result(lock(&state)?.backup_snapshot(now()?))?;
                write_backup(&path, &backup, MAX_BACKUP)
            }
        }
    })
    .await
    .map_err(|_| "文件保存未完成。".to_string())??;
    Ok(Some(name))
}

#[tauri::command]
pub(crate) async fn product_export_quality(
    app: tauri::AppHandle,
    token: Id,
) -> Result<Option<String>, String> {
    let report = {
        let state = app.state::<Mutex<Staging>>();
        let stage = state
            .lock()
            .map_err(|_| "质量报告暂时不可用。".to_string())?;
        match &stage.plan {
            Some((id, Plan::Csv(_, _, quality))) if *id == token => quality.csv().into_bytes(),
            _ => return Err("预览已失效，请重新选择文件。".into()),
        }
    };
    let copy = app.clone();
    let path = tauri::async_runtime::spawn_blocking(move || {
        copy.dialog()
            .file()
            .set_title("导出质量报告")
            .add_filter("CSV", &["csv"])
            .set_file_name("Kotoba-quality.csv")
            .blocking_save_file()
    })
    .await
    .map_err(|_| "文件选择未完成。".to_string())?;
    let Some(path) = path else { return Ok(None) };
    let path = path
        .into_path()
        .map_err(|_| "请选择本地文件。".to_string())?;
    safe_file(&path, "csv")?;
    let name = path
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    tauri::async_runtime::spawn_blocking(move || {
        atomic_write(&path, &report).map_err(|_| "质量报告保存失败。".to_string())
    })
    .await
    .map_err(|_| "文件保存未完成。".to_string())??;
    Ok(Some(name))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vocabulary::Manifest;
    use std::fs;
    type TestResult = Result<(), Box<dyn std::error::Error>>;

    #[test]
    fn mac_v3_import_is_rejected_before_staging_with_a_specific_message() -> TestResult {
        let dir = tempfile::tempdir()?;
        let file = dir.path().join("Mac 备份.json");
        let mac = serde_json::json!({
            "appVersion":"0.3.0", "schemaVersion":3, "exportedAt":"2026-12-25T00:00:00Z",
            "wordBooks":[], "vocabularyWords":[], "learningProgress":[], "reviewLogs":[]
        });
        fs::write(&file, serde_json::to_vec(&mac)?)?;
        let message =
            read_backup(&file, MAX_BACKUP).expect_err("Mac backups are not Windows backups");
        assert!(message.contains("无法恢复 Mac V3"));
        assert_eq!(
            serde_json::from_slice::<serde_json::Value>(&fs::read(file)?)?,
            mac
        );
        Ok(())
    }

    #[test]
    fn backup_limit_is_symmetric_and_atomic() -> TestResult {
        let dir = tempfile::tempdir()?;
        let file = dir.path().join("本地 备份.json");
        let data = db::Database::in_memory()?.backup_export(Timestamp(1))?;
        let size = serde_json::to_vec(&data)?.len() as u64;
        for cap in [size + 1, size] {
            write_backup(&file, &data, cap)?;
            assert_eq!(read_backup(&file, cap)?.exported_at, Timestamp(1));
        }
        assert!(read_backup(&file, size - 1).is_err());
        fs::write(&file, b"previous")?;
        assert_eq!(
            write_backup(&file, &data, size - 1).unwrap_err(),
            BACKUP_TOO_LARGE
        );
        assert_eq!(fs::read(&file)?, b"previous");
        assert_eq!(fs::read_dir(dir.path())?.count(), 1);
        let file = fs::File::create(&file)?;
        file.set_len(MAX_BACKUP + 1)?;
        drop(file);
        assert!(read_backup(&dir.path().join("本地 备份.json"), MAX_BACKUP).is_err());
        Ok(())
    }

    #[test]
    fn large_legacy_backup_restores_and_reexports() -> TestResult {
        let dir = tempfile::tempdir()?;
        let file = dir.path().join("legacy.json");
        let now = Timestamp(1_791_114_000_123_456);
        let mut source = db::Database::in_memory()?;
        source.import_builtin(&Manifest::embedded()?, now)?;
        let mut data = source.backup_snapshot(now)?;
        drop(source);
        data.format_version = 1;
        data.database_schema = 2;
        for i in 0..120_000 {
            let date = now.0 - i as i64 * 864_000_000;
            data.logs.push(ReviewLog {
                id: Id::new_local(),
                word_id: data.words[i % data.words.len()].id,
                reviewed_at: Timestamp(date),
                rating: ReviewRating::Good,
                previous_state: LearningState::Review,
                next_state: LearningState::Review,
                previous_interval_days: 1,
                next_interval_days: 2,
                scheduled_due_at: Timestamp(date + 172_800_000_000),
                error_types: vec![],
                typed_answer: None,
                expected_answer: None,
                question_direction_raw_value: None,
                reading_wrong_count: 0,
                spelling_wrong_count: 0,
                repeated_wrong_count: 0,
            });
        }
        let first = data.logs[0].clone();
        let mut out = BufWriter::new(fs::File::create(&file)?);
        serde_json::to_writer_pretty(&mut out, &data)?;
        out.flush()?;
        drop(out);
        drop(data);
        let size = fs::metadata(&file)?.len();
        assert!(size > MAX_CSV);
        let old = read_backup(&file, MAX_BACKUP)?;
        let dest = db::Database::in_memory()?;
        dest.backup_restore(&old, RestorePolicy::Merge, true)?;
        drop(old);
        assert_eq!(dest.info()?.table_counts.review_logs, 120_000);
        assert_eq!(dest.recent_logs(first.word_id, 1)?, vec![first]);
        write_backup(&file, &dest.backup_snapshot(now)?, MAX_BACKUP)?;
        drop(dest);
        let saved = read_backup(&file, MAX_BACKUP)?;
        assert_eq!(
            (saved.format_version, saved.words.len(), saved.logs.len()),
            (2, 10609, 120000)
        );
        eprintln!(
            "Legacy {} bytes, current {} bytes, {} logs",
            size,
            fs::metadata(&file)?.len(),
            saved.logs.len()
        );
        Ok(())
    }
}
