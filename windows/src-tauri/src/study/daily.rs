//! Local-day activity and queue availability are read at the same instant.
use super::{
    models::{Availability, Result},
    queue,
};
use crate::{
    db::{
        models::{Id, Timestamp},
        Database,
    },
    srs::calendar::CalendarContext,
};
use rusqlite::params;

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Snapshot {
    #[serde(flatten)]
    availability: Availability,
    now: Timestamp,
    day_start: Timestamp,
    learned: u32,
    reviews: u32,
    forgotten: u32,
    streak: u32,
    next_step: Option<Timestamp>,
    refresh_at: Timestamp,
}

pub(crate) fn snapshot(
    db: &Database,
    book: Id,
    now: Timestamp,
    calendar: &CalendarContext,
    timezone: String,
) -> Result<Snapshot> {
    let _snapshot = db.connection.unchecked_transaction()?;
    let day_start = calendar.day_start(now)?;
    let midnight = calendar.day_end_exclusive(now)?;
    let availability = queue::availability(db, book, now, calendar, timezone)?;
    let (learned, reviews, forgotten) = db.connection.query_row(
        "SELECT count(DISTINCT CASE WHEN l.previous_state='new' THEN l.word_id END),
                count(CASE WHEN l.previous_state!='new' THEN 1 END),
                count(CASE WHEN l.rating='again' THEN 1 END)
         FROM review_logs l JOIN vocabulary_words w ON w.id=l.word_id
         WHERE w.word_book_id=?1 AND l.reviewed_at BETWEEN ?2 AND ?3",
        params![book, day_start, now],
        |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
    )?;
    // Review words are available the entire due day. Only minute-based
    // learning states can become available before the next local midnight.
    let next_step: Option<Timestamp> = db.connection.query_row(
        "SELECT min(p.due_at) FROM learning_progress p JOIN vocabulary_words w ON p.word_id=w.id
         WHERE w.word_book_id=?1 AND w.is_archived=0 AND p.state IN ('learning','relearning')
           AND p.due_at>?2 AND p.due_at<?3",
        params![book, now, midnight],
        |row| row.get(0),
    )?;
    Ok(Snapshot {
        availability,
        now,
        day_start,
        learned,
        reviews,
        forgotten,
        streak: db.current_streak(now, calendar)?,
        next_step,
        refresh_at: next_step.unwrap_or(midnight),
    })
}

#[cfg(test)]
mod tests;
