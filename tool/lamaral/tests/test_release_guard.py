"""Tests for tool/lamaral/release_guard.py and its use in release.sh (implementation review R1, build 09)."""
from __future__ import annotations

import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
LAMARAL = HERE.parent
sys.path.insert(0, str(LAMARAL))

import release_guard  # noqa: E402

# From the build-09 pre-review dry run (release-dry-run.log): the archive was built, the IPA export failed, and
# `flutter build ipa` still exited 0 — an IPA from an earlier build was left in build/ios/ipa.
FAILED_EXPORT = """Xcode archive done.                                         79.5s
✓ Built build/ios/archive/Runner.xcarchive (230.1MB)
Building App Store IPA...                                        1,096ms
Encountered error while creating the IPA:
error: exportArchive No Accounts
error: exportArchive No signing certificate "iOS Distribution" found

Try distributing the app in Xcode:
  open /x/build/ios/archive/Runner.xcarchive
"""
GOOD_BUILD = """Building App Store IPA...                                          49.2s
✓ Built IPA to build/ios/ipa (35.2MB)
To upload to the App Store either:
"""


class IpaFresh(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.ipa = Path(self.dir.name) / "wger.ipa"

    def tearDown(self):
        self.dir.cleanup()

    def test_stale_ipa_after_failed_export_is_refused(self):
        self.ipa.write_bytes(b"old")
        os.utime(self.ipa, (time.time() - 3600, time.time() - 3600))
        reason = release_guard.ipa_fresh(FAILED_EXPORT, self.ipa, time.time() - 60)
        self.assertIsNotNone(reason)
        self.assertIn("No Accounts", reason)
        self.assertIn('No signing certificate "iOS Distribution" found', reason)

    def test_built_line_but_stale_file_is_refused(self):
        self.ipa.write_bytes(b"old")
        start = time.time()
        os.utime(self.ipa, (start - 10, start - 10))
        self.assertIn("stale", release_guard.ipa_fresh(GOOD_BUILD, self.ipa, start))

    def test_built_line_but_missing_file_is_refused(self):
        self.assertIn("missing", release_guard.ipa_fresh(GOOD_BUILD, self.ipa, time.time()))

    def test_fresh_ipa_passes(self):
        start = time.time() - 120
        self.ipa.write_bytes(b"new")
        self.assertIsNone(release_guard.ipa_fresh(GOOD_BUILD, self.ipa, start))

    def test_cli_exit_codes(self):
        log = Path(self.dir.name) / "build.log"
        log.write_text(FAILED_EXPORT)
        self.ipa.write_bytes(b"x")
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "ipa-fresh", str(log), str(self.ipa),
                            str(time.time() - 60)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 1, r.stderr)
        log.write_text(GOOD_BUILD)
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "ipa-fresh", str(log), str(self.ipa),
                            str(time.time() - 60)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


class ExportStarted(unittest.TestCase):
    def test_signing_failure_before_upload_did_not_start(self):
        log = "error: exportArchive No Accounts\nerror: exportArchive No signing certificate \"iOS Distribution\" found\n** EXPORT FAILED **\n"
        self.assertFalse(release_guard.export_started(log))

    def test_unknown_failure_counts_as_started(self):
        self.assertTrue(release_guard.export_started("error: something odd\n** EXPORT FAILED **\n"))
        self.assertTrue(release_guard.export_started(""))

    def test_signing_error_with_upload_activity_counts_as_started(self):
        log = "Uploading package to the App Store...\nerror: exportArchive No signing certificate \"x\" found\n"
        self.assertTrue(release_guard.export_started(log))


class ReleaseScript(unittest.TestCase):
    """release.sh wires the guards in the right places (R1)."""

    @classmethod
    def setUpClass(cls):
        cls.src = (LAMARAL / "release.sh").read_text()

    def pos(self, needle: str) -> int:
        i = self.src.find(needle)
        self.assertGreaterEqual(i, 0, f"release.sh lacks: {needle}")
        return i

    def test_old_outputs_deleted_before_the_build(self):
        rm = self.pos("rm -rf build/ios/ipa build/ios/archive")
        start = self.pos("BUILD_START=$(date +%s)")
        build = self.pos('"$FLUTTER" build ipa --release --build-number="$B" 2>&1 | tee "$BUILD_LOG"')
        self.assertLess(rm, start)
        self.assertLess(start, build)

    def test_fresh_ipa_required_not_just_present(self):
        self.pos('release_guard.py ipa-fresh "$BUILD_LOG" build/ios/ipa/wger.ipa "$BUILD_START"')
        self.assertNotIn("[ -f build/ios/ipa/wger.ipa ] || die", self.src)

    def test_signing_failure_before_upload_removes_the_tag(self):
        keep = self.pos("TAG_KEEP=1 ")
        guard = self.pos('release_guard.py export-started "$UPLOAD_LOG"')
        self.assertLess(keep, guard)
        block = self.src[guard:guard + 400]
        self.assertRegex(block, re.compile(r"TAG_KEEP=0.*\n\s*die ", re.S))


if __name__ == "__main__":
    unittest.main()


class NoAscKey(unittest.TestCase):
    def test_hits_and_clean(self):
        import tempfile
        from release_guard import asc_key_hits
        with tempfile.TemporaryDirectory() as d:
            bad = Path(d) / "bad.sh"
            bad.write_text("xcodebuild -exportArchive -authenticationKeyPath ~/keys/AuthKey_ABC123.p8\n")
            good = Path(d) / "good.sh"
            good.write_text("xcodebuild -exportArchive -allowProvisioningUpdates\n")
            self.assertEqual(len(asc_key_hits([bad])), 1)
            self.assertEqual(asc_key_hits([good]), [])
