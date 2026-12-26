use super::*;
use crate::db::{
    backup::RestorePolicy,
    tests::{book, id, log, progress, word},
};
use std::error::Error;
type TestResult = Result<(), Box<dyn Error>>;
fn fixture() -> Result<Database, Box<dyn Error>> {
    let db = Database::in_memory()?;
    db.track_backup_changes()?;
    db.upsert_book(&book()?)?;
    db.upsert_word(&word(2)?)?;
    db.upsert_progress(&progress(3, id(2)?)?)?;
    db.insert_log(&log(4, id(2)?, 100)?)?;
    Ok(db)
}

#[test]
fn same_day_replaces_then_seven_distinct_days_keep_manual_files() -> TestResult {
    let dir = tempfile::tempdir()?;
    let store = Store::new(dir.path());
    let db = fixture()?;
    store.save(&db, 1, Timestamp(10), false)?;
    let first = store.entries()?[0].clone();
    let manual = dir.path().join("我的词库.json");
    write_backup(&manual, &store.load(first.id)?, MAX_BACKUP)?;
    assert!(store.check_destination(&store.path(first.id)).is_err());
    let unknown = store.root.join("manual.json");
    fs::write(&unknown, b"independent")?;
    store.save(&db, 1, Timestamp(11), true)?;
    assert_eq!(store.entries()?.len(), 1);
    assert!(!store.path(first.id).exists());
    let second = store.entries()?[0].clone();
    for day in [2, 4, 7, 8, 9, 12, 16] {
        store.save(&db, day, Timestamp(100 * day), true)?;
    }
    assert_eq!(
        store.entries()?.iter().map(|e| e.day).collect::<Vec<_>>(),
        vec![16, 12, 9, 8, 7, 4, 2]
    );
    assert!(!store.path(second.id).exists());
    assert_eq!(fs::read(unknown)?, b"independent");
    assert_eq!(
        Backup::parse(&fs::read(manual)?)?.exported_at,
        Timestamp(10)
    );
    assert_eq!(fs::read_dir(&store.root)?.count(), 9);
    Ok(())
}

#[test]
fn disk_full_oversize_readback_and_index_failures_preserve_older_copy() -> TestResult {
    let dir = tempfile::tempdir()?;
    let store = Store::new(dir.path());
    let db = fixture()?;
    let now = Timestamp(1);
    store.save(&db, 1, now, true)?;
    let old = store.entries()?[0].clone();
    let old_index = fs::read(store.index())?;
    db.edit_book(Some(id(1)?), "changed", "", Timestamp(200))?;
    let current = Timestamp(300);
    let full = store.save_with(&db, 1, current, false, |path, _| {
        crate::settings::atomic_write_with(path, |f| {
            use std::io::Write;
            f.write_all(b"interrupted")?;
            Err(std::io::ErrorKind::StorageFull.into())
        })
        .map_err(|_| WRITE_ERROR.to_string())
    });
    assert_eq!(full, Err(WRITE_ERROR.into()));
    assert!(store
        .save_with(&db, 1, current, false, |p, b| write_backup(p, b, 16))
        .unwrap_err()
        .contains("256 MiB"));
    assert!(store
        .save_with(&db, 1, current, false, |p, _| fs::write(p, b"{")
            .map_err(|e| e.to_string()))
        .is_err());
    assert!(store
        .save_with(&db, 1, current, false, |p, b| {
            let mut different = b.clone();
            different.words[0].chinese_meaning = "changed".into();
            write_backup(p, &different, MAX_BACKUP)
        })
        .is_err());
    assert_eq!(fs::read(store.index())?, old_index);
    fs::write(store.index(), b"truncated")?;
    assert!(store.save(&db, 1, current, false).is_err());
    assert_eq!(fs::read(store.index())?, b"truncated");
    fs::write(store.index(), old_index)?;
    assert_eq!(store.load(old.id)?.exported_at, now);
    assert!(db.backup_schedule()?.first.is_some());
    assert_eq!(fs::read_dir(&store.root)?.count(), 2);
    Ok(())
}

