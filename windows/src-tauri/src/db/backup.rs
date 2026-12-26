//! Windows-local format, explicitly distinct from Mac Backup V3.
//! Canonical IDs map built-ins onto the destination's existing local UUIDs.
use super::{
    models::*,
    repository::{read_learning_progress, read_review_logs, read_vocabulary_words},
    Database, DatabaseError, Result,
};
use crate::vocabulary::Manifest;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Backup {
    pub format: String,
    pub format_version: u32,
    pub database_schema: u32,
    pub manifest_version: Option<u32>,
    pub exported_at: Timestamp,
    pub books: Vec<WordBook>,
    pub words: Vec<VocabularyWord>,
    pub progress: Vec<LearningProgress>,
    pub logs: Vec<ReviewLog>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub deleted_builtin_ids: Vec<Id>,
}
#[derive(Debug, PartialEq, Eq, Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RestorePolicy {
    Merge,
    SkipExisting,
    Overwrite,
}
#[derive(Debug, PartialEq, Eq, Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct RestoreSummary {
    pub inserted: u32,
    pub updated: u32,
    pub skipped: u32,
    /// Overlaps updated/skipped. Different content under one identity.
    pub conflicts: u32,
    pub removed_words: u32,
}
impl RestoreSummary {
    fn record<T: PartialEq>(
        &mut self,
        incoming: &T,
        existing: Option<&T>,
        update: impl FnOnce(&T) -> bool,
    ) -> bool {
        if let Some(old) = existing {
            if old != incoming {
                self.conflicts += 1;
            }
            if !update(old) {
                self.skipped += 1;
                return false;
            }
            self.updated += 1;
        } else {
            self.inserted += 1;
        }
        true
    }
}
fn invalid() -> DatabaseError {
    DatabaseError::InvalidData("invalid or incompatible Windows backup")
}
fn timestamp(t: Timestamp) -> bool {
    (-11_644_473_600_000_000..253_402_300_800_000_000).contains(&t.0)
}
impl Backup {
    pub fn parse(bytes: &[u8]) -> Result<Self> {
        let value: Self = serde_json::from_slice(bytes)?;
        value.validate()?;
        Ok(value)
    }
    pub fn validate(&self) -> Result<()> {
        self.validate_against(&Manifest::embedded()?)
    }

