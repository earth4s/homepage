from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from tempfile import TemporaryDirectory
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import stable


class StableTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.latest = dict(tag_name="v2.11.0", draft=False, prerelease=False, published_at="2026-12-22")
        self.resolve = patch.object(stable, "api", side_effect=lambda path:
                                    self.latest if path == "releases/latest" else {"sha": "a"*40})
        self.resolve.start()
        self.addCleanup(self.resolve.stop)

    def select(self, mode="check", requested=""):
        result = StringIO()
        with redirect_stdout(result):
            stable.resolve(self.root, mode, requested)
        return result.getvalue()

    def publish(self, tag="v2.9.0"):
        directory = self.root / "stable"
        directory.mkdir()
        (directory / "source-url").write_text(stable.PREFIX + tag)
        (directory / "latest-release").write_text(tag + "-2")

    def test_first_release(self):
        self.assertFalse(self.select())
        self.assertFalse(self.select("dispatch", "v2.11.0"))
        self.assertIn("tag=v2.11.0", self.select("manual"))

    def test_newer_only(self):
        self.publish()
        self.assertIn("sha=" + "a"*40, self.select())
        self.assertFalse(self.select("dispatch", "v2.10.0"))
        self.assertIn("tag=v2.11.0", self.select("dispatch", "v2.11.0"))
        for tag in ("v2.9.0", "v2.8.1"):
            self.latest["tag_name"] = tag
            self.assertFalse(self.select())

    def test_declines_nonstable_and_partial_catalog(self):
        self.publish()
        for key, value in (("draft", True), ("prerelease", True), ("published_at", None),
                           ("tag_name", "v2.12.0-rc1"), ("tag_name", "nightly")):
            with patch.dict(self.latest, {key: value}), self.assertRaises(ValueError):
                self.select("manual")
        (self.root / "stable/source-url").write_text("v2.9.0")
        with self.assertRaises(ValueError):
            self.select()


unittest.main()