#[test]
fn modified_valid_json_cannot_be_restored_exported_or_removed() -> TestResult {
    let dir = tempfile::tempdir()?;
    let store = Store::new(dir.path());
    let db = fixture()?;
    store.save(&db, 1, Timestamp(10), true)?;
    let old = store.entries()?[0].clone();
    let path = store.path(old.id);
    let mut modified = store.load(old.id)?;
    modified.words[0].chinese_meaning = "替换".into();
    write_backup(&path, &modified, MAX_BACKUP)?;
    assert!(store.load(old.id).is_err());
    store.save(&db, 1, Timestamp(20), true)?;
    assert_eq!(Backup::parse(&fs::read(path)?)?, modified);
    assert!(store.load(old.id).is_err());
    Ok(())
}

#[test]
fn changes_in_flight_discard_stale_backup_and_keep_pending_revision() -> TestResult {
    let dir = tempfile::tempdir()?;
    let store = Store::new(dir.path());
    let db = fixture()?;
    store.save(&db, 1, Timestamp(20), false)?;
    let old = store.entries()?;
    let other = book()?;
    let result = store.save_with(&db, 1, Timestamp(30), true, |p, b| {
        db.upsert_book(&other).map_err(|e| e.to_string())?;
        write_backup(p, b, MAX_BACKUP)
    });
    assert_eq!(result, Err(STALE.into()));
    assert_eq!(store.entries()?, old);
    assert!(db.backup_schedule()?.first.is_some());
    store.save(&db, 1, Timestamp(40), false)?;
    assert!(db.backup_schedule()?.first.is_none());
    Ok(())
}

#[test]
fn restore_to_empty_store_cancel_preview_then_commit_once() -> TestResult {
    let dir = tempfile::tempdir()?;
    let store = Store::new(dir.path());
    let db = fixture()?;
    let now = Timestamp(1000);
    store.save(&db, 1, now, false)?;
    let selected = store.load(store.entries()?[0].id)?;
    let dest = Database::in_memory()?;
    dest.track_backup_changes()?;
    let policy = RestorePolicy::Merge;
    let (revision, summary) = dest.restore_preview(&selected, policy)?;
    assert_eq!(
        (
            summary.inserted,
            summary.updated,
            summary.conflicts,
            summary.skipped
        ),
        (4, 0, 0, 0)
    );
    assert!(dest.backup_restore(&selected, policy, false).is_err());
    assert_eq!(dest.info()?.table_counts.word_books, 0);
    assert_eq!(dest.backup_schedule()?.revision, revision);
    assert_eq!(dest.restore_reviewed(&selected, policy, revision)?, summary);
    assert_eq!(dest.backup_export(now)?, selected);
    assert!(dest.restore_reviewed(&selected, policy, revision).is_err());
    let (revision, again) = dest.restore_preview(&selected, policy)?;
    assert_eq!((again.inserted, again.skipped, again.conflicts), (0, 4, 0));
    dest.restore_reviewed(&selected, policy, revision)?;
    assert_eq!(dest.backup_export(now)?, selected);
    Ok(())
}

#[test]
fn conflict_preview_matches_commit_for_all_policies() -> TestResult {
    for policy in [
        RestorePolicy::Merge,
        RestorePolicy::SkipExisting,
        RestorePolicy::Overwrite,
    ] {
        let db = fixture()?;
        let mut backup = db.backup_export(Timestamp(500))?;
        backup.books[0].name = "revision".into();
        backup.books[0].updated_at = Timestamp(300);
        let (revision, summary) = db.restore_preview(&backup, policy)?;
        assert_eq!(summary.conflicts, 1);
        assert_eq!(summary.inserted, 0);
        assert_eq!(
            summary.updated,
            match policy {
                RestorePolicy::Merge => 1,
                RestorePolicy::SkipExisting => 0,
                RestorePolicy::Overwrite => 4,
            }
        );
        assert_eq!(summary.updated + summary.skipped, 4);
        assert_eq!(db.restore_reviewed(&backup, policy, revision)?, summary);
    }
    Ok(())
}
