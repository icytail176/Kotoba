use super::{models::*, Database, DatabaseError, Result};
use super::{reads::WORD_COLUMNS, repository::read_vocabulary_words};
use crate::vocabulary::{Entry, Manifest};
use rusqlite::{params, OptionalExtension, TransactionBehavior};
use std::collections::{HashMap, HashSet};

#[derive(Debug, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportResult {
    pub manifest_version: u32,
    pub words: usize,
    pub books: usize,
    pub inserted_words: usize,
    pub inserted_books: usize,
}
// Three-way merge: update each unmodified field from the new dictionary.
// A locally changed spelling also owns its reading and etymology as one unit.
fn merge_fields(mut next: Entry, old: &Entry, local: VocabularyWord) -> Entry {
    if local.japanese != old.expression || local.kana != old.reading {
        next.expression = local.japanese;
        next.reading = local.kana;
        next.loanword_source_term = local.loanword_source_term;
        next.loanword_source_language_code = local.loanword_source_language_code;
        next.loanword_is_wasei = local.loanword_is_wasei;
        next.loanword_is_partial = local.loanword_is_partial;
    }
    if local.chinese_meaning != old.meaning_chinese {
        next.meaning_chinese = local.chinese_meaning;
    }
    if local.part_of_speech != old.part_of_speech {
        next.part_of_speech = local.part_of_speech;
    }
    if local.jlpt_level != old.jlpt_level {
        next.jlpt_level = local.jlpt_level;
    }
    if local.example_japanese != old.example_japanese {
        next.example_japanese = local.example_japanese;
    }
    if local.example_chinese != old.example_chinese {
        next.example_chinese = local.example_chinese;
    }
    if local.tags != old.tags {
        next.tags = local.tags;
    }
    next
}