    fn validate_against(&self, manifest: &Manifest) -> Result<()> {
        if self.format != "kotoba-windows-local"
            || !matches!((self.format_version, self.database_schema), (1, 2) | (2, 3))
            || (self.format_version == 1 && !self.deleted_builtin_ids.is_empty())
            || !timestamp(self.exported_at)
            || self
                .manifest_version
                .is_some_and(|v| v == 0 || v > manifest.manifest_version)
        {
            return Err(invalid());
        }
        let mut ids = HashSet::new();
        for id in self
            .books
            .iter()
            .map(|b| b.id)
            .chain(self.words.iter().map(|w| w.id))
            .chain(self.progress.iter().map(|p| p.id))
            .chain(self.logs.iter().map(|l| l.id))
        {
            if !ids.insert(id) {
                return Err(invalid());
            }
        }
        let books: HashMap<_, _> = self.books.iter().map(|b| (b.id, b)).collect();
        let words: HashMap<_, _> = self.words.iter().map(|w| (w.id, w)).collect();
        let mut progress_words = HashSet::new();
        let mut canonical = HashSet::new();
        let reserved_books: HashMap<_, _> = manifest
            .books
            .iter()
            .map(|b| (b.canonical_id.as_str(), b.canonical_key.as_str()))
            .collect();
        let reserved_words: HashMap<_, _> = manifest
            .entries
            .iter()
            .map(|w| {
                (
                    w.canonical_id.as_str(),
                    (w.canonical_key.as_str(), w.book_key.as_str()),
                )
            })
            .collect();
        for b in &self.books {
            if b.name.trim().is_empty() || !timestamp(b.created_at) || !timestamp(b.updated_at) {
                return Err(invalid());
            }
            match (&b.canonical_id, &b.canonical_key) {
                (Some(id), Some(key)) if b.is_built_in => {
                    if reserved_books.get(id.to_string().as_str()) != Some(&key.as_str())
                        || !canonical.insert(*id)
                    {
                        return Err(invalid());
                    }
                }
                (None, None) if !b.is_built_in => {}
                _ => return Err(invalid()),
            }
        }
        for w in &self.words {
            if [
                w.japanese.as_str(),
                w.kana.as_str(),
                w.chinese_meaning.as_str(),
            ]
            .iter()
            .any(|s| s.trim().is_empty())
                || !timestamp(w.created_at)
                || !timestamp(w.updated_at)
            {
                return Err(invalid());
            }
            let book = w
                .word_book_id
                .map(|id| books.get(&id).copied().ok_or_else(invalid))
                .transpose()?;
            match (&w.canonical_id, &w.canonical_key) {
                (Some(id), Some(key)) => {
                    let Some((reserved, book_key)) =
                        reserved_words.get(id.to_string().as_str()).copied()
                    else {
                        return Err(invalid());
                    };
                    if reserved != key
                        || book.and_then(|b| b.canonical_key.as_deref()) != Some(book_key)
                        || !canonical.insert(*id)
                    {
                        return Err(invalid());
                    }
                }
                (None, None) => {}
                _ => return Err(invalid()),
            }
        }
        for id in &self.deleted_builtin_ids {
            if !reserved_words.contains_key(id.to_string().as_str()) || !canonical.insert(*id) {
                return Err(invalid());
            }
        }
        for p in &self.progress {
            if !words.contains_key(&p.word_id)
                || !progress_words.insert(p.word_id)
                || p.interval_days < 0
                || p.interval_days > 60
                || p.review_count < 0
                || p.lapse_count < 0
                || ![p.due_at, p.created_at, p.updated_at]
                    .into_iter()
                    .all(timestamp)
                || p.last_reviewed_at.is_some_and(|t| !timestamp(t))
            {
                return Err(invalid());
            }
        }
        for l in &self.logs {
            if !words.contains_key(&l.word_id)
                || ![l.reviewed_at, l.scheduled_due_at]
                    .into_iter()
                    .all(timestamp)
                || [l.previous_interval_days, l.next_interval_days]
                    .into_iter()
                    .any(|n| !(0..=60).contains(&n))
                || [
                    l.reading_wrong_count,
                    l.spelling_wrong_count,
                    l.repeated_wrong_count,
                ]
                .into_iter()
                .any(|n| n < 0)
                || l.question_direction_raw_value.as_deref().is_some_and(|s| {
                    !matches!(
                        s,
                        "" | "reading"
                            | "expression"
                            | "meaningToExpression"
                            | "expressionToReading"
                    )
                })
            {
                return Err(invalid());
            }
        }
        Ok(())
    }
}
fn should_update(policy: RestorePolicy, incoming: Timestamp, existing: Timestamp) -> bool {
    match policy {
        RestorePolicy::Overwrite => true,
        RestorePolicy::Merge => incoming.0 > existing.0,
        RestorePolicy::SkipExisting => false,
    }
}
impl Database {
    pub fn backup_export(&self, now: Timestamp) -> Result<Backup> {
        let backup = self.backup_snapshot(now)?;
        backup.validate()?;
        Ok(backup)
    }

    pub(crate) fn backup_snapshot(&self, now: Timestamp) -> Result<Backup> {
        // One SQLite snapshot across all tables, even if another app instance is open.
        self.product_transaction(|db| db.read_backup(now))
    }

