#!/usr/bin/env python3
"""Persistence helper for the Focus Must Omarchy plugin.

Stores session history in ~/.focusmust/history.db (compatible with the
Focus Must desktop app schema) and Omarchy plugin settings/active state in
~/.focusmust/omarchy-settings.json and ~/.focusmust/omarchy-session.json.
"""

from __future__ import annotations

import json
import os
import sqlite3
import stat
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

DATA_DIR = Path.home() / ".focusmust"
DB_PATH = DATA_DIR / "history.db"
# Kept separate from the desktop app's history.db so the shared schema stays untouched.
USAGE_DB_PATH = DATA_DIR / "omarchy-usage.db"
SETTINGS_PATH = DATA_DIR / "omarchy-settings.json"
LEGACY_SETTINGS_PATH = DATA_DIR / "settings.json"
SESSION_PATH = DATA_DIR / "omarchy-session.json"

MAX_WHITELIST_ITEMS = 200
MAX_STRING_LEN = 500
MAX_FOCUS_MINUTES = 480
APP_RANKING_LIMIT = 8

# Session history and active task details are private to the user account.
DATA_DIR_MODE = 0o700
FILE_MODE = 0o600
DB_SIDECAR_SUFFIXES = ("-wal", "-shm", "-journal")


class StorageError(Exception):
    """The private storage boundary could not be established or verified."""


def _secure_existing(path: Path, mode: int, *, directory: bool) -> None:
    """Verify `path` is a real, user-owned path with private permissions.

    Anything else - a symlink, a path owned by another user, a wrong file type,
    or permissions that cannot be tightened - is a hard failure: callers must not
    read or write session data through a boundary they cannot prove is private.
    """
    try:
        st = path.lstat()
    except FileNotFoundError:
        return
    except OSError as exc:
        raise StorageError(f"cannot inspect {path}: {exc}") from exc

    if stat.S_ISLNK(st.st_mode):
        raise StorageError(f"{path} must not be a symbolic link")
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if not expected(st.st_mode):
        kind = "directory" if directory else "regular file"
        raise StorageError(f"{path} is not a {kind}")
    if st.st_uid != os.getuid():
        raise StorageError(f"{path} is owned by another user")

    if stat.S_IMODE(st.st_mode) != mode:
        try:
            os.chmod(path, mode)
        except OSError as exc:
            raise StorageError(f"cannot secure {path}: {exc}") from exc
        try:
            st = path.lstat()
        except OSError as exc:
            raise StorageError(f"cannot re-inspect {path}: {exc}") from exc
    if stat.S_IMODE(st.st_mode) & 0o077:
        raise StorageError(f"{path} permissions are not private")


def ensure_data_dir() -> None:
    """Create the data directory if needed, then prove it is private."""
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True, mode=DATA_DIR_MODE)
    except OSError as exc:
        raise StorageError(f"cannot create data directory {DATA_DIR}: {exc}") from exc
    _secure_existing(DATA_DIR, DATA_DIR_MODE, directory=True)


def _secure_db_files(base: Path) -> None:
    """Verify a SQLite database and its sidecars before it is opened or written."""
    _secure_existing(base, FILE_MODE, directory=False)
    for suffix in DB_SIDECAR_SUFFIXES:
        _secure_existing(Path(str(base) + suffix), FILE_MODE, directory=False)


def _secure_settings_files() -> None:
    _secure_existing(SETTINGS_PATH, FILE_MODE, directory=False)
    _secure_existing(LEGACY_SETTINGS_PATH, FILE_MODE, directory=False)


def _secure_session_file() -> None:
    _secure_existing(SESSION_PATH, FILE_MODE, directory=False)


def ensure_storage_boundary() -> None:
    """Gate every read and write: the data directory itself must be private.

    Individual files are verified by the accessor that touches them, so an
    unreadable usage database can never stop a valid saved session from being
    restored, while no file is ever read or written through an unsafe path.
    """
    ensure_data_dir()


def _atomic_write_json(path: Path, payload: dict[str, Any]) -> None:
    """Write JSON atomically through a unique, private temporary file."""
    ensure_data_dir()
    data = json.dumps(payload, indent=2) + "\n"
    fd, tmp_name = tempfile.mkstemp(dir=str(DATA_DIR), prefix=path.name + ".", suffix=".tmp")
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp, FILE_MODE)
        os.replace(tmp, path)
    except BaseException:
        try:
            tmp.unlink()
        except OSError:
            pass
        raise
    _secure_existing(path, FILE_MODE, directory=False)


