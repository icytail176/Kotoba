//! One local study group. A ticket is spent on every successful command,
//! including resume, so an old window cannot drive a newer cursor.
use super::{
    models::*,
    queue::{self, QueuePolicy},
    service,
};
use crate::{
    db::{models::*, Database},
    srs::calendar::CalendarContext,
};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

fn stale() -> StudyError {
    StudyError {
        code: "stale",
        message: "学习进度已变化，请返回首页继续。",
    }
}
fn invalid() -> StudyError {
    StudyError {
        code: "conflict",
        message: "词书、单词或学习记录已变化，无法继续本组。",
    }
}

#[derive(Debug, Copy, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Ticket {
    pub id: Id,
    pub sequence: i64,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Item {
    id: Id,
    kind: CardKind,
    stamp: uuid::Uuid,
    progress: Option<LearningProgress>,
    log: Option<ReviewLog>,
    did_lapse: bool,
    retry_count: u32,
}

// This allowlist includes only submitted spelling results. Never accept a
// serialized view model (it can contain drafts or IME candidate text).
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Round {
    requires_spelling: bool,
    wrong_count: u32,
    used_hint: bool,
    requeue_count: u32,
    passed_first_try: bool,
    passed_retry: bool,
}
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct WordResult {
    expression: Round,
    reading: Round,
    last_typed_answer: Option<String>,
    last_expected_answer: Option<String>,
    last_question_direction_raw_value: Option<String>,
}
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(crate) struct Spelling {
    reading: bool,
    queue: Vec<Id>,
    locked: bool,
    hint: bool,
    had_wrong: bool,
    results: Vec<(Id, WordResult)>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Group {
    version: u8,
    book_id: Id,
    book_name: String,
    timezone: String,
    items: Vec<Item>,
    // Each card occurs once in items. Retry positions point back to it.
    queue: Vec<usize>,
    index: usize,
    revealed: bool,
    card_page: u8,
    expression_order: Vec<Id>,
    reading_order: Vec<Id>,
    spelling: Option<Spelling>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Opened {
    pub ticket: Option<Ticket>,
    pub cards: Vec<StudyCard>,
    group: Option<Group>,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Notice {
    pub ticket: Ticket,
    book_name: String,
    phase: &'static str,
    remaining: usize,
    pub valid: bool,
}
#[derive(Deserialize)]
#[serde(
    tag = "kind",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub(crate) enum Action {
    Reveal {
        word_id: Id,
    },
    Page {
        word_id: Id,
        page: u8,
    },
    Rate {
        word_id: Id,
        rating: ReviewRating,
        now: Timestamp,
        retry: bool,
    },
    Favorite {
        word_id: Id,
        expected: bool,
    },
    Spell {
        state: Spelling,
    },
    Complete {
        entries: Vec<Enrichment>,
    },
}
#[derive(Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Change {
    pub ticket: Option<Ticket>,
    pub formal: Option<FormalCommit>,
    pub mastery: Option<LearningProgress>,
    pub favorite: Option<bool>,
}

// A favorite toggle and a rating touch updated_at without changing the prompt.
fn stamp(mut word: VocabularyWord) -> Result<uuid::Uuid> {
    word.is_favorite = false;
    word.updated_at = Timestamp(0);
    let bytes = serde_json::to_vec(&word).map_err(|_| invalid())?;
    Ok(uuid::Uuid::new_v5(&uuid::Uuid::NAMESPACE_OID, &bytes))
}
impl Item {
    fn mastered(&self) -> bool {
        self.progress
            .as_ref()
            .is_some_and(|p| p.state == LearningState::Suspended)
    }
    fn check(&self, db: &Database) -> Result<VocabularyWord> {
        let word = db.fetch_word(self.id)?.ok_or_else(invalid)?;
        if word.is_archived
            || stamp(word.clone())? != self.stamp
            || db.fetch_progress(self.id)? != self.progress
        {
            return Err(invalid());
        }
        if let Some(log) = &self.log {
            if log.word_id != self.id || db.study_log(log.id)?.as_ref() != Some(log) {
                return Err(invalid());
            }
        }
        Ok(word)
    }
}
impl Group {
    fn from_queue(
        db: &Database,
        book_id: Id,
        start: &SessionStart,
        randomizes: bool,
    ) -> Result<Self> {
        let mut items = vec![];
        for card in &start.cards {
            let id = card.word.word.id;
            items.push(Item {
                id,
                kind: card.kind,
                stamp: stamp(db.fetch_word(id)?.ok_or_else(invalid)?)?,
                progress: card.expected_progress.clone(),
                log: None,
                did_lapse: false,
                retry_count: 0,
            });
        }
        let order = || {
            let mut ids: Vec<_> = items.iter().map(|i| i.id).collect();
            if randomizes {
                ids.sort_by_cached_key(|_| uuid::Uuid::new_v4());
            }
            ids
        };
        Ok(Self {
            version: 1,
            book_id,
            book_name: db.fetch_book(book_id)?.ok_or_else(invalid)?.name,
            timezone: start.timezone.clone(),
            queue: (0..items.len()).collect(),
            index: 0,
            revealed: false,
            card_page: 0,
            expression_order: order(),
            reading_order: order(),
            spelling: None,
            items,
        })
    }
    fn check_spelling(&self, s: &Spelling) -> Result<()> {
        let candidates: HashSet<_> = self
            .items
            .iter()
            .filter(|i| !i.mastered())
            .map(|i| i.id)
            .collect();
        let ids: HashSet<_> = s.results.iter().map(|(id, _)| *id).collect();
        if s.queue.is_empty()
            || s.queue.len() > candidates.len() + 1
            || s.results.len() != ids.len()
            || !ids.is_subset(&candidates)
            || s.queue.iter().any(|id| !ids.contains(id))
            || (s.reading && s.hint)
        {
            return Err(invalid());
        }
        let remaining = s.queue.iter().copied().collect::<HashSet<_>>();
        let requeued = s.locked && (s.had_wrong || s.hint);
        if remaining.len() + usize::from(requeued) != s.queue.len()
            || (requeued && s.queue.first() != s.queue.last())
        {
            return Err(invalid());
        }
        for (id, r) in &s.results {
            if remaining.contains(id)
                && !(if s.reading {
                    r.reading.requires_spelling
                } else {
                    r.expression.requires_spelling
                })
            {
                return Err(invalid());
            }
            if r.last_typed_answer
                .as_ref()
                .is_some_and(|v| v.len() > 65536)
                || r.last_expected_answer
                    .as_ref()
                    .is_some_and(|v| v.len() > 65536)
                || r.expression.wrong_count > 1_000_000
                || r.reading.wrong_count > 1_000_000
            {
                return Err(invalid());
            }
        }
        Ok(())
    }
    fn check(&self, db: &Database) -> Result<()> {
        let n = self.items.len();
        let ids: HashSet<_> = self.items.iter().map(|i| i.id).collect();
        if self.version != 1
            || n == 0
            || n > 300
            || ids.len() != n
            || self.index > self.queue.len()
            || !self.queue.starts_with(&(0..n).collect::<Vec<_>>())
            || self.queue.iter().any(|&i| i >= n)
            || self.card_page > 1
            || (!self.revealed && self.card_page != 0)
            || (self.index == self.queue.len() && self.revealed)
            || self
                .items
                .iter()
                .enumerate()
                .any(|(i, item)| item.log.is_some() != (i < self.index))
            || [&self.expression_order, &self.reading_order]
                .iter()
                .any(|order| {
                    order.len() != n || order.iter().copied().collect::<HashSet<_>>() != ids
                })
            || db.fetch_book(self.book_id)?.is_none()
        {
            return Err(invalid());
        }
        if let Some(spelling) = &self.spelling {
            if self.index != self.queue.len() {
                return Err(invalid());
            }
            self.check_spelling(spelling)?;
        }
        for item in &self.items {
            if item.check(db)?.word_book_id != Some(self.book_id) {
                return Err(invalid());
            }
        }
        Ok(())
    }
    fn position(&self) -> (&'static str, usize) {
        if let Some(s) = &self.spelling {
            return (
                if s.reading {
                    "假名拼写"
                } else {
                    "单词拼写"
                },
                s.queue.len() - usize::from(s.locked),
            );
        }
        if self.index == self.queue.len() {
            return (
                "拼写练习",
                self.items.iter().filter(|i| !i.mastered()).count(),
            );
        }
        (
            if self.index >= self.items.len() {
                "卡片重试"
            } else {
                "学习卡片"
            },
            self.queue.len() - self.index,
        )
    }
    fn active(&mut self, id: Id) -> Result<&mut Item> {
        let i = *self.queue.get(self.index).ok_or_else(invalid)?;
        self.items
            .get_mut(i)
            .filter(|item| item.id == id)
            .ok_or_else(invalid)
    }
    fn rate(
        &mut self,
        db: &mut Database,
        request: FormalRequest,
        retry: bool,
        calendar: &CalendarContext,
    ) -> Result<Change> {
        if !self.revealed {
            return Err(invalid());
        }
        let mut change = Change::default();
        let id = request.word_id;
        let rating = request.rating;
        let index = self.index;
        let item = self.active(id)?;
        if item.log.is_some() != retry || item.mastered() {
            return Err(invalid());
        }
        if retry {
            item.retry_count = item.retry_count.checked_add(1).ok_or_else(invalid)?;
            if rating == ReviewRating::Easy {
                let p = service::reinforcement_mastered(
                    db,
                    id,
                    item.progress.clone().ok_or_else(invalid)?,
                    request.now,
                )?;
                item.progress = Some(p.clone());
                change.mastery = Some(p);
            }
        } else {
            let committed = service::formal(db, request, calendar)?;
            item.log = Some(db.study_log(committed.log_id)?.ok_or_else(invalid)?);
            item.progress = Some(committed.progress.clone());
            item.did_lapse = committed.did_lapse;
            change.formal = Some(committed);
        }
        if rating == ReviewRating::Again && !item.mastered() {
            self.queue.push(self.queue[index]);
        }
        self.index += 1;
        self.revealed = false;
        self.card_page = 0;
        Ok(change)
    }
}

// The write lock is acquired before reading the ticket. Nested SRS operations
// participate in this transaction rather than committing a rating separately.
fn write<T>(db: &mut Database, op: impl FnOnce(&mut Database) -> Result<T>) -> Result<T> {
    db.connection.execute_batch("BEGIN IMMEDIATE")?;
    let result = op(db).and_then(|value| {
        db.connection.execute_batch("COMMIT")?;
        Ok(value)
    });
    if result.is_err() && !db.connection.is_autocommit() {
        db.connection.execute_batch("ROLLBACK")?;
    }
    result
}

fn current(db: &Database) -> Result<Option<Ticket>> {
    Ok(db
        .connection
        .query_row(
            "SELECT session_id,sequence FROM study_checkpoint WHERE singleton=1",
            [],
            |r| {
                Ok(Ticket {
                    id: r.get(0)?,
                    sequence: r.get(1)?,
                })
            },
        )
        .optional()?)
}
fn load(db: &Database, expected: Ticket) -> Result<Group> {
    let bytes: Vec<u8> = db
        .connection
        .query_row(
            "SELECT payload FROM study_checkpoint WHERE session_id=?1 AND sequence=?2",
            params![expected.id, expected.sequence],
            |r| r.get(0),
        )
        .optional()?
        .ok_or_else(stale)?;
    let group: Group = serde_json::from_slice(&bytes).map_err(|_| invalid())?;
    group.check(db)?;
    Ok(group)
}
fn store(db: &Database, ticket: Ticket, group: &Group) -> Result<Ticket> {
    let bytes = serde_json::to_vec(group).map_err(|_| invalid())?;
    let sequence = ticket.sequence.checked_add(1).ok_or_else(invalid)?;
    if db.connection.execute(
        "UPDATE study_checkpoint SET sequence=?1,payload=?2 WHERE session_id=?3 AND sequence=?4",
        params![sequence, bytes, ticket.id, ticket.sequence],
    )? != 1
    {
        return Err(stale());
    }
    Ok(Ticket {
        id: ticket.id,
        sequence,
    })
}
fn remove(db: &Database, ticket: Ticket) -> Result<()> {
    if db.connection.execute(
        "DELETE FROM study_checkpoint WHERE session_id=?1 AND sequence=?2",
        params![ticket.id, ticket.sequence],
    )? != 1
    {
        return Err(stale());
    }
    Ok(())
}

pub(crate) fn notice(db: &Database) -> Result<Option<Notice>> {
    // Keep the ticket and all associated rows on one consistent read snapshot.
    let _snapshot = db.connection.unchecked_transaction()?;
    let Some(ticket) = current(db)? else {
        return Ok(None);
    };
    match load(db, ticket) {
        Ok(group) => {
            let (phase, remaining) = group.position();
            Ok(Some(Notice {
                ticket,
                book_name: group.book_name,
                phase,
                remaining,
                valid: true,
            }))
        }
        Err(e) if e.code == "conflict" => Ok(Some(Notice {
            ticket,
            book_name: String::new(),
            phase: "暂停记录已失效",
            remaining: 0,
            valid: false,
        })),
        Err(e) => Err(e),
    }
}
pub(crate) fn discard(db: &Database, ticket: Ticket, confirmed: bool) -> Result<()> {
    if !confirmed {
        return Err(StudyError::invalid());
    }
    remove(db, ticket)
}

pub(crate) fn start(
    db: &mut Database,
    book_id: Id,
    mode: SessionMode,
    policy: QueuePolicy,
    now: Timestamp,
    context: super::time::LocalTimeContext,
    replace: Option<Ticket>,
) -> Result<Opened> {
    write(db, |db| {
        if current(db)? != replace {
            return Err(stale());
        }
        let randomizes = policy.randomizes;
        let start = queue::start(
            db,
            book_id,
            mode,
            now,
            &context.calendar,
            policy,
            context.name,
        )?;
        if start.cards.is_empty() {
            return Ok(Opened {
                cards: start.cards,
                ticket: None,
                group: None,
            });
        }
        let group = Group::from_queue(db, book_id, &start, randomizes)?;
        // A failed/empty start never consumes the previous checkpoint.
        if let Some(ticket) = replace {
            remove(db, ticket)?;
        }
        let ticket = Ticket {
            id: Id::new_local(),
            sequence: 0,
        };
        db.connection.execute(
            "INSERT INTO study_checkpoint VALUES(1,?1,0,?2)",
            params![
                ticket.id,
                serde_json::to_vec(&group).map_err(|_| invalid())?
            ],
        )?;
        Ok(Opened {
            ticket: Some(ticket),
            cards: start.cards,
            group: Some(group),
        })
    })
}
pub(crate) fn resume(db: &mut Database, ticket: Ticket) -> Result<Opened> {
    write(db, |db| {
        let group = load(db, ticket)?;
        let cards = group
            .items
            .iter()
            .map(|item| {
                let word = db.fetch_word(item.id)?.ok_or_else(invalid)?;
                Ok(StudyCard {
                    word: db.study_card_detail(&word)?,
                    kind: item.kind,
                    expected_progress: item.progress.clone(),
                    is_favorite: word.is_favorite,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        let ticket = store(db, ticket, &group)?;
        Ok(Opened {
            ticket: Some(ticket),
            cards,
            group: Some(group),
        })
    })
}
pub(crate) fn step(
    db: &mut Database,
    ticket: Ticket,
    action: Action,
    calendar: impl FnOnce(Timestamp) -> Result<CalendarContext>,
) -> Result<Change> {
    write(db, |db| {
        let mut group = load(db, ticket)?;
        let mut change = Change::default();
        match action {
            Action::Reveal { word_id } => {
                group.active(word_id)?;
                group.revealed = true;
            }
            Action::Page { word_id, page } => {
                group.active(word_id)?;
                if !group.revealed || page > 1 {
                    return Err(invalid());
                }
                group.card_page = page;
            }
            Action::Favorite { word_id, expected } => {
                group.active(word_id)?;
                change.favorite = Some(service::favorite(
                    db,
                    word_id,
                    expected,
                    super::time::now()?,
                )?);
            }
            Action::Rate {
                word_id,
                rating,
                now,
                retry,
            } => {
                let expected_progress = group.active(word_id)?.progress.clone();
                change = group.rate(
                    db,
                    FormalRequest {
                        word_id,
                        rating,
                        expected_progress,
                        now,
                    },
                    retry,
                    &calendar(now)?,
                )?;
                if group.index == group.queue.len() && group.items.iter().all(Item::mastered) {
                    remove(db, ticket)?;
                    return Ok(change);
                }
            }
            Action::Spell { state } => {
                if group.index != group.queue.len() {
                    return Err(invalid());
                }
                group.check_spelling(&state)?;
                if let Some(last) = &group.spelling {
                    // A submission can only stay on this question or append one
                    // retry. Only a locked card may advance to the next question.
                    let changes_round =
                        !last.reading && state.reading && last.locked && last.queue.len() == 1;
                    let advances = last.locked && !state.locked && state.queue == last.queue[1..];
                    let submits = !last.locked
                        && (state.queue == last.queue
                            || (state.locked
                                && state.queue.len() == last.queue.len() + 1
                                && state.queue.starts_with(&last.queue)));
                    if !(changes_round || last.reading == state.reading && (advances || submits)) {
                        return Err(invalid());
                    }
                }
                group.spelling = Some(state);
            }
            Action::Complete { entries } => {
                if group.index != group.queue.len() {
                    return Err(invalid());
                }
                let logs: HashMap<_, _> = group
                    .items
                    .iter()
                    .filter(|i| !i.mastered())
                    .filter_map(|i| i.log.as_ref().map(|l| (i.id, l.id)))
                    .collect();
                if entries
                    .iter()
                    .any(|e| logs.get(&e.word_id) != Some(&e.log_id))
                {
                    return Err(invalid());
                }
                if let Some(spelling) = &group.spelling {
                    if !spelling.locked
                        || spelling.queue.len() != 1
                        || entries.len() != spelling.results.len()
                    {
                        return Err(invalid());
                    }
                    for (id, r) in &spelling.results {
                        let e = entries
                            .iter()
                            .find(|e| e.word_id == *id)
                            .ok_or_else(invalid)?;
                        if e.reading_wrong_count != i64::from(r.reading.wrong_count)
                            || e.spelling_wrong_count != i64::from(r.expression.wrong_count)
                            || e.typed_answer != r.last_typed_answer
                            || e.expected_answer != r.last_expected_answer
                            || e.question_direction_raw_value != r.last_question_direction_raw_value
                        {
                            return Err(invalid());
                        }
                    }
                } else if !entries.is_empty() {
                    return Err(invalid());
                }
                service::enrich(db, entries)?;
                remove(db, ticket)?;
                return Ok(change);
            }
        }
        change.ticket = Some(store(db, ticket, &group)?);
        Ok(change)
    })
}

#[cfg(test)]
mod tests;
