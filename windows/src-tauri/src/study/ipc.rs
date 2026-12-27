use super::{
    checkpoint,
    models::*,
    queue::QueuePolicy,
    service,
    time::{self, LocalTimeContextProvider, SystemLocalTimeContextProvider},
};
use crate::db::{
    models::*,
    practice::{PracticeWord, Source},
    Database,
};
use crate::srs::models::DAY_MICROS;
use std::sync::{Mutex, MutexGuard};
fn lock<'a>(database: &'a tauri::State<'_, Mutex<Database>>) -> Result<MutexGuard<'a, Database>> {
    database.lock().map_err(|_| StudyError {
        code: "save",
        message: "本地学习服务不可用，请重试。",
    })
}
#[tauri::command]
pub(crate) fn study_availability(
    book_id: Id,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<super::daily::Snapshot> {
    let now = time::now()?;
    let db = lock(&database)?;
    let oldest = db.earliest_log()?.unwrap_or(now);
    let start = oldest
        .0
        .min(now.0)
        .checked_sub(3 * DAY_MICROS)
        .ok_or_else(StudyError::timezone)?;
    let context = SystemLocalTimeContextProvider
        .context_between(Timestamp(start), Timestamp(now.0 + 3 * DAY_MICROS))?;
    super::daily::snapshot(&db, book_id, now, &context.calendar, context.name)
}
#[tauri::command]
pub(crate) fn study_start(
    book_id: Id,
    mode: SessionMode,
    new_limit: u32,
    settings: tauri::State<'_, Mutex<crate::settings::SettingsStore>>,
    review_limit: u32,
    database: tauri::State<'_, Mutex<Database>>,
    replace: Option<checkpoint::Ticket>,
) -> Result<checkpoint::Opened> {
    let now = time::now()?;
    let context = SystemLocalTimeContextProvider.context(now)?;
    let randomizes = settings
        .lock()
        .map_err(|_| StudyError {
            code: "save",
            message: "本地设置暂时不可用。",
        })?
        .get()
        .randomizes_study_order;
    checkpoint::start(
        &mut *lock(&database)?,
        book_id,
        mode,
        QueuePolicy {
            new_limit,
            review_limit,
            randomizes,
        },
        now,
        context,
        replace,
    )
}
#[tauri::command]
pub(crate) fn study_notice(
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<Option<checkpoint::Notice>> {
    checkpoint::notice(&*lock(&database)?)
}
#[tauri::command]
pub(crate) fn study_resume(
    ticket: checkpoint::Ticket,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<checkpoint::Opened> {
    checkpoint::resume(&mut *lock(&database)?, ticket)
}
#[tauri::command]
pub(crate) fn study_step(
    ticket: checkpoint::Ticket,
    action: checkpoint::Action,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<checkpoint::Change> {
    checkpoint::step(&mut *lock(&database)?, ticket, action, |now| {
        Ok(SystemLocalTimeContextProvider.context(now)?.calendar)
    })
}
#[tauri::command]
pub(crate) fn study_discard(
    ticket: checkpoint::Ticket,
    confirmed: bool,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<()> {
    checkpoint::discard(&*lock(&database)?, ticket, confirmed)
}
#[tauri::command]
pub(crate) fn study_favorite(
    word_id: Id,
    expected: bool,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<bool> {
    service::favorite(&mut *lock(&database)?, word_id, expected, time::now()?)
}

#[tauri::command]
pub(crate) fn practice_history(
    source: Source,
    database: tauri::State<'_, Mutex<Database>>,
) -> Result<Vec<PracticeWord>> {
    let now = time::now()?;
    // The normal scheduling context only looks back three days.
    let context = SystemLocalTimeContextProvider.context_between(
        Timestamp(now.0 - 9 * DAY_MICROS),
        Timestamp(now.0 + 2 * DAY_MICROS),
    )?;
    lock(&database)?.practice_history(source, now, &context.calendar)
}
