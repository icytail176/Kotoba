use super::{
    backup::{Backup, RestorePolicy},
    csv::{self, DuplicatePolicy, ImportTarget},
    migrations,
    models::*,
    product_mutations::WordEdit,
    Database,
};
use crate::vocabulary::Manifest;
use rusqlite::Connection;
type TestResult = Result<(), Box<dyn std::error::Error>>;

#[test]
fn quoted_bom_and_physical_lines() {
    let plan = csv::parse("\u{feff}\"expression\",\"reading\",\"meaningChinese\"\r\n猫,ねこ,\"猫\r\n小猫\"\r\n雨,,雨\r\n水,みず,水");
    assert_eq!(plan.rows.len(), 2);
    assert_eq!(plan.rows[0].meaning_chinese, "猫\n小猫");
    assert_eq!(plan.rows[1].row, 5);
    assert_eq!(plan.errors[0].row, 4);
}

fn edit(w: &VocabularyWord, meaning: &str) -> WordEdit {
    WordEdit {
        id: Some(w.id),
        book_id: w.word_book_id.expect("fixture book"),
        expression: w.japanese.clone(),
        reading: w.kana.clone(),
        meaning_chinese: meaning.into(),
        part_of_speech: w.part_of_speech.clone(),
        jlpt_level: w.jlpt_level.clone(),
        example_japanese: w.example_japanese.clone(),
        example_chinese: w.example_chinese.clone(),
        tags: w.tags.clone(),
        is_favorite: true,
    }
}

#[test]
fn reopen_repair_and_upgrade_preserve_local_choices() -> TestResult {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("reopen.sqlite3");
    let mut m = Manifest::embedded()?;
    let mut db = Database::open(&path)?;
    db.import_builtin(&m, Timestamp(1))?;
    let keys = m
        .entries
        .iter()
        .take(5)
        .map(|e| Id::parse(&e.canonical_id))
        .collect::<Result<Vec<_>, _>>()?;
    let w = db.get_word_by_canonical_id(keys[0])?.ok_or("missing")?;
    db.edit_word(edit(&w, "自定义解释"), Timestamp(2))?;
    let deleted = db.get_word_by_canonical_id(keys[1])?.ok_or("missing")?;
    assert!(db.delete_word(deleted.id, false).is_err());
    db.delete_word(deleted.id, true)?;
    let csv_word = db.get_word_by_canonical_id(keys[2])?.ok_or("missing")?;
    let plan = csv::parse(&format!(
        "expression,reading,meaningChinese\n{},{},导入解释",
        csv_word.japanese, csv_word.kana
    ));
    db.csv_import(
        &plan,
        ImportTarget {
            book_id: csv_word.word_book_id,
            new_book_name: None,
        },
        DuplicatePolicy::Update,
        true,
        Timestamp(3),
    )?;
    drop(db);
    let mut db = Database::open(&path)?;
    db.import_builtin(&m, Timestamp(4))?;
    assert_eq!(
        db.fetch_word(w.id)?.ok_or("edit")?.chinese_meaning,
        "自定义解释"
    );
    assert!(db.get_word_by_canonical_id(keys[1])?.is_none());
    assert_eq!(
        db.fetch_word(csv_word.id)?.ok_or("csv")?.chinese_meaning,
        "导入解释"
    );
    let before = db.connection.total_changes();
    db.import_builtin(&m, Timestamp(5))?;
    assert_eq!(db.connection.total_changes(), before);
    db.connection.execute(
        "DELETE FROM vocabulary_words WHERE canonical_id=?1",
        [keys[3]],
    )?;
    assert_eq!(db.import_builtin(&m, Timestamp(6))?.inserted_words, 1);
    assert!(db.get_word_by_canonical_id(keys[3])?.is_some());
    assert!(db.get_word_by_canonical_id(keys[1])?.is_none());
    m.manifest_version = 2;
    m.entries[0].meaning_chinese = "上游释义".into();
    m.entries[0].example_chinese = "上游例句".into();
    m.entries[2].meaning_chinese = "上游修正".into();
    m.entries[4].meaning_chinese = "未编辑词更新".into();
    db.import_builtin(&m, Timestamp(7))?;
    let current = db.fetch_word(w.id)?.ok_or("missing")?;
    assert_eq!(current.chinese_meaning, "自定义解释");
    assert!(current.is_favorite);
    assert_eq!(current.example_chinese, "上游例句");
    assert_eq!(
        db.fetch_word(csv_word.id)?
            .ok_or("missing")?
            .chinese_meaning,
        "导入解释"
    );
    assert_eq!(
        db.get_word_by_canonical_id(keys[4])?
            .ok_or("missing")?
            .chinese_meaning,
        "未编辑词更新"
    );
    assert!(db.get_word_by_canonical_id(keys[1])?.is_none());
    Ok(())
}

