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