def open_db() -> sqlite3.Connection:
    ensure_data_dir()
    _secure_db_files(DB_PATH)
    conn = sqlite3.connect(str(DB_PATH), timeout=5.0)
    conn.execute("PRAGMA journal_mode = WAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_type TEXT NOT NULL,
            started_at INTEGER NOT NULL,
            ended_at INTEGER NOT NULL,
            duration_secs INTEGER NOT NULL,
            task TEXT,
            whitelist_json TEXT NOT NULL DEFAULT '[]'
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_sessions_started_at ON sessions(started_at DESC)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_sessions_type_started_at ON sessions(session_type, started_at DESC)"
    )
    conn.commit()
    # WAL mode creates sidecar files lazily; secure them as soon as they exist.
    _secure_db_files(DB_PATH)
    return conn


def clean_str(val: Any, max_len: int = MAX_STRING_LEN) -> str:
    if not isinstance(val, str):
        return ""
    return val.replace("\x00", "").strip()[:max_len]


def clean_whitelist(val: Any) -> list[str]:
    if not isinstance(val, list):
        return []
    out: list[str] = []
    seen: set[str] = set()
    for item in val[:MAX_WHITELIST_ITEMS]:
        s = clean_str(item, 200)
        key = s.lower()
        if s and key not in seen:
            seen.add(key)
            out.append(s)
    return out


def clamp_int(val: Any, default: int, lo: int, hi: int) -> int:
    try:
        n = int(val)
    except (TypeError, ValueError):
        return default
    return max(lo, min(hi, n))




def _read_json_object(path: Path, label: str) -> dict[str, Any]:
    """Read a JSON object file; an existing file that cannot be read or parsed is an error.

    Returning an empty object for a damaged file would let the caller treat it as
    "no session" and then overwrite it, so a damaged file must surface instead.
    """
    try:
        raw = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        return {}
    except OSError as exc:
        raise StorageError(f"cannot read {label} file {path}: {exc}") from exc
    if raw.strip() == "":
        raise StorageError(f"{label} file {path} is empty")
    try:
        parsed = json.loads(raw)
    except ValueError as exc:
        raise StorageError(f"{label} file {path} is not valid JSON: {exc}") from exc
    if not isinstance(parsed, dict):
        raise StorageError(f"{label} file {path} is not a JSON object")
    return parsed


def _refuse_to_overwrite_unreadable(path: Path, label: str) -> None:
    """Never replace a file we could not read; its contents may still matter."""
    if not path.exists():
        return
    _read_json_object(path, label)


def default_settings() -> dict[str, Any]:
    return {
        "default_whitelist": [],
        "break_reminder_minutes": 0,
        "sound_alerts": True,
        "block_distractions": True,
        "allow_temp_pass": True,
        "allow_pause": True,
        "focus_duration_minutes": 0,
        "allow_early_end": True,
    }


def empty_analytics() -> dict[str, Any]:
    return {
        "summary": {
            "total_focus_secs": 0,
            "total_break_secs": 0,
            "total_sessions": 0,
            "focus_sessions": 0,
            "break_sessions": 0,
        },
        "daily_trend": [],
        "focus_hour_distribution": [],
        "app_ranking": {"items": [], "total_seconds": 0},
    }


def load_settings() -> dict[str, Any]:
    ensure_data_dir()
    _secure_settings_files()
    defaults: dict[str, Any] = default_settings()
    if SETTINGS_PATH.exists():
        raw = _read_json_object(SETTINGS_PATH, "settings")
        return {
            "default_whitelist": clean_whitelist(raw.get("default_whitelist")),
            "break_reminder_minutes": clamp_int(
                raw.get("break_reminder_minutes"), 0, 0, 180
            ),
            "sound_alerts": bool(raw.get("sound_alerts", True)),
            "block_distractions": bool(raw.get("block_distractions", True)),
            "allow_temp_pass": bool(raw.get("allow_temp_pass", True)),
            "allow_pause": bool(raw.get("allow_pause", True)),
            "focus_duration_minutes": clamp_int(
                raw.get("focus_duration_minutes"), 0, 0, MAX_FOCUS_MINUTES
            ),
            "allow_early_end": bool(raw.get("allow_early_end", True)),
        }

    if LEGACY_SETTINGS_PATH.exists():
        raw = _read_json_object(LEGACY_SETTINGS_PATH, "settings")
        defaults["break_reminder_minutes"] = clamp_int(
            raw.get("break_reminder_minutes"), 0, 0, 180
        )

    return defaults