    pub(crate) fn read_backup(&self, now: Timestamp) -> Result<Backup> {
        let mut stmt=self.connection.prepare("SELECT id,japanese,kana,chinese_meaning,part_of_speech,jlpt_level,example_japanese,example_chinese,tags,created_at,updated_at,is_archived,is_favorite,loanword_source_term,loanword_source_language_code,loanword_is_wasei,loanword_is_partial,word_book_id,canonical_id,canonical_key FROM vocabulary_words ORDER BY id")?;
        let words = stmt
            .query_map([], read_vocabulary_words)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut stmt=self.connection.prepare("SELECT id,word_id,state,due_at,interval_days,review_count,lapse_count,last_reviewed_at,created_at,updated_at FROM learning_progress ORDER BY id")?;
        let progress = stmt
            .query_map([], read_learning_progress)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let mut stmt=self.connection.prepare("SELECT id,word_id,reviewed_at,rating,previous_state,next_state,previous_interval_days,next_interval_days,scheduled_due_at,error_types,typed_answer,expected_answer,question_direction_raw_value,reading_wrong_count,spelling_wrong_count,repeated_wrong_count FROM review_logs ORDER BY id")?;
        let logs = stmt
            .query_map([], read_review_logs)?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let deleted_builtin_ids = self
            .connection
            .prepare("SELECT canonical_id FROM deleted_builtins ORDER BY canonical_id")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<Vec<Id>>>()?;
        Ok(Backup {
            format: "kotoba-windows-local".into(),
            format_version: 2,
            // Windows v2 contains the schema-3 entities only, never backup job state.
            database_schema: 3,
            manifest_version: self.manifest_version()?,
            exported_at: now,
            books: self.list_books()?,
            words,
            progress,
            logs,
            deleted_builtin_ids,
        })
    }
    pub fn backup_restore(
        &self,
        input: &Backup,
        policy: RestorePolicy,
        confirmed: bool,
    ) -> Result<RestoreSummary> {
        if !confirmed {
            return Err(DatabaseError::InvalidData("confirmation required"));
        }
        let manifest = Manifest::embedded()?;
        input.validate_against(&manifest)?;
        self.product_transaction(|db| db.restore_snapshot(input, policy, &manifest, true))
    }

    pub(crate) fn restore_preview(
        &self,
        input: &Backup,
        policy: RestorePolicy,
    ) -> Result<(i64, RestoreSummary)> {
        let manifest = Manifest::embedded()?;
        input.validate_against(&manifest)?;
        self.product_transaction(|db| {
            Ok((
                db.backup_schedule()?.revision,
                db.restore_snapshot(input, policy, &manifest, false)?,
            ))
        })
    }

    pub(crate) fn restore_reviewed(
        &self,
        input: &Backup,
        policy: RestorePolicy,
        revision: i64,
    ) -> Result<RestoreSummary> {
        self.product_transaction(|db| {
            if db.backup_schedule()?.revision != revision {
                return Err(DatabaseError::InvalidData("stale restore preview"));
            }
            db.backup_restore(input, policy, true)
        })
    }

