//! Test-only probe installed into temporary W1 and candidate trees by compare-performance.py.
use crate::{
    db::{models::*, Database},
    srs::calendar::CalendarContext,
    study::queue,
    vocabulary::Manifest,
};
#[cfg(feature = "measure_current")]
use std::thread;
use std::{error::Error, path::Path, time::Instant};

type Result<T = ()> = std::result::Result<T, Box<dyn Error>>;
const NOW: Timestamp = Timestamp(1_791_114_000_123_456);

fn millis(start: Instant) -> f64 {
    (start.elapsed().as_secs_f64() * 1_000_000.0).round() / 1000.0
}

fn median(mut samples: Vec<f64>) -> f64 {
    samples.sort_by(f64::total_cmp);
    samples[samples.len() / 2]
}

fn initialize(path: &Path) -> Result<Database> {
    let mut db = Database::open_app_data(path)?;
    db.import_builtin(&Manifest::embedded()?, NOW)?;
    crate::settings::SettingsStore::open(path)?;
    #[cfg(feature = "measure_current")]
    db.track_backup_changes()?;
    Ok(db)
}

fn history(db: &Database, book: Id) -> Result {
    // 400 words, 300 formal reviews each, one day apart per word.
    let tx = db.connection.unchecked_transaction()?;
    tx.execute(
        "CREATE TEMP TABLE sample AS SELECT row_number() OVER (ORDER BY canonical_key) AS i,id
         FROM vocabulary_words WHERE word_book_id=?1 ORDER BY canonical_key LIMIT 400",
        [book],
    )?;
    tx.execute(
        "INSERT INTO learning_progress
         SELECT printf('10000000-0000-4000-8000-%012d',i),id,'review',?1,1,300,0,?1-1,?1-300*86400000000,?1 FROM sample",
        [NOW],
    )?;
    tx.execute(
        "WITH RECURSIVE days(d) AS (VALUES(0) UNION ALL SELECT d+1 FROM days WHERE d<299)
         INSERT INTO review_logs
         SELECT printf('20000000-0000-4000-8000-%012d',400*d+i), id, ?1-d*86400000000-i,
            'good','review','review',1,1,?1-(d-1)*86400000000-i,'',NULL,NULL,NULL,0,0,0
         FROM days CROSS JOIN sample",
        [NOW],
    )?;
    tx.commit()?;
    assert_eq!(db.info()?.table_counts.review_logs, 120000);
    Ok(())
}

fn home(db: &Database, book: Id, calendar: &CalendarContext) -> Result {
    db.browse_books()?;
    db.forecast(NOW, calendar, Some(book))?;
    db.random_example(Some(book))?;
    #[cfg(not(feature = "measure_current"))]
    {
        queue::availability(db, book, NOW, calendar, "UTC".into())?;
        db.statistics(NOW, calendar, "UTC".into(), 7)?;
    }
    #[cfg(feature = "measure_current")]
    {
        use crate::db::practice::{Period, Source};
        db.earliest_log()?;
        crate::study::daily::snapshot(db, book, NOW, calendar, "UTC".into())?;
        crate::study::checkpoint::notice(db)?;
        db.practice_history(
            Source::Book {
                book_id: book,
                period: Period::LastWeek,
            },
            NOW,
            calendar,
        )?;
    }
    Ok(())
}

fn ratings(db: &mut Database, book: Id, calendar: &CalendarContext) -> Result<f64> {
    use crate::study::models::SessionMode;
    let policy = queue::QueuePolicy {
        randomizes: false,
        ..Default::default()
    };
    let mut times = Vec::new();
    #[cfg(not(feature = "measure_current"))]
    {
        use crate::study::{models::FormalRequest, service};
        let group = queue::start(
            db,
            book,
            SessionMode::DueReviewsOnly,
            NOW,
            calendar,
            policy,
            "UTC".into(),
        )?;
        for card in group.cards {
            let request = FormalRequest {
                word_id: card.word.word.id,
                expected_progress: card.expected_progress,
                rating: ReviewRating::Good,
                now: NOW,
            };
            let start = Instant::now();
            service::formal(db, request, calendar)?;
            times.push(millis(start));
        }
    }
    #[cfg(feature = "measure_current")]
    {
        use crate::study::{
            checkpoint::{self, Action},
            time::LocalTimeContext,
        };
        let context = LocalTimeContext {
            name: "UTC".into(),
            calendar: calendar.clone(),
        };
        let group = checkpoint::start(
            db,
            book,
            SessionMode::DueReviewsOnly,
            policy,
            NOW,
            context,
            None,
        )?;
        let mut ticket = group.ticket.ok_or("missing checkpoint")?;
        for card in group.cards {
            let word_id = card.word.word.id;
            let rules = |_| Ok(calendar.clone());
            let reveal = checkpoint::step(db, ticket, Action::Reveal { word_id }, rules)?
                .ticket
                .ok_or("missing reveal")?;
            let action = Action::Rate {
                word_id,
                rating: ReviewRating::Good,
                now: NOW,
                retry: false,
            };
            let start = Instant::now();
            ticket = checkpoint::step(db, reveal, action, rules)?
                .ticket
                .ok_or("missing rating")?;
            times.push(millis(start));
        }
    }
    assert_eq!(times.len(), 20);
    assert_eq!(db.info()?.table_counts.review_logs, 120020);
    Ok(median(times))
}

