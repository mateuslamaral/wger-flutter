"""Tests for tool/lamaral/manifest.py (drift guard, B2)."""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import manifest  # noqa: E402


class Manifest(unittest.TestCase):
    def test_files_cover_shell_icons_targets_and_generated(self):
        files = manifest.files()
        for must in ("ios/Runner.xcodeproj/project.pbxproj", "ios/Runner/Info.plist", "ios/fastlane/Appfile",
                     "ios/Runner/Assets.xcassets/AppIcon.appiconset/1024.png", "lib/lamaral/feature_roster.dart",
                     "tool/lamaral/.arb_applied", "lib/main.dart"):
            self.assertIn(must, files)
        self.assertEqual(files, sorted(files))

    def test_drift_lists_changed_added_and_removed(self):
        saved = {"a": "1", "b": "2", "c": "3"}
        now = {"a": "1", "b": "X", "d": "4"}
        self.assertEqual(manifest.drift(saved, now), ["b", "c", "d"])
        self.assertEqual(manifest.drift(saved, dict(saved)), [])

    def test_hash_file_round_trip(self):
        with tempfile.NamedTemporaryFile("w", suffix=".sha256", delete=False) as fh:
            fh.write("abc  ios/a b.png\n-  missing.txt\n\n")
            path = Path(fh.name)
        try:
            self.assertEqual(manifest.read_hash_file(path), {"ios/a b.png": "abc", "missing.txt": "-"})
        finally:
            path.unlink()


if __name__ == "__main__":
    unittest.main()
