-- A checkpoint belongs to this profile only. Do not cascade on word deletion:
-- keep the invalid checkpoint visible until explicitly discarded.
CREATE TABLE study_checkpoint (
    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
    session_id TEXT NOT NULL,
    sequence INTEGER NOT NULL CHECK(sequence >= 0),
    payload BLOB NOT NULL
) STRICT;