def save_settings(payload: dict[str, Any]) -> dict[str, Any]:
    ensure_data_dir()
    _secure_settings_files()
    _refuse_to_overwrite_unreadable(SETTINGS_PATH, "settings")
    cleaned = {
        "default_whitelist": clean_whitelist(payload.get("default_whitelist")),
        "break_reminder_minutes": clamp_int(
            payload.get("break_reminder_minutes"), 0, 0, 180
        ),
        "sound_alerts": bool(payload.get("sound_alerts", True)),
        "block_distractions": bool(payload.get("block_distractions", True)),
        "allow_temp_pass": bool(payload.get("allow_temp_pass", True)),
        "allow_pause": bool(payload.get("allow_pause", True)),
        "focus_duration_minutes": clamp_int(
            payload.get("focus_duration_minutes"), 0, 0, MAX_FOCUS_MINUTES
        ),
        "allow_early_end": bool(payload.get("allow_early_end", True)),
    }
    _atomic_write_json(SETTINGS_PATH, cleaned)
    return cleaned


def load_session() -> dict[str, Any]:
    ensure_data_dir()
    _secure_session_file()
    raw = _read_json_object(SESSION_PATH, "session")
    if not raw:
        return {}

    now = int(time.time())
    max_ts = now + 86400 * 7
    focus_started_at = clamp_int(raw.get("focus_started_at"), 0, 0, max_ts)
    paused = bool(raw.get("paused", False))
    paused_at = clamp_int(raw.get("paused_at"), 0, 0, max_ts)
    free_started_at = clamp_int(raw.get("free_activity_started_at"), 0, 0, max_ts)
    free_end_at = clamp_int(raw.get("free_activity_end_at"), 0, 0, max_ts)
    # Drop expired break sessions on load
    if free_end_at > 0 and free_end_at <= now:
        free_started_at = 0
        free_end_at = 0
    return {
        "focus_started_at": focus_started_at,
        "paused": paused if focus_started_at > 0 else False,
        "paused_at": paused_at if (focus_started_at > 0 and paused) else 0,
        "free_activity_started_at": free_started_at,
        "free_activity_end_at": free_end_at,
        "task_description": clean_str(raw.get("task_description"), 400),
        "session_whitelist": clean_whitelist(raw.get("session_whitelist")),
        "reminders_fired": clamp_int(raw.get("reminders_fired"), 0, 0, 1000),
        "focus_target_minutes": clamp_int(
            raw.get("focus_target_minutes"), 0, 0, MAX_FOCUS_MINUTES
        ),
    }


def save_session(payload: dict[str, Any]) -> dict[str, Any]:
    ensure_data_dir()
    _secure_session_file()
    _refuse_to_overwrite_unreadable(SESSION_PATH, "session")
    now = int(time.time())
    max_ts = now + 86400 * 7
    cleaned = {
        "focus_started_at": clamp_int(payload.get("focus_started_at"), 0, 0, max_ts),
        "paused": bool(payload.get("paused", False)),
        "paused_at": clamp_int(payload.get("paused_at"), 0, 0, max_ts),
        "free_activity_started_at": clamp_int(
            payload.get("free_activity_started_at"), 0, 0, max_ts
        ),
        "free_activity_end_at": clamp_int(
            payload.get("free_activity_end_at"), 0, 0, max_ts
        ),
        "task_description": clean_str(payload.get("task_description"), 400),
        "session_whitelist": clean_whitelist(payload.get("session_whitelist")),
        "reminders_fired": clamp_int(payload.get("reminders_fired"), 0, 0, 1000),
        "focus_target_minutes": clamp_int(
            payload.get("focus_target_minutes"), 0, 0, MAX_FOCUS_MINUTES
        ),
    }
    _atomic_write_json(SESSION_PATH, cleaned)
    return cleaned