impl Database {
    /// Explicit lexical ownership only: never writes user flags, progress or logs.
    pub fn import_builtin(&mut self, manifest: &Manifest, now: Timestamp) -> Result<ImportResult> {
        manifest.validate()?; // All rows validated before acquiring a write transaction.
        let fingerprint = manifest.fingerprint()?;
        let transaction = self
            .connection
            .transaction_with_behavior(TransactionBehavior::Immediate)?;
        let installed:Option<(u32,String,String)>=transaction.query_row("SELECT manifest_version,namespace_uuid,manifest_fingerprint FROM built_in_content WHERE singleton=1",[],|r| Ok((r.get(0)?,r.get(1)?,r.get(2)?))).optional()?;
        if let Some((version, namespace, hash)) = &installed {
            if namespace != &manifest.namespace_uuid
                || *version > manifest.manifest_version
                || (*version == manifest.manifest_version && hash != &fingerprint)
            {
                return Err(DatabaseError::InvalidData(
                    "content downgrade, namespace change or unversioned manifest drift",
                ));
            }
        }
        let mut result = ImportResult {
            manifest_version: manifest.manifest_version,
            words: manifest.entries.len(),
            books: manifest.books.len(),
            inserted_words: 0,
            inserted_books: 0,
        };
        let same_version = installed
            .as_ref()
            .is_some_and(|(v, _, _)| *v == manifest.manifest_version);
        let has_baseline: bool = transaction.query_row(
            "SELECT EXISTS(SELECT 1 FROM builtin_baseline WHERE singleton=1)",
            [],
            |r| r.get(0),
        )?;
        let mut previous = HashMap::new();
        if !same_version && has_baseline {
            let bytes: Vec<u8> = transaction.query_row(
                "SELECT manifest FROM builtin_baseline WHERE singleton=1",
                [],
                |r| r.get(0),
            )?;
            let old: Manifest = serde_json::from_slice(&bytes)?;
            let old_hash = old.fingerprint()?;
            if installed.as_ref().map(|(_, _, hash)| hash) != Some(&old_hash) {
                return Err(DatabaseError::InvalidData(
                    "invalid prior dictionary baseline",
                ));
            }
            previous = old
                .entries
                .into_iter()
                .map(|e| (e.canonical_id.clone(), e))
                .collect();
        }
        let deleted: HashSet<String> = transaction
            .prepare("SELECT canonical_id FROM deleted_builtins")?
            .query_map([], |row| row.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        let mut book_ids = HashMap::new();
        {
            let mut insert=transaction.prepare("INSERT INTO word_books(id,name,book_description,created_at,updated_at,is_built_in,canonical_id,canonical_key) VALUES (?1,?2,?3,?4,?4,1,?5,?6) ON CONFLICT(canonical_id) WHERE canonical_id IS NOT NULL DO UPDATE SET name=excluded.name,book_description=excluded.book_description,updated_at=excluded.updated_at WHERE word_books.name IS NOT excluded.name OR word_books.book_description IS NOT excluded.book_description")?;
            let mut existing = transaction
                .prepare("SELECT id,canonical_key FROM word_books WHERE canonical_id=?1")?;
            for book in &manifest.books {
                let canonical = Id::parse(&book.canonical_id)
                    .map_err(|_| DatabaseError::InvalidData("invalid canonical book UUID"))?;
                let old: Option<(Id, String)> = existing
                    .query_row([canonical], |r| Ok((r.get(0)?, r.get(1)?)))
                    .optional()?;
                if let Some((id, key)) = &old {
                    if key != &book.canonical_key {
                        return Err(DatabaseError::InvalidData(
                            "book canonical key reassignment",
                        ));
                    }
                    if same_version {
                        book_ids.insert(book.canonical_key.as_str(), *id);
                        continue;
                    }
                }
                insert.execute(params![
                    Id::new_local(),
                    book.name,
                    book.description,
                    now,
                    canonical,
                    book.canonical_key
                ])?;
                let (id, _): (Id, String) =
                    existing.query_row([canonical], |r| Ok((r.get(0)?, r.get(1)?)))?;
                if old.is_none() {
                    result.inserted_books += 1;
                }
                book_ids.insert(book.canonical_key.as_str(), id);
            }
        }
        {
            let mut identities_query=transaction.prepare(
                "SELECT canonical_id,canonical_key,word_book_id FROM vocabulary_words WHERE canonical_id IS NOT NULL")?;
            let existing = identities_query
                .query_map([], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        (r.get::<_, String>(1)?, r.get::<_, Id>(2)?),
                    ))
                })?
                .collect::<rusqlite::Result<HashMap<_, _>>>()?;
            let mut current = transaction.prepare(&format!(
                "SELECT {WORD_COLUMNS} FROM vocabulary_words WHERE canonical_id=?1"
            ))?;
            let mut insert=transaction.prepare("INSERT INTO vocabulary_words(id,japanese,kana,chinese_meaning,part_of_speech,jlpt_level,example_japanese,example_chinese,tags,created_at,updated_at,is_archived,is_favorite,loanword_source_term,loanword_source_language_code,loanword_is_wasei,loanword_is_partial,word_book_id,canonical_id,canonical_key) VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?10,0,0,?11,?12,?13,?14,?15,?16,?17) ON CONFLICT(canonical_id) WHERE canonical_id IS NOT NULL DO UPDATE SET japanese=excluded.japanese,kana=excluded.kana,chinese_meaning=excluded.chinese_meaning,part_of_speech=excluded.part_of_speech,jlpt_level=excluded.jlpt_level,example_japanese=excluded.example_japanese,example_chinese=excluded.example_chinese,tags=excluded.tags,loanword_source_term=excluded.loanword_source_term,loanword_source_language_code=excluded.loanword_source_language_code,loanword_is_wasei=excluded.loanword_is_wasei,loanword_is_partial=excluded.loanword_is_partial,word_book_id=excluded.word_book_id,updated_at=excluded.updated_at WHERE vocabulary_words.japanese IS NOT excluded.japanese OR vocabulary_words.kana IS NOT excluded.kana OR vocabulary_words.chinese_meaning IS NOT excluded.chinese_meaning OR vocabulary_words.part_of_speech IS NOT excluded.part_of_speech OR vocabulary_words.jlpt_level IS NOT excluded.jlpt_level OR vocabulary_words.example_japanese IS NOT excluded.example_japanese OR vocabulary_words.example_chinese IS NOT excluded.example_chinese OR vocabulary_words.tags IS NOT excluded.tags OR vocabulary_words.loanword_source_term IS NOT excluded.loanword_source_term OR vocabulary_words.loanword_source_language_code IS NOT excluded.loanword_source_language_code OR vocabulary_words.loanword_is_wasei IS NOT excluded.loanword_is_wasei OR vocabulary_words.loanword_is_partial IS NOT excluded.loanword_is_partial OR vocabulary_words.word_book_id IS NOT excluded.word_book_id")?;
            for entry in &manifest.entries {
                let book = book_ids
                    .get(entry.book_key.as_str())
                    .ok_or(DatabaseError::InvalidData("missing import book"))?;
                let merged;
                let entry = if let Some((key, owner)) = existing.get(&entry.canonical_id) {
                    if key != &entry.canonical_key
                        || owner != book
                        || deleted.contains(&entry.canonical_id)
                    {
                        return Err(DatabaseError::InvalidData("conflicting built-in identity"));
                    }
                    // Same version, restored records and pre-v3 rows without a known
                    // baseline are never overwritten. Still check every ID and owner.
                    let Some(old) = previous.get(&entry.canonical_id) else {
                        continue;
                    };
                    let local = current.query_row([&entry.canonical_id], read_vocabulary_words)?;
                    merged = merge_fields(entry.clone(), old, local);
                    &merged
                } else {
                    if deleted.contains(&entry.canonical_id) {
                        continue;
                    }
                    result.inserted_words += 1;
                    entry
                };
                let canonical = Id::parse(&entry.canonical_id)
                    .map_err(|_| DatabaseError::InvalidData("invalid canonical word UUID"))?;
                insert.execute(params![
                    Id::new_local(),
                    entry.expression,
                    entry.reading,
                    entry.meaning_chinese,
                    entry.part_of_speech,
                    entry.jlpt_level,
                    entry.example_japanese,
                    entry.example_chinese,
                    serde_json::to_string(&entry.tags)?,
                    now,
                    entry.loanword_source_term,
                    entry.loanword_source_language_code,
                    entry.loanword_is_wasei,
                    entry.loanword_is_partial,
                    book,
                    canonical,
                    entry.canonical_key
                ])?;
            }
        }
        if !same_version || !has_baseline {
            let identity_fingerprint = manifest.identity_fingerprint()?;
            transaction.execute(
                "INSERT INTO builtin_baseline(singleton,manifest) VALUES(1,?1)
                ON CONFLICT(singleton) DO UPDATE SET manifest=excluded.manifest",
                [serde_json::to_vec(manifest)?],
            )?;
            transaction.execute("INSERT INTO built_in_content(singleton,manifest_version,format_version,namespace_uuid,manifest_fingerprint,identity_fingerprint) VALUES (1,?1,?2,?3,?4,?5) ON CONFLICT(singleton) DO UPDATE SET manifest_version=excluded.manifest_version,format_version=excluded.format_version,manifest_fingerprint=excluded.manifest_fingerprint,identity_fingerprint=excluded.identity_fingerprint",params![manifest.manifest_version,manifest.format_version,manifest.namespace_uuid,fingerprint,identity_fingerprint])?;
        }
        if manifest.manifest_version == 1 {
            let count: i64 = transaction.query_row(
                "SELECT count(*) FROM vocabulary_words WHERE canonical_id IS NOT NULL",
                [],
                |r| r.get(0),
            )?;
            if count as usize + deleted.len() != manifest.entry_count {
                return Err(DatabaseError::InvalidData("imported book count mismatch"));
            }
        }
        transaction.commit()?;
        Ok(result)
    }
    pub fn manifest_version(&self) -> Result<Option<u32>> {
        Ok(self
            .connection
            .query_row(
                "SELECT manifest_version FROM built_in_content WHERE singleton=1",
                [],
                |r| r.get(0),
            )
            .optional()?)
    }
}
