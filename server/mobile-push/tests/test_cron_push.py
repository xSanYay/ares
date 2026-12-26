import sqlite3
import sys
from types import SimpleNamespace

from test_authorized_scope import bound, enroll

from mobile_push.service import CRON_RESULT_TTL, Runtime


def test_completed_crons_notify_once_with_existing_session_permissions(env, monkeypatch):
    now = env.runtime.store.now()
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
                ("allowed-cron", "cron_complete", now - 10),
                ("denied-cron", "cron_complete", now - 10),
                ("silent-cron", "cron_complete", now - 9),
                ("failed-cron", "cron_incomplete_no_output", now - 8),
                ("old-cron", "cron_complete", now - CRON_RESULT_TTL - 1),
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
        "allowed-cron",
        "silent-cron",
        "failed-cron",
        "old-cron",
    ]
    env.save()
    enroll(env)
    for _ in range(2):
        # Re-reading the same time window also covers two workers observing one run.
        env.runtime._cron_cursor = (now - CRON_RESULT_TTL - 60, "")
        env.runtime._collect_cron_results()

    assert env.runtime._cron_cursor == (now - 9, "silent-cron")
    events = bound(env).json()["events"]
    assert [(event["kind"], event["session_id"]) for event in events] == [
        ("turn_done", "allowed-cron")
    ]
    assert events[0]["expires_at"] == now - 10 + CRON_RESULT_TTL


def test_cron_collection_resumes_from_persisted_cursor_after_restart(env, monkeypatch):
    monkeypatch.setitem(
        sys.modules,
        "gateway.response_filters",
        SimpleNamespace(is_autonomous_silence_response=lambda _: False),
    )
    original_cursor = env.runtime._cron_cursor
    runtime = Runtime(env.profile)
    runtime.initialise()
    assert runtime._cron_cursor == original_cursor
    ended_at = original_cursor[0] + 1
    env.config["principals"][0]["session_ids"].append("session-b")
    env.save()
    enroll(env)
    monkeypatch.setattr(
        type(env.profile),
        "completed_cron_sessions",
        lambda _, after: (
            [(ended_at, "session-b", "Result")] if after < (ended_at, "session-b") else []
        ),
    )
    runtime._collect_cron_results()
    restarted = Runtime(env.profile)
    restarted.initialise()
    assert restarted._cron_cursor == (ended_at, "session-b")
    restarted._collect_cron_results()
    assert [event["session_id"] for event in bound(env).json()["events"]] == ["session-b"]


def test_deferred_cron_result_retains_expiry_when_moved_to_outbox(env):
    enroll(env)
    runtime = env.runtime
    expiry = runtime.store.now() + CRON_RESULT_TTL
    runtime._queue_inbox(
        {
            "kind": "turn_done",
            "session_id": "session-a",
            "dedup": "cron-deferred",
            "expires_at": expiry,
        },
        env.profile.policy(),
    )
    assert runtime.inbox.peek()["expires_at"] == expiry
    runtime.sender = SimpleNamespace(send=lambda *_: 201)
    runtime.deliver_one()
    assert bound(env).json()["events"][0]["expires_at"] == expiry
