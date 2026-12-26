//! Only committed writes on the app connection affect scheduling. The TEMP triggers
//! are installed after initial dictionary seeding and roll back with each write.
use super::{Database, Result};
use rusqlite::params;

#[derive(Debug, Clone, Copy)]
pub(crate) struct Schedule {
    pub enabled: bool,
    pub revision: i64,
    pub first: Option<i64>,
    pub last: Option<i64>,
}

impl Schedule {
    pub fn due(self, now_ms: i64) -> bool {
        match (self.first, self.last) {
            (Some(first), Some(last)) if self.enabled => {
                now_ms < last
                    || now_ms
                        >= last
                            .saturating_add(30_000)
                            .min(first.saturating_add(120_000))
            }
            _ => false,
        }
    }
}

impl Database {
    pub(crate) fn track_backup_changes(&self) -> Result<()> {
        for table in [
            "word_books",
            "vocabulary_words",
            "learning_progress",
            "review_logs",
            "deleted_builtins",
        ] {
            for action in ["INSERT", "UPDATE", "DELETE"] {
                self.connection.execute_batch(&format!(
                    "CREATE TEMP TRIGGER IF NOT EXISTS backup_{table}_{action} AFTER {action} ON main.{table}
                     BEGIN
                       UPDATE automatic_backup SET revision=revision+1,
                         first_change=coalesce(first_change,CAST(unixepoch('subsec')*1000 AS INTEGER)),
                         last_change=CAST(unixepoch('subsec')*1000 AS INTEGER)
                       WHERE singleton=1;
                     END;"
                ))?;
            }
        }
        Ok(())
    }

    pub(crate) fn backup_schedule(&self) -> Result<Schedule> {
        Ok(self.connection.query_row(
            "SELECT enabled,revision,first_change,last_change FROM automatic_backup WHERE singleton=1",
            [], |row| Ok(Schedule{enabled:row.get(0)?,revision:row.get(1)?,first:row.get(2)?,last:row.get(3)?})
        )?)
    }

    pub(crate) fn set_automatic(&self, enabled: bool) -> Result<()> {
        self.connection.execute(
            "UPDATE automatic_backup SET enabled=?1 WHERE singleton=1",
            [enabled],
        )?;
        Ok(())
    }

    // Claim exactly the captured revision inside the short index publication transaction.
    pub(crate) fn finish_backup(&self, revision: i64, manual: bool) -> Result<bool> {
        Ok(self.connection.execute(
            "UPDATE automatic_backup SET first_change=NULL,last_change=NULL
             WHERE singleton=1 AND revision=?1 AND (?2 OR (enabled=1 AND first_change IS NOT NULL))",
            params![revision,manual])? == 1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::{migrations, models::Timestamp, tests::book, DatabaseError};
    type TestResult = std::result::Result<(), Box<dyn std::error::Error>>;

    #[test]
    fn quiet_period_continuous_writes_and_clock_change() {
        let mut state = Schedule {
            enabled: true,
            revision: 1,
            first: Some(1000),
            last: Some(1000),
        };
        assert!(!state.due(30999));
        assert!(state.due(31000));
        state.last = Some(110000);
        assert!(!state.due(120999));
        assert!(state.due(121000));
        assert!(state.due(109999));
        state.enabled = false;
        assert!(!state.due(200000));
    }

    #[test]
    fn sqlite_three_upgrade_preserves_data_and_marks_existing_profile() -> TestResult {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("kotoba.sqlite3");
        let mut conn = rusqlite::Connection::open(&path)?;
        migrations::apply_plan(&mut conn, &migrations::MIGRATIONS[..3])?;
        let old = Database { connection: conn };
        old.upsert_book(&book()?)?;
        let before = old.backup_export(Timestamp(100))?;
        drop(old);
        let db = Database::open(&path)?;
        assert_eq!(db.backup_export(Timestamp(100))?, before);
        assert!(db.backup_schedule()?.due(100000));
        Ok(())
    }

    #[test]
    fn rollback_does_not_schedule_and_disabled_changes_survive_reopen() -> TestResult {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("kotoba.sqlite3");
        let db = Database::open(&path)?;
        db.track_backup_changes()?;
        let b = book()?;
        assert!(db
            .product_transaction(|db| -> Result<()> {
                db.upsert_book(&b)?;
                Err(DatabaseError::InvalidData("rollback"))
            })
            .is_err());
        assert_eq!(db.backup_schedule()?.revision, 0);
        assert!(db.backup_schedule()?.first.is_none());
        db.set_automatic(false)?;
        db.upsert_book(&b)?;
        let state = db.backup_schedule()?;
        assert!(!state.due(i64::MAX));
        assert!(state.first.is_some());
        drop(db);
        let db = Database::open(&path)?;
        assert!(!db.backup_schedule()?.enabled);
        db.set_automatic(true)?;
        assert!(db.backup_schedule()?.due(i64::MAX));
        assert!(db.finish_backup(state.revision, false)?);
        assert!(!db.backup_schedule()?.due(i64::MAX));
        Ok(())
    }
}

#[cfg(test)]
#[test]
fn failed_schema_four_migration_leaves_version_three_intact(
) -> std::result::Result<(), Box<dyn std::error::Error>> {
    use crate::db::{migrations, tests::book};
    let mut c = rusqlite::Connection::open_in_memory()?;
    migrations::apply_plan(&mut c, &migrations::MIGRATIONS[..3])?;
    let mut db = Database { connection: c };
    let b = book()?;
    db.upsert_book(&b)?;
    db.connection.execute_batch("CREATE TABLE automatic_backup(existing TEXT); INSERT INTO automatic_backup VALUES('keep');")?;
    assert!(migrations::apply(&mut db.connection).is_err());
    assert_eq!(db.info()?.schema_version, 3);
    assert_eq!(db.fetch_book(b.id)?, Some(b));
    assert_eq!(
        db.connection
            .query_row("SELECT existing FROM automatic_backup", [], |r| r
                .get::<_, String>(0))?,
        "keep"
    );
    Ok(())
}
