use super::*;
use crate::{
    db::{
        models::{LearningState, ReviewRating},
        tests::{book, id, log, progress, word},
    },
    settings::AppSettings,
    srs::{calendar::OffsetTransition, models::DAY_MICROS},
    study::{models::SessionMode, queue::QueuePolicy},
};
use std::process::{Command, Stdio};

type TestResult<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;
const SECOND: i64 = 1_000_000;
const HOUR: i64 = SECOND * 3600;

fn fixture() -> TestResult<Database> {
    let db = Database::in_memory()?;
    db.upsert_book(&book()?)?;
    Ok(db)
}

#[test]
fn activity_counts_distinct_new_words_and_formal_reviews_per_book() -> TestResult {
    let db = fixture()?;
    let calendar = CalendarContext::fixed(8 * 3600)?;
    let mut second = book()?;
    second.id = id(3)?;
    second.name = "Other".into();
    db.upsert_book(&second)?;
    db.upsert_word(&word(2)?)?;
    let mut other = word(4)?;
    other.word_book_id = Some(second.id);
    db.upsert_word(&other)?;
    let start = 16 * HOUR; // local midnight
    db.insert_log(&log(10, other.id, start - 1)?)?;
    db.insert_log(&log(11, other.id, start - 2 * DAY_MICROS - 1)?)?;
    let read = |book, now| snapshot(&db, book, Timestamp(now), &calendar, "UTC+8".into());
    assert_eq!(read(id(1)?, start)?.streak, 0);
    for n in 0..2 {
        let mut first = log(12 + n, id(2)?, start + n as i64)?;
        first.previous_state = LearningState::New;
        db.insert_log(&first)?;
    }
    let mut lapse = log(14, id(2)?, start + 2)?;
    lapse.rating = ReviewRating::Again;
    db.insert_log(&lapse)?;
    db.insert_log(&log(15, id(2)?, start + 3)?)?;
    db.insert_log(&log(16, other.id, start + 3)?)?;
    db.insert_log(&log(17, id(2)?, start + 4)?)?; // future
    let a = read(id(1)?, start + 3)?;
    let b = read(second.id, start + 3)?;
    assert_eq!((a.learned, a.reviews, a.forgotten), (1, 2, 1));
    assert_eq!((b.learned, b.reviews, b.forgotten), (0, 1, 0));
    assert_eq!((a.streak, b.streak), (2, 2));
    let stats = db.statistics(a.now, &calendar, "UTC+8".into(), 7)?;
    assert_eq!(
        (
            stats.today_new_word_count,
            stats.today_review_count,
            stats.current_streak_days
        ),
        (1, 3, 2)
    );
    let tomorrow = read(id(1)?, start + DAY_MICROS)?;
    assert_eq!(
        (tomorrow.learned, tomorrow.reviews, tomorrow.streak),
        (0, 0, 0)
    );
    Ok(())
}

#[test]
fn relearning_is_due_at_ten_minutes_while_review_uses_the_local_day() -> TestResult {
    let db = fixture()?;
    let calendar = CalendarContext::fixed(0)?;
    let selected = id(1)?;
    let read = |now| snapshot(&db, selected, Timestamp(now), &calendar, "UTC".into());
    let empty = read(0)?;
    assert_eq!(empty.availability.total_count, 0);
    assert_eq!(empty.next_step, None);
    for (n, state, due) in [
        (2, LearningState::Relearning, 600 * SECOND),
        (3, LearningState::Learning, 700 * SECOND),
        (4, LearningState::Review, DAY_MICROS - 1),
        (5, LearningState::Learning, DAY_MICROS),
        (6, LearningState::Review, -1),
        (7, LearningState::Learning, 599 * SECOND + 1),
    ] {
        let mut w = word(n)?;
        w.is_archived = n == 7;
        db.upsert_word(&w)?;
        let mut p = progress(n + 100, w.id)?;
        p.state = state;
        p.due_at = Timestamp(due);
        db.upsert_progress(&p)?;
    }
    let before = read(599 * SECOND)?;
    assert_eq!(before.availability.due_count, 2);
    assert_eq!(before.next_step, Some(Timestamp(600 * SECOND)));
    assert_eq!(before.refresh_at, Timestamp(600 * SECOND));
    let forecast = db.forecast(before.now, &calendar, Some(id(1)?))?;
    assert_eq!((forecast[0].count, forecast[1].count), (4, 1));
    let exact = read(600 * SECOND)?;
    assert_eq!(exact.availability.due_count, 3);
    assert_eq!(exact.next_step, Some(Timestamp(700 * SECOND)));
    let after = read(700 * SECOND)?;
    assert_eq!(after.availability.due_count, 4);
    assert_eq!(after.next_step, None);
    assert_eq!(after.refresh_at, Timestamp(DAY_MICROS));
    assert_eq!(read(DAY_MICROS)?.availability.due_count, 5);
    Ok(())
}

#[test]
fn streak_and_refresh_follow_23_and_25_hour_days() -> TestResult {
    for (offset_seconds, hours) in [(3600, 23), (-3600, 25)] {
        let db = fixture()?;
        db.upsert_word(&word(2)?)?;
        let calendar = CalendarContext::new(
            Timestamp(-4 * DAY_MICROS),
            Timestamp(4 * DAY_MICROS),
            0,
            vec![OffsetTransition {
                at: Timestamp(2 * HOUR),
                offset_seconds,
            }],
        )?;
        let midnight = hours * HOUR;
        db.insert_log(&log(10, id(2)?, -1)?)?;
        db.insert_log(&log(11, id(2)?, 0)?)?;
        db.insert_log(&log(12, id(2)?, midnight - 1)?)?;
        db.insert_log(&log(13, id(2)?, midnight)?)?;
        let before = snapshot(
            &db,
            id(1)?,
            Timestamp(midnight - 1),
            &calendar,
            "DST".into(),
        )?;
        let after = snapshot(&db, id(1)?, Timestamp(midnight), &calendar, "DST".into())?;
        assert_eq!(before.refresh_at, after.day_start);
        assert_eq!(after.day_start, Timestamp(midnight));
        assert_eq!((before.reviews, before.streak), (2, 2));
        assert_eq!((after.reviews, after.streak), (1, 3));
    }
    Ok(())
}

#[test]
fn home_snapshot_drives_the_real_queue_for_the_five_remaining_words() -> TestResult {
    let db = fixture()?;
    let calendar = CalendarContext::fixed(0)?;
    for n in 2..27 {
        db.upsert_word(&word(n)?)?;
        if n < 17 {
            db.upsert_progress(&progress(100 + n, id(n)?)?)?;
            let mut first = log(n + 200, id(n)?, 0)?;
            first.previous_state = LearningState::New;
            db.insert_log(&first)?;
        }
    }
    let data = snapshot(&db, id(1)?, Timestamp(HOUR), &calendar, "UTC".into())?;
    assert_eq!((data.learned, data.availability.new_count), (15, 10));
    let mut child = Command::new("node")
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .arg("../tests/daily-queue.mjs")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    serde_json::to_writer(
        child.stdin.take().ok_or("stdin")?,
        &(data, AppSettings::default()),
    )?;
    let output = child.wait_with_output()?;
    assert!(output.status.success());
    let new_limit = serde_json::from_slice(&output.stdout)?;
    let session = queue::start(
        &db,
        id(1)?,
        SessionMode::NewWordsOnly,
        Timestamp(HOUR),
        &calendar,
        QueuePolicy {
            new_limit,
            randomizes: false,
            ..Default::default()
        },
        "UTC".into(),
    )?;
    assert_eq!(session.cards.len(), 5);
    Ok(())
}