fn search(db: &Database) -> Result<f64> {
    let start = Instant::now();
    assert!(db.browse_search("食べる", 8, 0)?.total > 0);
    Ok(millis(start))
}

#[test]
fn rc_data_workload() -> Result {
    let clock = CalendarContext::fixed(0)?;
    let mut fresh = Vec::new();
    let mut reopen = Vec::new();
    let dir = tempfile::tempdir()?;
    for i in 0..3 {
        let path = dir.path().join(i.to_string());
        let start = Instant::now();
        let db = initialize(&path)?;
        fresh.push(millis(start));
        assert_eq!(db.info()?.table_counts.vocabulary_words, 10609);
    }
    let path = dir.path().join("2");
    let book = {
        let db = Database::open_app_data(&path)?;
        let book = db
            .list_builtin_word_books()?
            .into_iter()
            .find(|b| b.jlpt_level == "N3")
            .ok_or("N3")?
            .id;
        history(&db, book)?;
        book
    };
    for _ in 0..3 {
        let start = Instant::now();
        let _db = initialize(&path)?;
        reopen.push(millis(start));
    }
    let mut db = initialize(&path)?;
    let mut homes = Vec::new();
    let mut searches = Vec::new();
    home(&db, book, &clock)?;
    search(&db)?;
    for _ in 0..7 {
        let start = Instant::now();
        home(&db, book, &clock)?;
        homes.push(millis(start));
        searches.push(search(&db)?);
    }
    let rating = ratings(&mut db, book, &clock)?;
    let mut exports = Vec::new();
    for _ in 0..3 {
        let start = Instant::now();
        let backup = db.backup_export(NOW)?;
        let data = serde_json::to_vec(&backup)?;
        std::fs::write(path.join("manual.json"), data)?;
        exports.push(millis(start));
        assert_eq!(backup.logs.len(), 120020);
    }
    let result = serde_json::json!({
        "current": cfg!(feature="measure_current"), "words":10609, "history":120000,
        "freshMs":median(fresh), "reopenMs":median(reopen), "homeMs":median(homes),
        "searchMs":median(searches), "ratingMs":rating,"exportMs":median(exports),
    });
    #[cfg(feature = "measure_current")]
    let mut result = result;
    // W1 did not have automatic backup. Measure actual parallel search only on the candidate.
    #[cfg(feature = "measure_current")]
    {
        let worker = Database::open_app_data(&path)?;
        let store = super::store::Store::new(&path);
        let (sender, receiver) = std::sync::mpsc::channel();
        let handle = thread::spawn(move || {
            sender.send(()).expect("measurement start");
            let start = Instant::now();
            store.save(&worker, clock.day_index(NOW).expect("day"), NOW, true)?;
            Ok::<_, String>(millis(start))
        });
        receiver.recv()?;
        let mut concurrent = Vec::new();
        while !handle.is_finished() {
            concurrent.push(search(&db)?);
            thread::sleep(std::time::Duration::from_millis(20));
        }
        result["automaticMs"] = handle.join().map_err(|_| "backup thread")??.into();
        result["searchSamples"] = concurrent.len().into();
        assert!(!concurrent.is_empty());
        result["searchDuringBackupMs"] = median(concurrent).into();
    }
    std::fs::write(
        std::env::var("KOTOBA_MEASURE_FILE")?,
        serde_json::to_vec(&result)?,
    )?;
    Ok(())
}
