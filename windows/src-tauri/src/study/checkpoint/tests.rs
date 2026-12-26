use super::*;
use crate::db::tests::{book, id, progress, word};
use crate::study::time::LocalTimeContext;
use std::io::{BufRead, BufReader, Write};
use std::process::{Command, Stdio};

type TestResult<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;
// One second before local midnight UTC+8.
const NOW: Timestamp = Timestamp(1_727_971_199_000_000);

fn seed(db: &Database, count: u128) -> TestResult {
    db.upsert_book(&book()?)?;
    for n in 2..count + 2 {
        let mut item = word(n)?;
        item.japanese = format!("単語{n}");
        item.kana = "たんご".into();
        db.upsert_word(&item)?;
        let mut p = progress(n + 500, item.id)?;
        p.due_at = Timestamp(NOW.0 - 1);
        p.interval_days = 2;
        db.upsert_progress(&p)?;
    }
    Ok(())
}
fn context() -> Result<LocalTimeContext> {
    Ok(LocalTimeContext {
        name: "Test/UTC+8".into(),
        calendar: CalendarContext::fixed(28800)?,
    })
}
fn begin(db: &mut Database) -> TestResult<Opened> {
    Ok(start(
        db,
        book()?.id,
        SessionMode::DueReviewsOnly,
        QueuePolicy::default(),
        NOW,
        context()?,
        None,
    )?)
}
fn apply(db: &mut Database, ticket: Ticket, action: Action) -> Result<Change> {
    step(db, ticket, action, |_| Ok(context()?.calendar))
}
fn rate(word_id: Id, rating: ReviewRating, retry: bool) -> Action {
    Action::Rate {
        word_id,
        rating,
        now: NOW,
        retry,
    }
}

#[test]
fn rating_and_cursor_roll_back_together_then_lost_reply_cannot_replay() -> TestResult {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("study.db");
    let mut db = Database::open(&path)?;
    seed(&db, 1)?;
    let word_id = id(2)?;
    let before = db.fetch_progress(word_id)?;
    let start = begin(&mut db)?.ticket.ok_or("start")?;
    let revealed = apply(&mut db, start, Action::Reveal { word_id })?
        .ticket
        .ok_or("reveal")?;
    db.connection.execute_batch("CREATE TEMP TRIGGER fail_cursor BEFORE UPDATE ON study_checkpoint BEGIN SELECT RAISE(ABORT,'simulated write failure'); END;")?;
    assert!(apply(&mut db, revealed, rate(word_id, ReviewRating::Again, false)).is_err());
    assert_eq!(db.fetch_progress(word_id)?, before);
    assert_eq!(db.info()?.table_counts.review_logs, 0);
    assert_eq!(current(&db)?, Some(revealed));
    drop(db);

    let mut db = Database::open(&path)?;
    let reopened = resume(&mut db, revealed)?;
    assert!(reopened.group.ok_or("group")?.revealed);
    let ticket = reopened.ticket.ok_or("resume")?;
    apply(&mut db, ticket, rate(word_id, ReviewRating::Again, false))?;
    drop(db); // Committed, but the window never received the next ticket.
    let mut db = Database::open(&path)?;
    assert!(
        matches!(apply(&mut db,ticket,rate(word_id,ReviewRating::Again,false)),Err(e) if e.code=="stale")
    );
    let next = notice(&db)?.ok_or("notice")?;
    assert_eq!(next.phase, "卡片重试");
    let resumed = resume(&mut db, next.ticket)?;
    let retry = apply(
        &mut db,
        resumed.ticket.ok_or("retry")?,
        Action::Reveal { word_id },
    )?
    .ticket
    .ok_or("ticket")?;
    assert!(apply(&mut db, retry, rate(word_id, ReviewRating::Good, false)).is_err());
    assert!(
        apply(&mut db, retry, rate(word_id, ReviewRating::Easy, true))?
            .ticket
            .is_none()
    );
    assert!(notice(&db)?.is_none());
    assert_eq!(db.info()?.table_counts.review_logs, 1);
    assert_eq!(
        db.fetch_progress(word_id)?.ok_or("progress")?.review_count,
        before.ok_or("prior")?.review_count + 1
    );
    Ok(())
}

