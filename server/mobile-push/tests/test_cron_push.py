import sqlite3
import sys
from types import SimpleNamespace

from test_authorized_scope import bound, enroll


def test_completed_crons_notify_once_with_existing_session_permissions(env, monkeypatch):
    monkeypatch.setitem(
        sys.modules,
        "gateway.response_filters",
        SimpleNamespace(is_autonomous_silence_response=lambda text: text == "[SILENT]"),
    )
    with sqlite3.connect(env.profile.home / "state.db") as db:
        for field in ("source TEXT", "end_reason TEXT", "ended_at REAL"):
            db.execute(f"ALTER TABLE sessions ADD COLUMN {field}")
        db.execute(
            "CREATE TABLE messages(id INTEGER PRIMARY KEY, session_id TEXT, role TEXT, content TEXT)"
        )
        db.executemany(
            "INSERT INTO sessions(id, source, end_reason, ended_at) VALUES (?, 'cron', ?, ?)",
            [
                ("allowed-cron", "cron_complete", 101),
                ("denied-cron", "cron_complete", 101),
                ("silent-cron", "cron_complete", 102),
                ("failed-cron", "cron_incomplete_no_output", 103),
                ("old-cron", "cron_complete", 99),
            ],
        )
        db.executemany(
            "INSERT INTO messages(session_id, role, content) VALUES (?, 'assistant', ?)",
            [
                ("allowed-cron", "Task finished"),
                ("denied-cron", "Other profile result"),
                ("silent-cron", "[SILENT]"),
                ("failed-cron", "Partial result"),
                ("old-cron", "Previously completed"),
            ],
        )

    env.config["principals"][0]["session_ids"] += [
        "allowed-cron", "silent-cron", "failed-cron", "old-cron"
    ]
    env.save()
    enroll(env)
    for _ in range(2):
        # Re-reading the same time window also covers two workers observing one run.
        env.runtime._cron_cursor = (100, "")
        env.runtime._collect_cron_results()

    assert env.runtime._cron_cursor == (102, "silent-cron")
    events = bound(env).json()["events"]
    assert [(event["kind"], event["session_id"]) for event in events] == [
        ("turn_done", "allowed-cron")
    ]
