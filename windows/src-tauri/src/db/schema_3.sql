-- Only explicit user deletions suppress repair. An accidental gap is still repairable.
CREATE TABLE deleted_builtins (
    canonical_id TEXT PRIMARY KEY NOT NULL
) STRICT;

-- The last shipped defaults are independent of local edits and excluded from user backups.
-- Read the payload only on a content upgrade, never on an ordinary launch.
CREATE TABLE builtin_baseline (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
    manifest BLOB NOT NULL
) STRICT;

CREATE INDEX words_by_book_spelling ON vocabulary_words(word_book_id, japanese, kana);
CREATE INDEX logs_by_date ON review_logs(reviewed_at);
