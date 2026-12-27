//! Read-only practice snapshots. No study ticket, mutation or scheduler API.
use super::{
    models::{Id, Timestamp},
    Database,
};
use crate::{
    srs::calendar::CalendarContext,
    study::models::{Result, StudyError},
};
use rusqlite::params;
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) enum Period {
    Today,
    LastWeek,
}

#[derive(Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub(crate) enum Source {
    Book { book_id: Id, period: Period },
    Group { log_ids: Vec<Id> },
    Word { word_id: Id },
}

// Each bucket represents one exact combination of mistakes. Summing eligible
// buckets counts a log once even when two or three directions were wrong.
#[derive(Serialize)]
struct Evidence {
    meaning: bool,
    spelling: bool,
    reading: bool,
    count: u32,
    latest: Timestamp,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PracticeWord {
    id: Id,
    expression: String,
    reading: String,
    meaning_chinese: String,
    example_japanese: String,
    example_chinese: String,
    evidence: Vec<Evidence>,
}

impl Database {
    pub(crate) fn practice_history(
        &self,
        source: Source,
        now: Timestamp,
        calendar: &CalendarContext,
    ) -> Result<Vec<PracticeWord>> {
        // Choose a fixed predicate per source so the date, word and log indexes
        // remain usable. User-supplied values are always bound parameters.
        let (predicate, key, start) = match source {
            Source::Book { book_id, period } => {
                let today = calendar.day_start(now)?;
                let first = match period {
                    Period::Today => today,
                    Period::LastWeek => calendar.day_start(calendar.add_days(today, -6)?)?,
                };
                ("w.word_book_id = ?2", book_id.to_string(), first)
            }
            Source::Word { word_id } => {
                ("l.word_id = ?2", word_id.to_string(), Timestamp(i64::MIN))
            }
            Source::Group { log_ids } => {
                if log_ids.len() > 300 {
                    return Err(StudyError::invalid());
                }
                (
                    "l.id IN (SELECT value FROM json_each(?2))",
                    serde_json::to_string(&log_ids).map_err(|_| StudyError::invalid())?,
                    Timestamp(i64::MIN),
                )
            }
        };
        // Old typed answers and question direction metadata aren't evidence.
        // Test complete tokens in the semicolon-separated diagnostic column.
        let sql = format!(
            "
            WITH mistakes AS (
                SELECT l.word_id, l.reviewed_at,
                    l.rating='again' OR instr(';'||l.error_types||';',';meaning;')>0 AS meaning,
                    l.spelling_wrong_count>0 OR instr(';'||l.error_types||';',';spelling;')>0
                        OR instr(';'||l.error_types||';',';expressionDirection;')>0 AS spelling,
                    l.reading_wrong_count>0 OR instr(';'||l.error_types||';',';reading;')>0
                        OR instr(';'||l.error_types||';',';readingDirection;')>0 AS reading
                FROM review_logs l
                JOIN vocabulary_words w ON w.id=l.word_id
                JOIN word_books b ON b.id=w.word_book_id
                JOIN learning_progress p ON p.word_id=w.id
                WHERE {predicate} AND l.reviewed_at BETWEEN ?3 AND ?1
                    AND w.is_archived=0 AND p.state IN ('learning','relearning','review')
            ), counts AS (
                SELECT word_id,meaning,spelling,reading,count(*) AS n,max(reviewed_at) AS latest
                FROM mistakes WHERE meaning OR spelling OR reading
                GROUP BY word_id,meaning,spelling,reading
            )
            SELECT w.id,w.japanese,w.kana,w.chinese_meaning,w.example_japanese,w.example_chinese,
                   c.meaning,c.spelling,c.reading,c.n,c.latest
            FROM counts c JOIN vocabulary_words w ON w.id=c.word_id ORDER BY w.id"
        );
        let mut statement = self.connection.prepare_cached(&sql)?;
        let mut rows = statement.query(params![now, key, start])?;
        let mut words: Vec<PracticeWord> = Vec::new();
        while let Some(row) = rows.next()? {
            let id = row.get(0)?;
            let evidence = Evidence {
                meaning: row.get(6)?,
                spelling: row.get(7)?,
                reading: row.get(8)?,
                count: row.get(9)?,
                latest: row.get(10)?,
            };
            if let Some(word) = words.last_mut().filter(|word| word.id == id) {
                word.evidence.push(evidence);
            } else {
                words.push(PracticeWord {
                    id,
                    expression: row.get(1)?,
                    reading: row.get(2)?,
                    meaning_chinese: row.get(3)?,
                    example_japanese: row.get(4)?,
                    example_chinese: row.get(5)?,
                    evidence: vec![evidence],
                });
            }
        }
        Ok(words)
    }
}

#[cfg(test)]
mod tests;