def load_history_page(
    conn: sqlite3.Connection, offset: int = 0, limit: int = 50
) -> dict[str, Any]:
    limit = max(1, min(500, int(limit)))
    offset = max(0, int(offset))
    rows = conn.execute(
        """
        SELECT session_type, started_at, ended_at, duration_secs, task, whitelist_json
        FROM sessions
        ORDER BY started_at DESC
        LIMIT ? OFFSET ?
        """,
        (limit + 1, offset),
    ).fetchall()

    items = []
    for row in rows[:limit]:
        try:
            whitelist = json.loads(row[5]) if row[5] else []
            if not isinstance(whitelist, list):
                whitelist = []
        except ValueError:
            whitelist = []
        items.append(
            {
                "session_type": str(row[0]),
                "started_at": int(row[1]),
                "ended_at": int(row[2]),
                "duration_secs": int(row[3]),
                "task": row[4] if row[4] is not None else "",
                "whitelist": whitelist,
            }
        )
    return {"items": items, "has_more": len(rows) > limit}


def load_analytics(conn: sqlite3.Connection) -> dict[str, Any]:
    row = conn.execute(
        """
        SELECT
            COUNT(*),
            COALESCE(SUM(CASE WHEN session_type = 'focus' THEN 1 ELSE 0 END), 0),
            COALESCE(SUM(CASE WHEN session_type = 'break' THEN 1 ELSE 0 END), 0),
            COALESCE(SUM(CASE WHEN session_type = 'focus' THEN duration_secs ELSE 0 END), 0),
            COALESCE(SUM(CASE WHEN session_type = 'break' THEN duration_secs ELSE 0 END), 0)
        FROM sessions
        """
    ).fetchone()
    summary = {
        "total_sessions": int(row[0] or 0),
        "focus_sessions": int(row[1] or 0),
        "break_sessions": int(row[2] or 0),
        "total_focus_secs": int(row[3] or 0),
        "total_break_secs": int(row[4] or 0),
    }

    trend_rows = conn.execute(
        """
        SELECT
            strftime('%Y-%m-%d', started_at, 'unixepoch', 'localtime') AS day,
            COALESCE(SUM(CASE WHEN session_type = 'focus' THEN duration_secs ELSE 0 END), 0),
            COALESCE(SUM(CASE WHEN session_type = 'break' THEN duration_secs ELSE 0 END), 0)
        FROM sessions
        WHERE started_at >= strftime('%s', 'now', '-29 days')
        GROUP BY day
        ORDER BY day ASC
        """
    ).fetchall()
    daily_trend = [
        {
            "day": str(r[0]),
            "focus_secs": int(r[1] or 0),
            "break_secs": int(r[2] or 0),
        }
        for r in trend_rows
        if r[0]
    ]

    by_hour = [{"hour": h, "focus_secs": 0, "sessions": 0} for h in range(24)]
    hour_rows = conn.execute(
        """
        SELECT
            CAST(strftime('%H', started_at, 'unixepoch', 'localtime') AS INTEGER) AS hr,
            COUNT(*),
            COALESCE(SUM(duration_secs), 0)
        FROM sessions
        WHERE session_type = 'focus'
        GROUP BY hr
        ORDER BY hr ASC
        """
    ).fetchall()
    for r in hour_rows:
        hr = int(r[0]) if r[0] is not None else -1
        if 0 <= hr < 24:
            by_hour[hr]["sessions"] = int(r[1] or 0)
            by_hour[hr]["focus_secs"] = int(r[2] or 0)

    return {
        "summary": summary,
        "daily_trend": daily_trend,
        "focus_hour_distribution": by_hour,
    }


def append_session(conn: sqlite3.Connection, payload: dict[str, Any]) -> bool:
    session_type = clean_str(payload.get("session_type"), 20)
    if session_type not in ("focus", "break"):
        return False
    now = int(time.time())
    max_ts = now + 86400
    started_at = clamp_int(payload.get("started_at"), 0, 1, max_ts)
    ended_at = clamp_int(payload.get("ended_at"), now, started_at, max_ts)
    duration_secs = clamp_int(
        payload.get("duration_secs"), max(0, ended_at - started_at), 0, 86400 * 7
    )
    if duration_secs < 10:
        return False
    task = clean_str(payload.get("task"), 400) if session_type == "focus" else None
    if task == "":
        task = None
    whitelist = clean_whitelist(payload.get("whitelist")) if session_type == "focus" else []
    conn.execute(
        """
        INSERT INTO sessions (
            session_type, started_at, ended_at, duration_secs, task, whitelist_json
        ) VALUES (?, ?, ?, ?, ?, ?)
        """,
        (
            session_type,
            started_at,
            ended_at,
            duration_secs,
            task,
            json.dumps(whitelist),
        ),
    )
    conn.commit()
    return True