    fn restore_snapshot(
        &self,
        input: &Backup,
        policy: RestorePolicy,
        manifest: &Manifest,
        apply: bool,
    ) -> Result<RestoreSummary> {
        // Remap in memory and validate all conflicts before the first database write.
        let local = self.read_backup(input.exported_at)?;
        local.validate_against(manifest)?;
        let book_canonical: HashMap<_, _> = local
            .books
            .iter()
            .filter_map(|b| b.canonical_id.map(|id| (id, b.id)))
            .collect();
        let word_canonical: HashMap<_, _> = local
            .words
            .iter()
            .filter_map(|w| w.canonical_id.map(|id| (id, w.id)))
            .collect();
        let book_map: HashMap<_, _> = input
            .books
            .iter()
            .map(|b| {
                (
                    b.id,
                    b.canonical_id
                        .and_then(|c| book_canonical.get(&c).copied())
                        .unwrap_or(b.id),
                )
            })
            .collect();
        let word_map: HashMap<_, _> = input
            .words
            .iter()
            .map(|w| {
                (
                    w.id,
                    w.canonical_id
                        .and_then(|c| word_canonical.get(&c).copied())
                        .unwrap_or(w.id),
                )
            })
            .collect();
        let progress_by_word: HashMap<_, _> =
            local.progress.iter().map(|p| (p.word_id, p.id)).collect();
        let mut staged = input.clone();
        // A merge must not resurrect a locally deleted word via its progress/log rows.
        let mut skipped = 0;
        let deleted: HashSet<_> = local.deleted_builtin_ids.iter().copied().collect();
        let deleted_conflicts = input
            .words
            .iter()
            .filter(|w| w.canonical_id.is_some_and(|c| deleted.contains(&c)))
            .count() as u32;
        if !matches!(policy, RestorePolicy::Overwrite) && !local.deleted_builtin_ids.is_empty() {
            let omit: HashSet<_> = input
                .words
                .iter()
                .filter(|w| w.canonical_id.is_some_and(|c| deleted.contains(&c)))
                .map(|w| w.id)
                .collect();
            staged.words.retain(|w| !omit.contains(&w.id));
            staged.progress.retain(|p| !omit.contains(&p.word_id));
            staged.logs.retain(|l| !omit.contains(&l.word_id));
            skipped = (input.words.len() - staged.words.len() + input.progress.len()
                - staged.progress.len()
                + input.logs.len()
                - staged.logs.len()) as u32;
        }
        for b in &mut staged.books {
            b.id = book_map[&b.id];
        }
        for w in &mut staged.words {
            w.id = word_map[&w.id];
            w.word_book_id = w.word_book_id.map(|id| book_map[&id]);
        }
        for p in &mut staged.progress {
            p.word_id = word_map[&p.word_id];
            if let Some(current) = progress_by_word.get(&p.word_id) {
                p.id = *current;
            }
        }
        for l in &mut staged.logs {
            l.word_id = word_map[&l.word_id];
        }
        staged.validate_against(manifest)?;
        let local_books: HashMap<_, _> = local.books.iter().map(|b| (b.id, b)).collect();
        let local_words: HashMap<_, _> = local.words.iter().map(|w| (w.id, w)).collect();
        let local_progress: HashMap<_, _> = local.progress.iter().map(|p| (p.id, p)).collect();
        let local_logs: HashMap<_, _> = local.logs.iter().map(|l| (l.id, l)).collect();
        let mut owners = HashMap::new();
        for id in local_books.keys() {
            owners.insert(*id, 0);
        }
        for id in local_words.keys() {
            owners.insert(*id, 1);
        }
        for id in local_progress.keys() {
            owners.insert(*id, 2);
        }
        for id in local_logs.keys() {
            owners.insert(*id, 3);
        }
        for (id, kind) in staged
            .books
            .iter()
            .map(|b| (b.id, 0))
            .chain(staged.words.iter().map(|w| (w.id, 1)))
            .chain(staged.progress.iter().map(|p| (p.id, 2)))
            .chain(staged.logs.iter().map(|l| (l.id, 3)))
        {
            if owners.get(&id).is_some_and(|owner| *owner != kind) {
                return Err(invalid());
            }
        }
        for b in &staged.books {
            if local_books.get(&b.id).is_some_and(|old| {
                old.canonical_id != b.canonical_id
                    || old.canonical_key != b.canonical_key
                    || old.is_built_in != b.is_built_in
            }) {
                return Err(invalid());
            }
        }
        for w in &staged.words {
            if local_words.get(&w.id).is_some_and(|old| {
                old.canonical_id != w.canonical_id
                    || old.canonical_key != w.canonical_key
                    || old.word_book_id != w.word_book_id
            }) {
                return Err(invalid());
            }
        }
        for p in &staged.progress {
            if local_progress
                .get(&p.id)
                .is_some_and(|old| old.word_id != p.word_id)
            {
                return Err(invalid());
            }
        }
        for l in &staged.logs {
            if local_logs
                .get(&l.id)
                .is_some_and(|old| old.word_id != l.word_id)
            {
                return Err(invalid());
            }
        }
        let mut summary = RestoreSummary {
            skipped,
            conflicts: deleted_conflicts,
            ..Default::default()
        };
        let pristine = pristine_words(&local, manifest);
        for canonical in &staged.deleted_builtin_ids {
            if deleted.contains(canonical) {
                summary.skipped += 1;
                continue;
            }
            if let Some(id) = word_canonical.get(canonical) {
                summary.conflicts += 1;
                if matches!(policy, RestorePolicy::SkipExisting) || !pristine.contains(id) {
                    summary.skipped += 1;
                    continue;
                }
                summary.removed_words += 1;
                if apply {
                    self.connection
                        .execute("DELETE FROM vocabulary_words WHERE id=?1", [id])?;
                }
            }
            if apply {
                self.connection.execute(
                    "INSERT INTO deleted_builtins(canonical_id) VALUES (?1)",
                    [canonical],
                )?;
            }
            summary.updated += 1;
        }
        // Count using the exact predicates used to commit, without speculative SQL writes.
        for b in &staged.books {
            if summary.record(b, local_books.get(&b.id).copied(), |old| {
                should_update(policy, b.updated_at, old.updated_at)
            }) && apply
            {
                self.upsert_book(b)?;
            }
        }
        for w in &staged.words {
            let old = local_words.get(&w.id).copied();
            if summary.record(w, old, |old| {
                should_update(policy, w.updated_at, old.updated_at)
                    || (matches!(policy, RestorePolicy::Merge)
                        && pristine.contains(&w.id)
                        && (w.updated_at != w.created_at || w.is_favorite || w.is_archived))
            }) && apply
            {
                if let Some(canonical) = w.canonical_id.filter(|id| deleted.contains(id)) {
                    self.connection.execute(
                        "DELETE FROM deleted_builtins WHERE canonical_id=?1",
                        [canonical],
                    )?;
                }
                self.upsert_word(w)?;
            }
        }
        for p in &staged.progress {
            if summary.record(p, local_progress.get(&p.id).copied(), |old| {
                should_update(policy, p.updated_at, old.updated_at)
            }) && apply
            {
                self.upsert_progress(p)?;
            }
        }
        for l in &staged.logs {
            let old = local_logs.get(&l.id).copied();
            if summary.record(l, old, |_| matches!(policy, RestorePolicy::Overwrite)) && apply {
                if old.is_some() {
                    self.connection
                        .execute("DELETE FROM review_logs WHERE id=?1", [l.id])?;
                }
                self.insert_log(l)?;
            }
        }
        Ok(summary)
    }
}

