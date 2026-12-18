import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class WorkspaceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.project = self.home / "My #1 project"
        self.project.mkdir()

    def run_command(self, action="list", **data):
        result = subprocess.check_output(
            ["python3", Path(__file__).resolve().parents[1] / "plugin/workspaces.py",
             action, json.dumps(data)],
            env={**os.environ, "XDG_CONFIG_HOME": str(self.home)})
        return json.loads(result)

    def test_add_and_restart(self):
        selected = self.run_command("add", path=str(self.project))["selected"]
        self.assertEqual(selected["name"], "My #1 project")
        self.assertEqual(selected["favicon"], "")
        self.assertEqual(self.run_command()["entries"], [selected])
        self.assertEqual(self.run_command("add", path=str(self.project))["selected"], selected)

    def test_file_icon_survives_folder_changes_and_clears_on_auto(self):
        image = self.home / "Logo #1.png"
        image.touch()
        entry = self.run_command("add", path=str(self.project))["selected"]
        entry["iconFile"] = image.as_uri()
        self.run_command("save", **entry)
        self.assertEqual(self.run_command()["entries"][0]["iconFile"], image.as_uri())
        other = self.home / "renamed"
        self.project.rename(other)
        entry["path"] = str(other)
        self.assertEqual(self.run_command("save", **entry)["selected"]["iconFile"], image.as_uri())
        for invalid in ["https://example.org/logo.png", other.as_uri(), (other / "missing.png").as_uri()]:
            self.assertIn("error", self.run_command("save", **dict(entry, iconFile=invalid)))
        self.assertEqual(self.run_command()["entries"][0]["iconFile"], image.as_uri())
        self.assertNotIn("iconFile", self.run_command("save", **dict(entry, iconFile=""))["selected"])
        self.assertTrue(image.exists())

    def test_edit_move_missing_and_remove_leave_files_alone(self):
        sentinel = self.project / "keep"
        sentinel.write_text("original")
        entry = self.run_command("add", path=str(self.project))["selected"]
        other = self.home / "other"
        other.mkdir()
        favicon = other / "favicon.png"
        favicon.touch()
        edited = dict(entry, name="Custom", path=str(other), icon="★", colour="gold")
        preview = self.run_command("preview", path=str(other))["selected"]
        self.assertEqual(preview["favicon"], favicon.as_uri())
        self.assertEqual(self.run_command()["entries"], [entry])
        saved = self.run_command("save", **edited)["selected"]
        self.assertEqual(saved["id"], entry["id"])
        self.assertEqual(saved["icon"], "★")
        self.assertEqual(saved["colour"], "gold")
        self.assertEqual(saved["name"], "Custom")
        edited["icon"] = ""
        self.assertEqual(self.run_command("save", **edited)["selected"]["favicon"], favicon.as_uri())
        other.rename(self.home / "moved")
        self.assertFalse(self.run_command()["entries"][0]["available"])
        self.assertEqual(self.run_command("remove", id=entry["id"])["entries"], [])
        self.assertEqual(sentinel.read_text(), "original")
        self.assertTrue((self.home / "moved/favicon.png").exists())

    def test_check_path_reports_availability_without_mutating_registry(self):
        existing = self.run_command("list", checkPath=str(self.project))
        self.assertEqual(existing["checkPath"], str(self.project))
        self.assertTrue(existing["checkPathAvailable"])
        self.assertEqual(existing["entries"], [])
        missing_path = str(self.home / "does-not-exist") + "/"
        missing = self.run_command("list", checkPath=missing_path)
        self.assertEqual(missing["checkPath"], missing_path)
        self.assertFalse(missing["checkPathAvailable"])
        self.assertEqual(missing["entries"], [])

    def test_add_rejects_path_that_launch_would_trim(self):
        for suffix in (" ", "\ufeff"):
            with self.subTest(suffix=suffix):
                sibling = self.home / (self.project.name + suffix)
                sibling.mkdir()
                self.assertIn("error", self.run_command("add", path=str(sibling)))
        self.assertEqual(self.run_command()["entries"], [])

    def test_model_preference_overrides_persist_revert_and_survive_rename_and_move(self):
        ws_a = self.run_command("add", path=str(self.project))["selected"]
        other_dir = self.home / "ws-b"
        other_dir.mkdir()
        ws_b = self.run_command("add", path=str(other_dir))["selected"]

        # AC1: Default each preference to Use global (None / "")
        self.assertIsNone(ws_a["favouriteModelsOverride"])
        self.assertEqual(ws_a["thinkingLevelOverride"], "")
        self.assertIsNone(ws_b["favouriteModelsOverride"])
        self.assertEqual(ws_b["thinkingLevelOverride"], "")

        # Override favourites and thinking independently on ws_a
        favs = [
            {"instanceId": "codex:main", "model": "gpt-5.4"},
            {"instanceId": "codex:main", "model": "gpt-5.4"},  # duplicate deduped
            {"instanceId": "claude:work", "model": "claude-sonnet-4-6"},
        ]
        saved_a = self.run_command(
            "save",
            **dict(ws_a, favouriteModelsOverride=favs, thinkingLevelOverride=" high "),
        )["selected"]
        self.assertEqual(
            saved_a["favouriteModelsOverride"],
            [
                {"instanceId": "codex:main", "model": "gpt-5.4"},
                {"instanceId": "claude:work", "model": "claude-sonnet-4-6"},
            ],
        )
        self.assertEqual(saved_a["thinkingLevelOverride"], "high")

        # Verify persistence across fresh read and non-interference with ws_b
        reloaded = {e["id"]: e for e in self.run_command()["entries"]}
        self.assertEqual(reloaded[ws_a["id"]]["favouriteModelsOverride"], saved_a["favouriteModelsOverride"])
        self.assertEqual(reloaded[ws_a["id"]]["thinkingLevelOverride"], "high")
        self.assertIsNone(reloaded[ws_b["id"]]["favouriteModelsOverride"])
        self.assertEqual(reloaded[ws_b["id"]]["thinkingLevelOverride"], "")

        # AC3: Retain overrides through display name and folder changes (even when omitted in save payload)
        moved_dir = self.home / "ws-a-moved"
        moved_dir.mkdir()
        minimal_edit = {
            "id": ws_a["id"],
            "name": "Renamed Project",
            "path": str(moved_dir),
            "icon": "",
            "colour": "accent",
        }
        after_move = self.run_command("save", **minimal_edit)["selected"]
        self.assertEqual(after_move["name"], "Renamed Project")
        self.assertEqual(after_move["path"], str(moved_dir))
        self.assertEqual(after_move["favouriteModelsOverride"], saved_a["favouriteModelsOverride"])
        self.assertEqual(after_move["thinkingLevelOverride"], "high")

        # set-favourites updates only favourites without touching thinkingLevelOverride
        after_fav = self.run_command(
            "set-favourites",
            id=ws_a["id"],
            favouriteModelsOverride=[{"instanceId": "codex:main", "model": "gpt-5.3-codex"}],
        )["selected"]
        self.assertEqual(after_fav["favouriteModelsOverride"], [{"instanceId": "codex:main", "model": "gpt-5.3-codex"}])
        self.assertEqual(after_fav["thinkingLevelOverride"], "high")

        # AC2: Revert thinking to Use global while keeping favourites override
        after_revert_thinking = self.run_command(
            "save",
            **dict(after_fav, thinkingLevelOverride=""),
        )["selected"]
        self.assertEqual(after_revert_thinking["thinkingLevelOverride"], "")
        self.assertEqual(after_revert_thinking["favouriteModelsOverride"], [{"instanceId": "codex:main", "model": "gpt-5.3-codex"}])

        # Revert favourites to Use global (None)
        after_revert_favs = self.run_command(
            "save",
            **dict(after_revert_thinking, favouriteModelsOverride=None),
        )["selected"]
        self.assertIsNone(after_revert_favs["favouriteModelsOverride"])
        self.assertEqual(after_revert_favs["thinkingLevelOverride"], "")
