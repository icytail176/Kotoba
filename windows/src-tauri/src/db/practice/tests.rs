use super::*;
use crate::db::{
    models::*,
    tests::{book, id, log, progress, word},
};
use crate::srs::{calendar::OffsetTransition, models::DAY_MICROS};
use crate::study::{checkpoint, models::SessionMode, queue::QueuePolicy, time::LocalTimeContext};
use std::process::{Command, Stdio};

type TestResult<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;
const NOW: Timestamp = Timestamp(1_800_000_000_000_000);
fn fixture(db: &Database, count: u128) -> TestResult {
    db.upsert_book(&book()?)?;
    for n in 2..count + 2 {
        let mut w = word(n)?;
        w.japanese = format!("単語{n}");
        w.kana = "たんご".into();
        db.upsert_word(&w)?;
        let mut p = progress(100 + n, w.id)?;
        p.due_at = Timestamp(NOW.0 - 1);
        db.upsert_progress(&p)?;
    }
    Ok(())
}
fn history(period: Period) -> TestResult<Source> {
    Ok(Source::Book {
        book_id: id(1)?,
        period,
    })
}
fn review(n: u128, word: u128) -> TestResult<ReviewLog> {
    let mut l = log(n, id(word)?, NOW.0)?;
    l.rating = ReviewRating::Hard;
    l.error_types.clear();
    l.reading_wrong_count = 0;
    l.spelling_wrong_count = 0;
    Ok(l)
}

#[test]
fn practice_book_uses_civil_midnights_across_dst_and_word_uses_full_history() -> TestResult {
    let db = Database::in_memory()?;
    fixture(&db, 1)?;
    let hour = DAY_MICROS / 24;
    let calendar = CalendarContext::new(
        Timestamp(0),
        Timestamp(40 * DAY_MICROS),
        0,
        vec![OffsetTransition {
            at: Timestamp(18 * DAY_MICROS + 2 * hour),
            offset_seconds: 3600,
        }],
    )?;
    let now = Timestamp(20 * DAY_MICROS + hour / 2);
    let today = 20 * DAY_MICROS - hour;
    let week = 14 * DAY_MICROS;
    for (n, at) in [week - 1, week, today - 1, today, now.0, now.0 + 1]
        .into_iter()
        .enumerate()
    {
        db.insert_log(&log(20 + n as u128, id(2)?, at)?)?;
    }
    for (source, count) in [
        (history(Period::Today)?, 2),
        (history(Period::LastWeek)?, 4),
        (Source::Word { word_id: id(2)? }, 5),
    ] {
        let result = db.practice_history(source, now, &calendar)?;
        assert_eq!(result.len(), 1);
        let evidence = &result[0].evidence;
        assert_eq!(evidence.len(), 1);
        assert_eq!(evidence[0].count, count);
        assert_eq!(evidence[0].latest, now);
    }
    Ok(())
}

#[test]
fn practice_exact_group_log_ids_deduplicate_and_metadata_alone_never_implies_error() -> TestResult {
    let db = Database::in_memory()?;
    fixture(&db, 2)?;
    let calendar = CalendarContext::fixed(28800)?;
    let mut legacy = review(20, 2)?;
    legacy.question_direction_raw_value = Some("expressionToReading".into());
    legacy.typed_answer = Some("誤答".into());
    legacy.expected_answer = Some("たんご".into());
    legacy.repeated_wrong_count = 4;
    db.insert_log(&legacy)?;
    assert!(db
        .practice_history(history(Period::Today)?, NOW, &calendar)?
        .is_empty());
    let mut multi = review(21, 2)?;
    multi.rating = ReviewRating::Again;
    multi.reading_wrong_count = 3;
    multi.error_types = vec![
        ReviewErrorType::ExpressionDirection,
        ReviewErrorType::Spelling,
    ];
    db.insert_log(&multi)?;
    let mut outside = review(22, 2)?;
    outside.error_types = vec![ReviewErrorType::ReadingDirection];
    db.insert_log(&outside)?;
    let mut other = review(23, 3)?;
    other.error_types = vec![ReviewErrorType::Meaning];
    db.insert_log(&other)?;
    let source = Source::Group {
        log_ids: vec![legacy.id, multi.id, multi.id, id(99)?],
    };
    let group = db.practice_history(source, NOW, &calendar)?;
    assert_eq!(group.len(), 1);
    assert_eq!(group[0].id, id(2)?);
    assert_eq!(group[0].evidence.len(), 1);
    let item = &group[0].evidence[0];
    assert!(item.meaning && item.spelling && item.reading);
    assert_eq!(item.count, 1);
    let all = db.practice_history(history(Period::Today)?, NOW, &calendar)?;
    assert_eq!(all.len(), 2);
    assert!(all[0]
        .evidence
        .iter()
        .any(|e| e.reading && !e.spelling && !e.meaning));
    assert!(all[1].evidence[0].meaning);
    assert!(db
        .practice_history(
            Source::Group {
                log_ids: vec![id(21)?; 301]
            },
            NOW,
            &calendar
        )
        .is_err());
    Ok(())
}

