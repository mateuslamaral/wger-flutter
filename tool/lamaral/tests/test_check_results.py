"""Tests for tool/lamaral/check_results.py on a fixture cut from a real `flutter test --file-reporter json:` run
(sync_diagnostics + auth_screen on the patched tree, plus a skipped and a broken scratch test file; paths rewritten
to /ROOT)."""
from __future__ import annotations

import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import check_results  # noqa: E402

FIXTURE = HERE / "fixtures" / "results_sample.json"
ROOT = "/ROOT"
F_SYNC = "test/powersync/sync_diagnostics_test.dart::serverCategory maps the known servers and hides self-hosted URLs"
F_AUTH = "test/features/auth/screens/auth_screen_test.dart::Login mode Login smoke test"
F_LOAD = "test/zz_scratch_broken_test.dart::loading test/zz_scratch_broken_test.dart"
P_AUTH = ("test/features/auth/screens/auth_screen_test.dart::"
          "Login mode Login - custom server URL is used and trailing slash trimmed")


class CheckResults(unittest.TestCase):
    def run_main(self, known: list[str], *extra: str) -> tuple[int, str]:
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as fh:
            fh.write("# comment\n\n" + "\n".join(known) + "\n")
            path = fh.name
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = check_results.main([str(FIXTURE), path, "--root", ROOT, *extra])
        Path(path).unlink()
        return rc, buf.getvalue()

    def test_equal_sets_ok(self):
        rc, out = self.run_main([F_SYNC, F_AUTH, F_LOAD])
        self.assertEqual(rc, 0, out)
        self.assertIn("passed 3  failed 3  skipped 1", out)
        self.assertIn("known-failures OK (3)", out)

    def test_unexpected_failure(self):
        rc, out = self.run_main([F_SYNC, F_LOAD])
        self.assertEqual(rc, 1)
        self.assertIn("UNEXPECTED", out)
        self.assertIn(F_AUTH, out)

    def test_stale_entry(self):
        rc, out = self.run_main([F_SYNC, F_AUTH, F_LOAD, P_AUTH])
        self.assertEqual(rc, 1)
        self.assertIn("STALE", out)
        self.assertIn(P_AUTH, out)

    def test_load_error_counts_as_failure(self):
        failing, *_ = check_results.load_results(FIXTURE, Path(ROOT))
        self.assertIn(F_LOAD, failing)

    def test_hidden_and_skipped_ignored(self):
        failing, passed, failed, skipped = check_results.load_results(FIXTURE, Path(ROOT))
        self.assertEqual(skipped, 1)
        self.assertFalse(any("scratch skipped" in f for f in failing))
        self.assertFalse(any("sync_diagnostics_test.dart::loading" in f for f in failing))  # hidden loader event

    def test_name_used_as_is(self):
        failing, *_ = check_results.load_results(FIXTURE, Path(ROOT))
        self.assertIn(F_AUTH, failing)
        self.assertFalse(any("Login mode Login mode" in f for f in failing))

    def test_min_passed_floor(self):
        rc, out = self.run_main([F_SYNC, F_AUTH, F_LOAD], "--min-passed", "4")
        self.assertEqual(rc, 1)
        self.assertIn("PASS FLOOR", out)


if __name__ == "__main__":
    unittest.main()