#[test]
fn legacy_backup_and_schema_three_migration_rollback() -> TestResult {
    let mut c = Connection::open_in_memory()?;
    migrations::apply_plan(&mut c, &migrations::MIGRATIONS[..2])?;
    c.execute_batch("CREATE INDEX logs_by_date ON review_logs(id);")?;
    assert!(migrations::apply(&mut c).is_err());
    assert_eq!(
        c.pragma_query_value(None, "user_version", |r| r.get::<_, u32>(0))?,
        2
    );
    c.execute_batch("DROP INDEX logs_by_date;")?;
    migrations::apply(&mut c)?;
    let db = Database { connection: c };
    assert_eq!(db.info()?.schema_version, 4);
    let old=br#"{"format":"kotoba-windows-local","formatVersion":1,"databaseSchema":2,"manifestVersion":null,"exportedAt":1,"books":[],"words":[],"progress":[],"logs":[]}"#;
    db.backup_restore(&Backup::parse(old)?, RestorePolicy::Merge, true)?;
    Ok(())
}

#[test]
fn backups_preserve_deletions_and_edits_but_never_remove_local_study_data() -> TestResult {
    use super::tests::{log, progress};
    let m = Manifest::embedded()?;
    let mut src = Database::in_memory()?;
    src.import_builtin(&m, Timestamp(1))?;
    let keys = m
        .entries
        .iter()
        .take(3)
        .map(|e| Id::parse(&e.canonical_id))
        .collect::<Result<Vec<_>, _>>()?;
    let edited = src.get_word_by_canonical_id(keys[0])?.ok_or("missing")?;
    src.edit_word(edit(&edited, "导出的释义"), Timestamp(2))?;
    let before = src.backup_export(Timestamp(3))?;
    for &id in &keys[1..] {
        src.delete_word(src.get_word_by_canonical_id(id)?.ok_or("missing")?.id, true)?;
    }
    let backup = Backup::parse(&serde_json::to_vec(&src.backup_export(Timestamp(4))?)?)?;
    let mut bad = backup.clone();
    bad.deleted_builtin_ids.push(keys[0]);
    assert!(bad.validate().is_err());
    let mut dst = Database::in_memory()?;
    dst.import_builtin(&m, Timestamp(10))?;
    let active = dst.get_word_by_canonical_id(keys[2])?.ok_or("missing")?;
    let history = log(12345, active.id, 15)?;
    dst.upsert_progress(&progress(12344, active.id)?)?;
    dst.insert_log(&history)?;
    assert!(dst
        .backup_restore(&backup, RestorePolicy::Merge, false)
        .is_err());
    dst.backup_restore(&backup, RestorePolicy::Merge, true)?;
    dst.import_builtin(&m, Timestamp(11))?;
    assert_eq!(
        dst.get_word_by_canonical_id(keys[0])?
            .ok_or("missing")?
            .chinese_meaning,
        "导出的释义"
    );
    assert!(dst.get_word_by_canonical_id(keys[1])?.is_none());
    assert_eq!(dst.recent_logs(active.id, 1)?, vec![history]);
    dst.backup_restore(&before, RestorePolicy::Merge, true)?;
    assert!(dst.get_word_by_canonical_id(keys[1])?.is_none());
    dst.backup_restore(&before, RestorePolicy::Overwrite, true)?;
    dst.import_builtin(&m, Timestamp(12))?;
    assert!(dst.get_word_by_canonical_id(keys[1])?.is_some());
    Ok(())
}

#[test]
fn upgrade_phase_seven_store_preserves_existing_records_and_repairs_unmarked_gaps() -> TestResult {
    use super::tests::{book, log, progress, word};
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("phase7.sqlite3");
    let manifest = Manifest::embedded()?;
    let mut connection = Connection::open(&path)?;
    migrations::apply_plan(&mut connection, &migrations::MIGRATIONS[..2])?;
    let legacy = Database { connection };
    let mut b = book()?;
    b.canonical_id = Some(Id::parse(&manifest.books[0].canonical_id)?);
    b.canonical_key = Some(manifest.books[0].canonical_key.clone());
    b.name = manifest.books[0].name.clone();
    b.is_built_in = true;
    legacy.upsert_book(&b)?;
    let mut w = word(2)?;
    w.canonical_id = Some(Id::parse(&manifest.entries[0].canonical_id)?);
    w.canonical_key = Some(manifest.entries[0].canonical_key.clone());
    w.chinese_meaning = "旧库的用户释义".into();
    legacy.upsert_word(&w)?;
    let p = progress(3, w.id)?;
    let l = log(4, w.id, 123)?;
    legacy.upsert_progress(&p)?;
    legacy.insert_log(&l)?;
    legacy.connection.execute(
        "INSERT INTO built_in_content VALUES (1,1,1,?1,?2,?3)",
        rusqlite::params![
            manifest.namespace_uuid,
            manifest.fingerprint()?,
            manifest.identity_fingerprint()?
        ],
    )?;
    drop(legacy);
    let mut current = Database::open(&path)?;
    let report = current.import_builtin(&manifest, Timestamp(999))?;
    assert_eq!(report.inserted_words, 10608);
    assert_eq!(current.fetch_word(w.id)?, Some(w.clone()));
    assert_eq!(current.fetch_progress(w.id)?, Some(p));
    assert_eq!(current.recent_logs(w.id, 1)?, vec![l]);
    current.connection.execute_batch("CREATE TRIGGER fail_word_delete BEFORE DELETE ON vocabulary_words BEGIN SELECT RAISE(ABORT,'injected'); END;")?;
    assert!(current.delete_word(w.id, true).is_err());
    assert!(current
        .backup_export(Timestamp(1000))?
        .deleted_builtin_ids
        .is_empty());
    assert_eq!(current.fetch_word(w.id)?, Some(w));
    Ok(())
}