#[test]
fn practice_excludes_other_books_orphans_archives_mastered_and_reset_words() -> TestResult {
    let db = Database::in_memory()?;
    fixture(&db, 7)?;
    for n in 2..=8 {
        db.insert_log(&log(n + 30, id(n)?, NOW.0)?)?;
    }
    let mut second = book()?;
    second.id = id(90)?;
    second.name = "Other".into();
    db.upsert_book(&second)?;
    let mut other = word(3)?;
    other.word_book_id = Some(second.id);
    db.upsert_word(&other)?;
    let mut orphan = word(4)?;
    orphan.word_book_id = None;
    db.upsert_word(&orphan)?;
    let mut archived = word(5)?;
    archived.is_archived = true;
    db.upsert_word(&archived)?;
    let mut mastered = progress(106, id(6)?)?;
    mastered.state = LearningState::Suspended;
    db.upsert_progress(&mastered)?;
    db.connection
        .execute("DELETE FROM learning_progress WHERE word_id=?1", [id(7)?])?;
    let mut new = progress(108, id(8)?)?;
    new.state = LearningState::New;
    db.upsert_progress(&new)?;
    let calendar = CalendarContext::fixed(0)?;
    let result = db.practice_history(history(Period::LastWeek)?, NOW, &calendar)?;
    assert_eq!(result.iter().map(|w| w.id).collect::<Vec<_>>(), [id(2)?]);
    for n in 4..=8 {
        assert!(db
            .practice_history(Source::Word { word_id: id(n)? }, NOW, &calendar)?
            .is_empty());
    }
    db.reset_book(id(1)?, true, NOW)?;
    assert_eq!(db.info()?.table_counts.review_logs, 7);
    assert!(db
        .practice_history(history(Period::Today)?, NOW, &calendar)?
        .is_empty());
    Ok(())
}

fn snapshot(db: &Database, calendar: &CalendarContext) -> TestResult<serde_json::Value> {
    let checkpoint: (String, i64, Vec<u8>) = db.connection.query_row(
        "SELECT session_id,sequence,payload FROM study_checkpoint",
        [],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    )?;
    let schedule = db.backup_schedule()?;
    Ok(serde_json::json!({
        "records":db.read_backup(NOW)?,
        "forecast":db.forecast(NOW,calendar,Some(id(1)?))?,
        "statistics":db.statistics(NOW,calendar,"Test".into(),7)?,
        "checkpoint":checkpoint,
        "backup":[schedule.first,schedule.last,Some(schedule.revision)]
    }))
}

#[test]
fn practice_real_round_exit_retry_and_finish_leave_formal_data_and_checkpoint_identical(
) -> TestResult {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("practice.sqlite3");
    let mut db = Database::open(&path)?;
    db.track_backup_changes()?;
    fixture(&db, 3)?;
    for n in 2..=4 {
        let mut l = review(10 + n, n)?;
        match n {
            2 => l.rating = ReviewRating::Again,
            3 => l.spelling_wrong_count = 1,
            _ => l.reading_wrong_count = 1,
        }
        db.insert_log(&l)?;
    }
    let calendar = CalendarContext::fixed(28800)?;
    let started = checkpoint::start(
        &mut db,
        id(1)?,
        SessionMode::DueReviewsOnly,
        QueuePolicy {
            randomizes: false,
            ..QueuePolicy::default()
        },
        NOW,
        LocalTimeContext {
            name: "Test".into(),
            calendar: calendar.clone(),
        },
        None,
    )?;
    let ticket = started.ticket.ok_or("missing study ticket")?;
    let active = checkpoint::step(
        &mut db,
        ticket,
        checkpoint::Action::Reveal {
            word_id: started.cards[0].word.word.id,
        },
        |_| Ok(calendar.clone()),
    )?;
    let before = snapshot(&db, &calendar)?;
    let changes = db.connection.total_changes();
    db.connection.pragma_update(None, "query_only", true)?;
    for mode in ["exit", "retry", "finish"] {
        let data = db.practice_history(history(Period::LastWeek)?, NOW, &calendar)?;
        assert_eq!(data.len(), 3);
        let mut child = Command::new("node")
            .current_dir(env!("CARGO_MANIFEST_DIR"))
            .args(["../tests/practice-persistence.mjs", mode])
            .stdin(Stdio::piped())
            .spawn()?;
        serde_json::to_writer(child.stdin.take().ok_or("stdin")?, &data)?;
        assert!(child.wait()?.success());
        assert_eq!(before, snapshot(&db, &calendar)?);
        assert_eq!(db.connection.total_changes(), changes);
    }
    drop(db);
    let mut db = Database::open(&path)?;
    assert_eq!(before, snapshot(&db, &calendar)?);
    let resumed = checkpoint::resume(&mut db, active.ticket.ok_or("paused")?)?;
    assert_eq!(resumed.cards[0].word.word.id, started.cards[0].word.word.id);
    Ok(())
}
