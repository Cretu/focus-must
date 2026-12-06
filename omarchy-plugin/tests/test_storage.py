import json
import os
import re
import stat
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

PLUGIN_DIR = Path(__file__).resolve().parent.parent
STORAGE_PY = PLUGIN_DIR / "storage.py"


def duplicate_signal_handlers(src: str) -> list[str]:
    """Report signal handlers declared twice inside the same QML object block.

    QML rejects a duplicate `onSomethingChanged:` handler, and the whole
    component then fails to load - which silently leaves the plugin service
    (and with it the shield) unloaded.
    """
    duplicates: list[str] = []
    stack: list[set[str]] = []
    handler_re = re.compile(r"\bon([A-Z][A-Za-z0-9_]*)\s*:")
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        two = src[i : i + 2]
        if two == "//":
            end = src.find("\n", i)
            i = n if end == -1 else end + 1
            continue
        if two == "/*":
            end = src.find("*/", i + 2)
            i = n if end == -1 else end + 2
            continue
        if ch in "\"'":
            quote = ch
            i += 1
            while i < n:
                if src[i] == "\\":
                    i += 2
                    continue
                if src[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        if ch == "{":
            stack.append(set())
            i += 1
            continue
        if ch == "}":
            if stack:
                stack.pop()
            i += 1
            continue
        match = handler_re.match(src, i)
        if match and stack:
            name = match.group(1)
            if name in stack[-1]:
                duplicates.append(f"on{name}")
            else:
                stack[-1].add(name)
            i = match.end()
            continue
        i += 1
    return duplicates


def run_storage(home_dir: Path, args: list[str], stdin_obj=None):
    env = os.environ.copy()
    env["HOME"] = str(home_dir)
    proc = subprocess.run(
        ["python3", str(STORAGE_PY), *args],
        input=json.dumps(stdin_obj) if stdin_obj is not None else None,
        text=True,
        capture_output=True,
        env=env,
        check=True,
    )
    return json.loads(proc.stdout)


def run_storage_raw(home_dir: Path, args: list[str], stdin_obj=None):
    """Run the helper without requiring success, for fail-closed assertions."""
    env = os.environ.copy()
    env["HOME"] = str(home_dir)
    proc = subprocess.run(
        ["python3", str(STORAGE_PY), *args],
        input=json.dumps(stdin_obj) if stdin_obj is not None else None,
        text=True,
        capture_output=True,
        env=env,
        check=False,
    )
    return proc.returncode, proc.stdout, proc.stderr



class TestFocusMustPlugin(unittest.TestCase):
    def test_settings_and_session_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            loaded = run_storage(home, ["load"])
            self.assertEqual(loaded["settings"]["default_whitelist"], [])
            self.assertEqual(loaded["settings"]["break_reminder_minutes"], 0)
            self.assertEqual(loaded["history"]["items"], [])

            saved = run_storage(
                home,
                ["save-settings"],
                {
                    "default_whitelist": ["foot", "FOOT", "google-chrome"],
                    "break_reminder_minutes": 999,
                    "sound_alerts": False,
                    "block_distractions": True,
                    "allow_temp_pass": False,
                },
            )
            self.assertEqual(saved["settings"]["default_whitelist"], ["foot", "google-chrome"])
            self.assertEqual(saved["settings"]["break_reminder_minutes"], 180)
            self.assertFalse(saved["settings"]["sound_alerts"])
            self.assertFalse(saved["settings"]["allow_temp_pass"])

            now = int(time.time())
            run_storage(
                home,
                ["save-session"],
                {
                    "focus_started_at": now - 120,
                    "paused": True,
                    "paused_at": now - 10,
                    "task_description": "Ship plugin",
                    "session_whitelist": ["foot"],
                    "reminders_fired": 1,
                },
            )
            reloaded = run_storage(home, ["load"])
            self.assertEqual(reloaded["session"]["task_description"], "Ship plugin")
            self.assertTrue(reloaded["session"]["paused"])
            self.assertEqual(reloaded["session"]["reminders_fired"], 1)
            self.assertFalse(reloaded["settings"]["allow_temp_pass"])

    def test_append_session_threshold_pagination_and_analytics(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            now = int(time.time())

            short_res = run_storage(
                home,
                ["append-session"],
                {
                    "session_type": "focus",
                    "started_at": now - 5,
                    "ended_at": now,
                    "duration_secs": 5,
                    "task": "Too short",
                },
            )
            self.assertFalse(short_res["recorded"])
            self.assertEqual(short_res["analytics"]["summary"]["total_sessions"], 0)

            res1 = run_storage(
                home,
                ["append-session"],
                {
                    "session_type": "focus",
                    "started_at": now - 1200,
                    "ended_at": now - 600,
                    "duration_secs": 600,
                    "task": "Deep work",
                    "whitelist": ["foot"],
                },
            )
            self.assertTrue(res1["recorded"])

            res2 = run_storage(
                home,
                ["append-session"],
                {
                    "session_type": "break",
                    "started_at": now - 300,
                    "ended_at": now,
                    "duration_secs": 300,
                },
            )
            self.assertTrue(res2["recorded"])
            summary = res2["analytics"]["summary"]
            self.assertEqual(summary["total_sessions"], 2)
            self.assertEqual(summary["focus_sessions"], 1)
            self.assertEqual(summary["break_sessions"], 1)
            self.assertEqual(summary["total_focus_secs"], 600)
            self.assertEqual(summary["total_break_secs"], 300)

            page0 = run_storage(home, ["history-page", "0", "1"])
            self.assertEqual(len(page0["items"]), 1)
            self.assertTrue(page0["has_more"])

            page1 = run_storage(home, ["history-page", "1", "1"])
            self.assertEqual(len(page1["items"]), 1)
            self.assertFalse(page1["has_more"])
            self.assertEqual(page1["items"][0]["task"], "Deep work")

    def test_private_permissions_for_data_dir_and_files(self):
        previous_umask = os.umask(0o022)  # common ambient umask must not leak
        try:
            with tempfile.TemporaryDirectory() as tmp:
                home = Path(tmp)
                data_dir = home / ".focusmust"

                # Pre-existing data created with loose permissions must be tightened.
                data_dir.mkdir(mode=0o755)
                (data_dir / "history.db").write_bytes(b"")
                (data_dir / "omarchy-settings.json").write_text("{}", encoding="utf-8")
                os.chmod(data_dir / "history.db", 0o644)
                os.chmod(data_dir / "omarchy-settings.json", 0o644)

                now = int(time.time())
                run_storage(home, ["load"])
                run_storage(
                    home,
                    ["save-settings"],
                    {"default_whitelist": ["foot"], "allow_temp_pass": True},
                )
                run_storage(
                    home,
                    ["save-session"],
                    {"focus_started_at": now - 60, "task_description": "Private task"},
                )
                run_storage(
                    home,
                    ["append-session"],
                    {
                        "session_type": "focus",
                        "started_at": now - 600,
                        "ended_at": now,
                        "duration_secs": 600,
                        "task": "Private task",
                        "whitelist": ["foot"],
                    },
                )

                self.assertEqual(
                    stat.S_IMODE(data_dir.stat().st_mode) & 0o077, 0, "data dir must be private"
                )
                for entry in data_dir.iterdir():
                    mode = stat.S_IMODE(entry.stat().st_mode)
                    self.assertEqual(
                        mode & 0o077, 0, f"{entry.name} must not be group/world accessible"
                    )
                    self.assertFalse(
                        entry.name.endswith(".tmp"), f"temporary file {entry.name} left behind"
                    )

                # Atomic writes must not reuse a predictable fixed temp path.
                self.assertFalse((data_dir / "omarchy-settings.tmp").exists())
                self.assertFalse((data_dir / "omarchy-session.tmp").exists())
        finally:
            os.umask(previous_umask)

    def test_new_settings_and_focus_target_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)

            loaded = run_storage(home, ["load"])
            self.assertTrue(loaded["settings"]["allow_pause"])
            self.assertEqual(loaded["settings"]["focus_duration_minutes"], 0)
            self.assertTrue(loaded["settings"]["allow_early_end"])

            saved = run_storage(
                home,
                ["save-settings"],
                {
                    "default_whitelist": ["foot"],
                    "allow_pause": False,
                    "focus_duration_minutes": 9999,
                    "allow_early_end": False,
                },
            )
            self.assertFalse(saved["settings"]["allow_pause"])
            self.assertEqual(saved["settings"]["focus_duration_minutes"], 480)
            self.assertFalse(saved["settings"]["allow_early_end"])

            now = int(time.time())
            run_storage(
                home,
                ["save-session"],
                {"focus_started_at": now - 60, "focus_target_minutes": 45},
            )
            reloaded = run_storage(home, ["load"])
            self.assertEqual(reloaded["session"]["focus_target_minutes"], 45)
            self.assertEqual(reloaded["settings"]["focus_duration_minutes"], 480)

    def test_app_usage_ranking(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            now = int(time.time())

            res = run_storage(
                home,
                ["append-usage"],
                {
                    "session_started_at": now - 600,
                    "entries": [
                        {"app_id": "code", "seconds": 600},
                        {"app_id": "chrome", "seconds": 1200},
                        {"app_id": "code", "seconds": 300},
                        {"app_id": "ignored", "seconds": 0},
                        {"app_id": "", "seconds": 50},
                        "not-a-dict",
                    ],
                },
            )
            self.assertEqual(res["recorded"], 3)
            ranking = res["app_ranking"]
            self.assertEqual([item["app_id"] for item in ranking["items"]], ["chrome", "code"])
            self.assertEqual(ranking["items"][0]["seconds"], 1200)
            self.assertEqual(ranking["items"][1]["seconds"], 900)
            self.assertEqual(ranking["total_seconds"], 2100)

            # A second flush for the same session merges instead of duplicating.
            merged = run_storage(
                home,
                ["append-usage"],
                {
                    "session_started_at": now - 600,
                    "entries": [{"app_id": "code", "seconds": 100}],
                },
            )
            self.assertEqual(merged["app_ranking"]["items"][1]["seconds"], 1000)

            # Older usage is excluded by the days filter.
            run_storage(
                home,
                ["append-usage"],
                {"session_started_at": now - 40 * 86400, "entries": [{"app_id": "old", "seconds": 999}]},
            )
            recent = run_storage(home, ["app-ranking", "5", "30"])
            self.assertNotIn("old", [item["app_id"] for item in recent["items"]])
            everything = run_storage(home, ["app-ranking", "5", "0"])
            self.assertIn("old", [item["app_id"] for item in everything["items"]])

            # The usage database stays private like the rest of the data.
            usage_db = home / ".focusmust" / "omarchy-usage.db"
            self.assertEqual(stat.S_IMODE(usage_db.stat().st_mode) & 0o077, 0)

    def test_storage_fails_closed_when_boundary_cannot_be_secured(self):
        # A data directory that is a symlink to a shared location must be refused.
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            shared = home / "shared"
            shared.mkdir(mode=0o777)
            (home / ".focusmust").symlink_to(shared, target_is_directory=True)

            for args in (["load"], ["save-settings"], ["save-session"], ["analytics"]):
                code, out, err = run_storage_raw(home, args, {} if args[0].startswith("save") else None)
                self.assertNotEqual(code, 0, f"{args} must fail when the boundary is unsafe")
                self.assertIn("storage", err.lower())
                self.assertEqual(json.loads(out)["error"], "storage_unavailable")

            # Nothing may have been written through the unsafe path.
            self.assertEqual(list(shared.iterdir()), [])

        # A data path that is not a directory must be refused.
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / ".focusmust").write_text("not a directory", encoding="utf-8")
            code, out, _ = run_storage_raw(home, ["load"])
            self.assertNotEqual(code, 0)
            self.assertEqual(json.loads(out)["error"], "storage_unavailable")

    def test_unreadable_history_db_does_not_block_session_restore(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            now = int(time.time())
            run_storage(
                home,
                ["save-session"],
                {"focus_started_at": now - 300, "task_description": "Keep me", "focus_target_minutes": 45},
            )

            data_dir = home / ".focusmust"
            elsewhere = home / "elsewhere.db"
            elsewhere.write_bytes(b"")
            (data_dir / "history.db").symlink_to(elsewhere)

            # The saved session must still come back, with the failure reported.
            loaded = run_storage(home, ["load"])
            self.assertEqual(loaded["session"]["task_description"], "Keep me")
            self.assertEqual(loaded["session"]["focus_target_minutes"], 45)
            self.assertIsNotNone(loaded["errors"]["history"])
            self.assertIsNone(loaded["errors"]["session"])
            self.assertEqual(loaded["history"]["items"], [])

            # Commands that need the history database still refuse it.
            for args in (["analytics"], ["history-page", "0", "10"], ["append-session"]):
                code, out, _ = run_storage_raw(
                    home, args, {"session_type": "focus", "started_at": now - 60, "ended_at": now, "duration_secs": 60}
                    if args[0] == "append-session" else None
                )
                self.assertNotEqual(code, 0, f"{args} must refuse a symlinked history.db")
                self.assertEqual(json.loads(out)["error"], "storage_unavailable")

    def test_unreadable_usage_db_does_not_block_session_restore(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            now = int(time.time())
            run_storage(
                home,
                ["save-session"],
                {"focus_started_at": now - 120, "task_description": "Still here"},
            )

            data_dir = home / ".focusmust"
            (data_dir / "omarchy-usage.db").symlink_to(home / "usage-elsewhere.db")

            loaded = run_storage(home, ["load"])
            self.assertEqual(loaded["session"]["task_description"], "Still here")
            self.assertIsNone(loaded["errors"]["session"])
            self.assertIsNotNone(loaded["errors"]["usage"])
            self.assertEqual(loaded["analytics"]["app_ranking"]["items"], [])

            # Session writes keep working; only usage commands refuse the unsafe file.
            saved = run_storage(
                home,
                ["save-session"],
                {"focus_started_at": now - 60, "task_description": "Updated"},
            )
            self.assertEqual(saved["session"]["task_description"], "Updated")

            for args, payload in (
                (["app-ranking", "5", "0"], None),
                (["append-usage"], {"session_started_at": now - 60, "entries": [{"app_id": "foot", "seconds": 30}]}),
            ):
                code, out, _ = run_storage_raw(home, args, payload)
                self.assertNotEqual(code, 0, f"{args} must refuse a symlinked usage database")
                self.assertEqual(json.loads(out)["error"], "storage_unavailable")

    def test_unreadable_session_file_is_preserved(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            data_dir = home / ".focusmust"
            data_dir.mkdir(mode=0o700)
            target = home / "session-elsewhere.json"
            target.write_text('{"focus_started_at": 1, "task_description": "Do not lose me"}', encoding="utf-8")
            (data_dir / "omarchy-session.json").symlink_to(target)

            loaded = run_storage(home, ["load"])
            self.assertEqual(loaded["session"], {})
            self.assertIsNotNone(loaded["errors"]["session"])

            # Writing must refuse rather than replace the symlink and orphan the data.
            code, out, _ = run_storage_raw(
                home, ["save-session"], {"focus_started_at": 123, "task_description": "Overwrite"}
            )
            self.assertNotEqual(code, 0, "save-session must not overwrite an unreadable session file")
            self.assertEqual(json.loads(out)["error"], "storage_unavailable")
            self.assertIn("Do not lose me", target.read_text(encoding="utf-8"))

    def test_damaged_session_and_settings_files_are_never_overwritten(self):
        for name, damage in (
            ("omarchy-session.json", "{not json"),
            ("omarchy-session.json", ""),
            ("omarchy-session.json", "[1, 2, 3]"),
        ):
            with tempfile.TemporaryDirectory() as tmp:
                home = Path(tmp)
                data_dir = home / ".focusmust"
                data_dir.mkdir(mode=0o700)
                target = data_dir / name
                target.write_text(damage, encoding="utf-8")

                loaded = run_storage(home, ["load"])
                self.assertEqual(loaded["session"], {}, f"damaged session {damage!r} must not look empty-and-safe")
                self.assertIsNotNone(loaded["errors"]["session"], f"damage {damage!r} must be reported")

                code, out, _ = run_storage_raw(
                    home, ["save-session"], {"focus_started_at": 1, "task_description": "Overwrite"}
                )
                self.assertNotEqual(code, 0, f"save-session must refuse to replace {damage!r}")
                self.assertEqual(json.loads(out)["error"], "storage_unavailable")
                self.assertEqual(target.read_text(encoding="utf-8"), damage, "damaged file must survive")

        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            data_dir = home / ".focusmust"
            data_dir.mkdir(mode=0o700)
            settings = data_dir / "omarchy-settings.json"
            settings.write_text("{broken", encoding="utf-8")

            loaded = run_storage(home, ["load"])
            self.assertIsNotNone(loaded["errors"]["settings"])
            self.assertEqual(loaded["settings"]["default_whitelist"], [])

            code, out, _ = run_storage_raw(
                home, ["save-settings"], {"default_whitelist": ["foot"]}
            )
            self.assertNotEqual(code, 0, "save-settings must refuse to replace a damaged file")
            self.assertEqual(json.loads(out)["error"], "storage_unavailable")
            self.assertEqual(settings.read_text(encoding="utf-8"), "{broken")

        # A healthy file still round-trips, so the guard is not over-eager.
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            run_storage(home, ["save-session"], {"focus_started_at": 10, "task_description": "Fine"})
            again = run_storage(home, ["save-session"], {"focus_started_at": 20, "task_description": "Updated"})
            self.assertEqual(again["session"]["task_description"], "Updated")
            self.assertEqual(run_storage(home, ["load"])["session"]["focus_started_at"], 20)

    def test_no_duplicate_signal_handlers_in_qml(self):
        for qml_name in ("Panel.qml", "Service.qml"):
            src = (PLUGIN_DIR / qml_name).read_text(encoding="utf-8")
            self.assertEqual(
                duplicate_signal_handlers(src),
                [],
                f"{qml_name} declares the same signal handler twice in one object block",
            )

        # The detector must actually catch the failure mode it guards against.
        self.assertEqual(
            duplicate_signal_handlers("Item { onVisibleChanged: {}\n onVisibleChanged: {} }"),
            ["onVisibleChanged"],
        )
        self.assertEqual(
            duplicate_signal_handlers("Item { onVisibleChanged: {} }\nItem { onVisibleChanged: {} }"),
            [],
        )

    def test_all_qml_text_elements_explicitly_set_plaintext(self):
        for qml_name in ("Panel.qml", "Service.qml"):
            src = (PLUGIN_DIR / qml_name).read_text(encoding="utf-8")
            # Match `Text {` blocks and ensure textFormat: Text.PlainText is present
            for match in re.finditer(r"\bText\s*\{", src):
                start = match.end()
                snippet = src[start : start + 260]
                self.assertIn(
                    "textFormat: Text.PlainText",
                    snippet,
                    f"{qml_name} Text block at offset {match.start()} missing textFormat: Text.PlainText",
                )


if __name__ == "__main__":
    unittest.main()
