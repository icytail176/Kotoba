-- This housekeeping row never enters a Windows v2 vocabulary export.
CREATE TABLE automatic_backup (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
    enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
    revision INTEGER NOT NULL CHECK(revision >= 0),
    first_change INTEGER,
    last_change INTEGER,
    CHECK ((first_change IS NULL) = (last_change IS NULL))
) STRICT;

INSERT INTO automatic_backup VALUES (1, 1, 0, NULL, NULL);
-- Protect existing preview data once on upgrade. A clean install is seeded later.
UPDATE automatic_backup SET first_change=0, last_change=0
WHERE EXISTS(SELECT 1 FROM word_books) OR EXISTS(SELECT 1 FROM deleted_builtins);
