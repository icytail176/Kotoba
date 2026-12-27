"""Check only the synthetic profile created by preview-smoke.ps1 on a hosted VM."""
import json
import os
from pathlib import Path
import sqlite3
import sys
import time
import uuid


def check(db, version):
    assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
    assert not db.execute('PRAGMA foreign_key_check').fetchall()
    assert db.execute('PRAGMA user_version').fetchone() == (version,)
    assert db.execute('SELECT count(*) FROM vocabulary_words').fetchone() == (10609,)
    assert db.execute('SELECT enabled FROM automatic_backup').fetchone() == (1,)


def example(db):
    return db.execute("""SELECT id, word_book_id, is_favorite FROM vocabulary_words
                         WHERE canonical_key = 'jlpt:n5:000001'""").fetchone()


def prepare_w2(path, before):
    with sqlite3.connect(path.as_uri() + '?mode=rw', uri=True) as db:
        check(db, 4)
        word, book, _ = example(db)
        now = time.time_ns() // 1000
        due = now + 600_000_000
        db.execute('UPDATE vocabulary_words SET is_favorite=1 WHERE id=?', (word,))
        db.execute("INSERT INTO learning_progress VALUES(?,?,'relearning',?,0,1,1,?,?,?)",
                   (str(uuid.uuid4()), word, due, now, now, now))
        db.execute("""INSERT INTO review_logs VALUES(?,?,?,'again','review','relearning',2,0,?,
                      'meaning',NULL,NULL,NULL,0,0,0)""", (str(uuid.uuid4()), word, now, due))
        # External fixture writes have no app TEMP triggers. Model an interrupted backup.
        db.execute('UPDATE automatic_backup SET revision=revision+1, first_change=0, last_change=0')
    settings = dict(formatVersion=1, selectedBookId=book, dailyNewWordCount=7,
                    dailyReviewWordCount=13, randomizesStudyOrder=False)
    prefs = path.parent / 'settings-v1.json'
    prefs.write_text(json.dumps(settings), encoding='utf-8')
    before.mkdir()
    (before / prefs.name).write_bytes(prefs.read_bytes())
    with sqlite3.connect(before / path.name) as copy:
        db.backup(copy)
        check(copy, 4)
    db.close()
    print('W2 SQLite v4 snapshot verified before upgrade')


def verify(path, before, phase):
    with sqlite3.connect(path.as_uri() + '?mode=ro', uri=True) as db:
        check(db, 5)
        assert db.execute('SELECT count(*) FROM study_checkpoint').fetchone() == (0,)
        if phase == 'fresh':
            assert not db.execute('SELECT count(*) FROM review_logs').fetchone()[0]
        else:
            with sqlite3.connect((before / path.name).as_uri() + '?mode=ro', uri=True) as old:
                check(old, 4)
                word, book, favorite = example(old)
                assert favorite == 1 and example(db) == (word, book, favorite)
                for table in ('learning_progress', 'review_logs'):
                    query = 'SELECT * FROM ' + table
                    rows = old.execute(query).fetchall()
                    assert len(rows) == 1 and db.execute(query).fetchall() == rows, table
            prefs = 'settings-v1.json'
            current = json.loads((path.parent / prefs).read_bytes())
            for key, value in json.loads((before / prefs).read_bytes()).items():
                assert current[key] == value, key
            assert db.execute('SELECT first_change,last_change FROM automatic_backup').fetchone() == (None, None)
            folder = path.parent / 'automatic-backups'
            entries = json.loads((folder / 'index.json').read_bytes())['entries']
            assert entries
            backup = json.loads((folder / ('Kotoba-' + entries[0]['id'] + '.json')).read_bytes())
            assert backup['formatVersion'] == 2 and len(backup['words']) == 10609
            assert next(w for w in backup['words'] if w['id'] == word)['isFavorite']
            assert len(backup['progress']) == len(backup['logs']) == 1
            assert backup['progress'][0]['wordId'] == backup['logs'][0]['wordId'] == word
            assert backup['logs'][0]['rating'] == 'again'
            assert backup['progress'][0]['dueAt'] == backup['logs'][0]['scheduledDueAt']
    print('SQLite v5, 10609 words, integrity and profile checks passed:', phase)


if __name__ == '__main__':
    if os.environ.get('KOTOBA_CI_ENVIRONMENT') != 'github-hosted' or not __debug__:
        raise SystemExit('requires hosted test environment and enabled assertions')
    store, snapshot, stage = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
    if stage == 'w2':
        prepare_w2(store, snapshot)
    else:
        verify(store, snapshot, stage)