#[test]
fn competing_instances_can_only_commit_one_rating() -> TestResult {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("study.db");
    let mut first = Database::open(&path)?;
    seed(&first, 1)?;
    let mut second = Database::open(&path)?;
    let word_id = id(2)?;
    let ticket = begin(&mut first)?.ticket.ok_or("ticket")?;
    let owned = resume(&mut second, ticket)?.ticket.ok_or("ticket")?;
    assert!(discard(&first, ticket, true).is_err());
    assert!(apply(&mut first, ticket, Action::Reveal { word_id }).is_err());
    let ticket = apply(&mut second, owned, Action::Reveal { word_id })?
        .ticket
        .ok_or("ticket")?;
    let gate = std::sync::Arc::new(std::sync::Barrier::new(2));
    let jobs = [first, second].map(|mut db| {
        let gate = gate.clone();
        std::thread::spawn(move || {
            gate.wait();
            apply(&mut db, ticket, rate(word_id, ReviewRating::Good, false))
                .map(|_| "ok")
                .unwrap_or_else(|e| e.code)
        })
    });
    let mut results = Vec::new();
    for job in jobs {
        results.push(job.join().map_err(|_| "join")?);
    }
    results.sort_unstable();
    assert_eq!(results, ["ok", "stale"]);
    let db = Database::open(&path)?;
    assert_eq!(db.info()?.table_counts.review_logs, 1);
    assert_eq!(notice(&db)?.ok_or("notice")?.phase, "拼写练习");
    Ok(())
}

#[test]
fn valid_until_related_word_progress_or_log_changes_and_discard_is_explicit() -> TestResult {
    let mut db = Database::in_memory()?;
    seed(&db, 1)?;
    let word_id = id(2)?;
    let ticket = begin(&mut db)?.ticket.ok_or("start")?;
    assert!(begin(&mut db).is_err());
    assert!(start(
        &mut db,
        book()?.id,
        SessionMode::NewWordsOnly,
        QueuePolicy::default(),
        NOW,
        context()?,
        Some(ticket)
    )?
    .ticket
    .is_none());
    assert_eq!(current(&db)?, Some(ticket));
    let ticket = apply(
        &mut db,
        ticket,
        Action::Favorite {
            word_id,
            expected: true,
        },
    )?
    .ticket
    .ok_or("favorite")?;
    let ticket = apply(&mut db, ticket, Action::Reveal { word_id })?
        .ticket
        .ok_or("reveal")?;
    let ticket = apply(&mut db, ticket, Action::Page { word_id, page: 1 })?
        .ticket
        .ok_or("page")?;
    let resumed = resume(&mut db, ticket)?;
    assert!(!resumed.cards[0].is_favorite);
    let group = resumed.group.ok_or("group")?;
    assert!(group.revealed);
    assert_eq!(group.card_page, 1);
    let change = apply(
        &mut db,
        resumed.ticket.ok_or("ticket")?,
        rate(word_id, ReviewRating::Good, false),
    )?;
    let ticket = change.ticket.ok_or("spelling")?;
    let original = db.fetch_word(word_id)?.ok_or("word")?;
    let mut edit = original.clone();
    edit.chinese_meaning = "更新".into();
    db.upsert_word(&edit)?;
    assert!(!notice(&db)?.ok_or("notice")?.valid);
    assert!(resume(&mut db, ticket).is_err());
    db.upsert_word(&original)?;
    let p = db.fetch_progress(word_id)?.ok_or("progress")?;
    let mut different = p.clone();
    different.due_at = NOW;
    db.upsert_progress(&different)?;
    assert!(!notice(&db)?.ok_or("notice")?.valid);
    db.upsert_progress(&p)?;
    assert!(notice(&db)?.ok_or("notice")?.valid);
    db.connection
        .execute("UPDATE review_logs SET rating='hard'", [])?;
    assert!(!notice(&db)?.ok_or("notice")?.valid);
    assert!(discard(&db, ticket, false).is_err());
    assert_eq!(current(&db)?, Some(ticket));
    discard(&db, ticket, true)?;
    assert!(notice(&db)?.is_none());
    assert_eq!(db.info()?.table_counts.review_logs, 1);
    Ok(())
}