# ---- Focus app usage -------------------------------------------------------


def open_usage_db() -> sqlite3.Connection:
    """Open the plugin's own usage database (never the shared history schema)."""
    ensure_data_dir()
    _secure_db_files(USAGE_DB_PATH)
    conn = sqlite3.connect(str(USAGE_DB_PATH), timeout=5.0)
    conn.execute("PRAGMA journal_mode = WAL")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS app_usage (
            session_started_at INTEGER NOT NULL,
            app_id TEXT NOT NULL,
            seconds INTEGER NOT NULL,
            PRIMARY KEY (session_started_at, app_id)
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_app_usage_app ON app_usage(app_id)")
    conn.commit()
    _secure_db_files(USAGE_DB_PATH)
    return conn


def append_usage(conn: sqlite3.Connection, payload: dict[str, Any]) -> int:
    started_at = clamp_int(
        payload.get("session_started_at"), 0, 0, int(time.time()) + 86400
    )
    entries = payload.get("entries")
    if started_at <= 0 or not isinstance(entries, list):
        return 0

    rows: list[tuple[int, str, int]] = []
    for item in entries[:500]:
        if not isinstance(item, dict):
            continue
        app_id = clean_str(item.get("app_id"), 200).lower()
        seconds = clamp_int(item.get("seconds"), 0, 0, 86400 * 7)
        if not app_id or seconds <= 0:
            continue
        rows.append((started_at, app_id, seconds))
    if not rows:
        return 0

    conn.executemany(
        """
        INSERT INTO app_usage (session_started_at, app_id, seconds)
        VALUES (?, ?, ?)
        ON CONFLICT(session_started_at, app_id)
        DO UPDATE SET seconds = seconds + excluded.seconds
        """,
        rows,
    )
    conn.commit()
    return len(rows)


def load_app_ranking(
    conn: sqlite3.Connection, limit: int = APP_RANKING_LIMIT, days: int = 0
) -> dict[str, Any]:
    limit = max(1, min(50, int(limit)))
    days = max(0, min(3650, int(days)))
    params: list[Any] = []
    where = ""
    if days > 0:
        where = "WHERE session_started_at >= ?"
        params.append(int(time.time()) - days * 86400)

    rows = conn.execute(
        f"""
        SELECT app_id, SUM(seconds) AS total
        FROM app_usage
        {where}
        GROUP BY app_id
        ORDER BY total DESC, app_id ASC
        LIMIT ?
        """,
        params + [limit],
    ).fetchall()
    total_row = conn.execute(
        f"SELECT COALESCE(SUM(seconds), 0) FROM app_usage {where}", params
    ).fetchone()

    return {
        "items": [
            {"app_id": str(row[0]), "seconds": int(row[1] or 0)} for row in rows
        ],
        "total_seconds": int(total_row[0] or 0),
    }


def safe_app_ranking(
    limit: int = APP_RANKING_LIMIT, days: int = 0
) -> tuple[dict[str, Any], str | None]:
    """Ranking plus an error string; an unreadable usage database is not fatal."""
    try:
        conn = open_usage_db()
    except (StorageError, sqlite3.Error, OSError) as exc:
        return {"items": [], "total_seconds": 0}, str(exc)
    try:
        return load_app_ranking(conn, limit, days), None
    except sqlite3.Error as exc:
        return {"items": [], "total_seconds": 0}, str(exc)
    finally:
        conn.close()

def read_stdin_json() -> dict[str, Any]:
    raw = sys.stdin.read()
    if not raw.strip():
        return {}
    parsed = json.loads(raw)
    if not isinstance(parsed, dict):
        raise ValueError("JSON object expected")
    return parsed


def main() -> int:
    if len(sys.argv) < 2:
        print(json.dumps({"error": "missing command"}))
        return 1

    # Every file this helper creates (SQLite sidecars, temp files) must stay private.
    os.umask(0o077)

    cmd = sys.argv[1]

    try:
        # No command may read or write session data before the boundary is proven private.
        ensure_storage_boundary()
    except StorageError as exc:
        print(f"Focus Must storage unavailable: {exc}", file=sys.stderr)
        print(json.dumps({"error": "storage_unavailable", "detail": str(exc)}))
        return 1

    try:
        if cmd == "load":
            # Settings and the saved session are restored independently: an
            # unreadable usage or history database must never hide a valid
            # session, and the caller is told exactly which part failed.
            errors: dict[str, str | None] = {
                "settings": None,
                "session": None,
                "history": None,
                "usage": None,
            }

            try:
                settings = load_settings()
            except (StorageError, OSError, ValueError) as exc:
                settings = default_settings()
                errors["settings"] = str(exc)

            try:
                session = load_session()
            except (StorageError, OSError, ValueError) as exc:
                session = {}
                errors["session"] = str(exc)

            history = {"items": [], "has_more": False}
            analytics = empty_analytics()
            try:
                conn = open_db()
                try:
                    history = load_history_page(conn, 0, 50)
                    analytics = load_analytics(conn)
                finally:
                    conn.close()
            except (StorageError, sqlite3.Error, OSError) as exc:
                errors["history"] = str(exc)

            ranking, ranking_error = safe_app_ranking()
            analytics["app_ranking"] = ranking
            errors["usage"] = ranking_error

            out = {
                "settings": settings,
                "session": session,
                "history": history,
                "analytics": analytics,
                "errors": errors,
            }
            print(json.dumps(out))
            return 0

        if cmd == "save-settings":
            payload = read_stdin_json()
            saved = save_settings(payload)
            print(json.dumps({"ok": True, "settings": saved}))
            return 0

        if cmd == "save-session":
            payload = read_stdin_json()
            saved = save_session(payload)
            print(json.dumps({"ok": True, "session": saved}))
            return 0

        if cmd == "append-session":
            payload = read_stdin_json()
            conn = open_db()
            try:
                recorded = append_session(conn, payload)
                analytics = load_analytics(conn)
                ranking, ranking_error = safe_app_ranking()
                analytics["app_ranking"] = ranking
                out = {
                    "ok": True,
                    "recorded": recorded,
                    "history": load_history_page(conn, 0, 50),
                    "analytics": analytics,
                }
            finally:
                conn.close()
            print(json.dumps(out))
            return 0

        if cmd == "append-usage":
            payload = read_stdin_json()
            conn = open_usage_db()
            try:
                recorded = append_usage(conn, payload)
                out = {
                    "ok": True,
                    "recorded": recorded,
                    "app_ranking": load_app_ranking(conn),
                }
            finally:
                conn.close()
            print(json.dumps(out))
            return 0

        if cmd == "app-ranking":
            limit = clamp_int(sys.argv[2] if len(sys.argv) > 2 else APP_RANKING_LIMIT, APP_RANKING_LIMIT, 1, 50)
            days = clamp_int(sys.argv[3] if len(sys.argv) > 3 else 0, 0, 0, 3650)
            conn = open_usage_db()
            try:
                out = load_app_ranking(conn, limit, days)
            finally:
                conn.close()
            print(json.dumps(out))
            return 0

        if cmd == "history-page":
            offset = clamp_int(sys.argv[2] if len(sys.argv) > 2 else 0, 0, 0, 1000000)
            limit = clamp_int(sys.argv[3] if len(sys.argv) > 3 else 50, 50, 1, 500)
            conn = open_db()
            try:
                out = load_history_page(conn, offset, limit)
            finally:
                conn.close()
            print(json.dumps(out))
            return 0

        if cmd == "analytics":
            conn = open_db()
            try:
                out = load_analytics(conn)
                ranking, ranking_error = safe_app_ranking()
                out["app_ranking"] = ranking
                out["usage_error"] = ranking_error
            finally:
                conn.close()
            print(json.dumps(out))
            return 0

        print(json.dumps({"error": f"unknown command: {cmd}"}))
        return 1
    except StorageError as exc:
        print(f"Focus Must storage unavailable: {exc}", file=sys.stderr)
        print(json.dumps({"error": "storage_unavailable", "detail": str(exc)}))
        return 1
    except Exception as exc:
        print(json.dumps({"error": str(exc)}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