// A newly seeded destination can have newer timestamps than a user's backup.
// Compare the actual defaults, never just timestamps, before treating it as empty.
fn pristine_words(local: &Backup, manifest: &Manifest) -> HashSet<Id> {
    let mut pristine = HashSet::new();
    if !local.words.iter().any(|w| w.canonical_id.is_some()) {
        return pristine;
    }
    let defaults: HashMap<_, _> = manifest
        .entries
        .iter()
        .map(|e| (e.canonical_id.as_str(), e))
        .collect();
    for w in &local.words {
        let Some(id) = w.canonical_id else { continue };
        if w.updated_at == w.created_at
            && !w.is_archived
            && !w.is_favorite
            && defaults.get(id.to_string().as_str()).is_some_and(|e| {
                w.japanese == e.expression
                    && w.kana == e.reading
                    && w.chinese_meaning == e.meaning_chinese
                    && w.part_of_speech == e.part_of_speech
                    && w.jlpt_level == e.jlpt_level
                    && w.example_japanese == e.example_japanese
                    && w.example_chinese == e.example_chinese
                    && w.tags == e.tags
                    && w.loanword_source_term == e.loanword_source_term
                    && w.loanword_source_language_code == e.loanword_source_language_code
                    && w.loanword_is_wasei == e.loanword_is_wasei
                    && w.loanword_is_partial == e.loanword_is_partial
            })
        {
            pristine.insert(w.id);
        }
    }
    for p in &local.progress {
        pristine.remove(&p.word_id);
    }
    for l in &local.logs {
        pristine.remove(&l.word_id);
    }
    pristine
}