// Drive the production TypeScript state machine through the same serde messages
// as Tauri, using a new SQLite connection at every simulated window restart.
#[test]
fn real_controller_reopens_last_eight_in_order_and_enriches_original_twenty() -> TestResult {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("study.db");
    let mut db = Database::open(&path)?;
    seed(&db, 20)?;
    let mut child = Command::new("node")
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .arg("../tests/study-reopen.mjs")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()?;
    let mut input = child.stdin.take().ok_or("input")?;
    let mut reopened = 0;
    let mut logs = HashSet::new();
    let mut tested_failure = false;
    for line in BufReader::new(child.stdout.take().ok_or("output")?).lines() {
        let req: serde_json::Value = serde_json::from_str(&line?)?;
        let response = match req["op"].as_str() {
            Some("start") => serde_json::to_value(begin(&mut db)?)?,
            Some("reopen") => {
                drop(db);
                db = Database::open(&path)?;
                let n = notice(&db)?.ok_or("notice")?;
                assert!(n.valid);
                reopened += 1;
                if req["checkEight"] == true {
                    assert_eq!(n.remaining, 8);
                    assert_eq!(n.phase, "假名拼写");
                    assert_eq!(db.info()?.table_counts.review_logs, 20);
                }
                let body: Vec<u8> =
                    db.connection
                        .query_row("SELECT payload FROM study_checkpoint", [], |r| r.get(0))?;
                assert!(!std::str::from_utf8(&body)?.contains("PRIVATE_DRAFT"));
                serde_json::to_value(resume(&mut db, n.ticket)?)?
            }
            Some("step") => {
                let ticket = serde_json::from_value(req["ticket"].clone())?;
                let action = serde_json::from_value(req["action"].clone())?;
                if matches!(action, Action::Complete { .. }) && !tested_failure {
                    db.connection.execute_batch("CREATE TEMP TRIGGER fail_finish BEFORE DELETE ON study_checkpoint BEGIN SELECT RAISE(ABORT,'simulated interruption'); END;")?;
                    assert!(apply(&mut db, ticket, action).is_err());
                    assert_eq!(current(&db)?, Some(ticket));
                    assert_eq!(
                        db.connection.query_row(
                            "SELECT sum(spelling_wrong_count) FROM review_logs",
                            [],
                            |r| r.get::<_, i64>(0)
                        )?,
                        0
                    );
                    tested_failure = true;
                    serde_json::json!({"code":"save"})
                } else {
                    let result = apply(&mut db, ticket, action)?;
                    if let Some(commit) = &result.formal {
                        assert!(logs.insert(commit.log_id));
                    }
                    serde_json::to_value(result)?
                }
            }
            _ => return Err("unknown request".into()),
        };
        writeln!(input, "{response}")?;
        input.flush()?;
    }
    assert!(child.wait()?.success());
    assert!(reopened >= 5 && tested_failure);
    assert_eq!(logs.len(), 20);
    assert_eq!(db.info()?.table_counts.review_logs, 20);
    assert!(notice(&db)?.is_none());
    let mut errors = 0;
    for id in logs {
        errors += db
            .study_log(id)?
            .ok_or("missing original log")?
            .spelling_wrong_count;
    }
    assert_eq!(errors, 1);
    Ok(())
}

#[test]
fn restoring_an_older_backup_invalidates_the_cursor_without_exporting_it() -> TestResult {
    use crate::db::backup::RestorePolicy;
    let mut db = Database::in_memory()?;
    seed(&db, 1)?;
    let before = db.backup_export(NOW)?;
    let ticket = begin(&mut db)?.ticket.ok_or("start")?;
    let word_id = id(2)?;
    let ticket = apply(&mut db, ticket, Action::Reveal { word_id })?
        .ticket
        .ok_or("reveal")?;
    assert_eq!(db.backup_export(NOW)?, before);
    let ticket = apply(&mut db, ticket, rate(word_id, ReviewRating::Good, false))?
        .ticket
        .ok_or("spell")?;
    let export = db.backup_export(NOW)?;
    assert_eq!((export.format_version, export.database_schema), (2, 3));
    let other = Database::in_memory()?;
    other.backup_restore(&export, RestorePolicy::Merge, true)?;
    assert!(notice(&other)?.is_none());
    assert_eq!(other.info()?.table_counts.review_logs, 1);
    db.backup_restore(&before, RestorePolicy::Overwrite, true)?;
    assert!(!notice(&db)?.ok_or("invalid")?.valid);
    assert!(resume(&mut db, ticket).is_err());
    assert_eq!(db.info()?.table_counts.review_logs, 1);
    Ok(())
}

#[test]
fn corrupt_payload_is_visible_and_replacement_is_atomic() -> TestResult {
    let mut db = Database::in_memory()?;
    seed(&db, 2)?;
    let ticket = begin(&mut db)?.ticket.ok_or("ticket")?;
    db.connection
        .execute("UPDATE study_checkpoint SET payload=x'00'", [])?;
    assert!(!notice(&db)?.ok_or("notice")?.valid);
    assert!(resume(&mut db, ticket).is_err());
    db.connection.execute_batch("CREATE TEMP TRIGGER fail_start BEFORE INSERT ON study_checkpoint BEGIN SELECT RAISE(ABORT,'failed start'); END;")?;
    let replace = |db: &mut Database| {
        start(
            db,
            id(1).expect("book"),
            SessionMode::Mixed,
            QueuePolicy::default(),
            NOW,
            context()?,
            Some(ticket),
        )
    };
    assert!(replace(&mut db).is_err());
    assert_eq!(current(&db)?, Some(ticket));
    db.connection.execute("DROP TRIGGER fail_start", [])?;
    assert_ne!(replace(&mut db)?.ticket.ok_or("replacement")?.id, ticket.id);
    assert!(notice(&db)?.ok_or("replacement")?.valid);
    assert!(discard(&db, ticket, true).is_err());
    Ok(())
}
