"""Tests for unattended Freya releases (plan: unattended-signing-plan.md v2): the local signing folder (signing.py
check-dir, signing.sh's folder source, signing-fill.sh), release.conf and build numbers (unattended.py), the screen
state for the log (release_guard.py), the App Store Connect follow-up (asc_status.py), the certificate helper
(signing-cert.sh) and release.sh's early refusals. Fake secrets only; nothing here needs macOS or the network."""
from __future__ import annotations

import base64
import hashlib
import platform
import http.server
import json
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
LAMARAL = HERE.parent
ROOT = LAMARAL.parent.parent
sys.path.insert(0, str(LAMARAL))

import asc_status  # noqa: E402
import signing  # noqa: E402
import unattended  # noqa: E402

BUNDLES = ["org.lamaral.wger", "org.lamaral.wger.rest", "org.lamaral.wger.watchkitapp",
           "org.lamaral.wger.watchkitapp.widgets"]
UID = os.getuid()
DARWIN = platform.system() == "Darwin"
SCRIPT_OPENSSL = "/usr/bin/openssl" if DARWIN else "openssl"   # as signing-cert.sh


def fill(folder: Path, fields=None) -> None:
    """A signing folder with fake contents, modes as signing-fill.sh leaves them."""
    folder.mkdir(mode=0o700)
    os.chmod(folder, 0o700)
    if DARWIN:      # signing.sh requires the Time Machine exclusion on macOS, as signing-fill.sh sets it
        subprocess.run(["tmutil", "addexclusion", str(folder)], check=True, capture_output=True)
    for f in fields or signing.dir_fields(BUNDLES):
        p = folder / f
        p.write_text(f"fake-{f}")
        os.chmod(p, 0o600)


COMMIT = "0123456789abcdef0123456789abcdef01234567"


def review_text(for_commit: str, **change) -> str:
    """A complete review record (roles only, as on the public fork); change={key: value or None to leave it out}."""
    rec = {"commit": for_commit, "author": "coding session"}
    for area, ok in unattended.REVIEW_AREAS.items():
        rec.update({area: ok, f"{area}.by": "independent reviewer", f"{area}.note": f"{area} checked, no findings"})
    rec["security.by"] = "security reviewer"
    rec.update(change)
    return "".join(f"{k}={v}\n" for k, v in rec.items() if v is not None)


def write_review(folder: Path, for_commit: str, mode=0o600, **change) -> Path:
    folder.mkdir(exist_ok=True)
    p = folder / f"{for_commit}.review"
    p.write_text(review_text(for_commit, **change))
    os.chmod(p, mode)
    return p


def tree_hash(folder: Path) -> dict:
    return {p.name: (hashlib.sha256(p.read_bytes()).hexdigest(), stat.S_IMODE(p.lstat().st_mode))
            for p in sorted(folder.iterdir())}


class Tmp(unittest.TestCase):
    def setUp(self):
        self.t = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.t, True)


class CheckDir(Tmp):
    def problems(self, folder):
        return signing.check_dir(folder, BUNDLES, UID)

    def test_good(self):
        fill(self.t / "s")
        (self.t / "s" / ".DS_Store").write_text("finder")
        self.assertEqual(self.problems(self.t / "s"), [])

    def test_ten_fields(self):
        self.assertEqual(len(signing.dir_fields(BUNDLES)), 10)

    def test_missing_folder_and_relative(self):
        self.assertIn("does not exist", self.problems(self.t / "nope")[0])
        self.assertIn("not an absolute path", signing.check_dir(Path("rel"), BUNDLES, UID)[0])

    def test_folder_mode(self):
        fill(self.t / "s")
        os.chmod(self.t / "s", 0o755)
        self.assertTrue(any("expected 700" in p for p in self.problems(self.t / "s")))

    def test_file_mode_empty_missing_extra(self):
        fill(self.t / "s")
        os.chmod(self.t / "s" / "AuthKey.p8", 0o644)
        (self.t / "s" / "asc-key-id").write_text("")
        (self.t / "s" / "p12-password").unlink()
        (self.t / "s" / "notes.txt").write_text("x")
        got = "\n".join(self.problems(self.t / "s"))
        for want in ("AuthKey.p8 has mode 644", "asc-key-id is empty", "missing field: p12-password",
                     "unexpected entry: notes.txt"):
            self.assertIn(want, got)

    def test_symlinks(self):
        fill(self.t / "real")
        (self.t / "link").symlink_to(self.t / "real")
        self.assertIn("not a real folder", self.problems(self.t / "link")[0])
        fill(self.t / "s")
        (self.t / "s" / "AuthKey.p8").unlink()
        (self.t / "s" / "AuthKey.p8").symlink_to(self.t / "real" / "AuthKey.p8")
        self.assertTrue(any("AuthKey.p8 is not a regular file" in p for p in self.problems(self.t / "s")))

    def test_check_path(self):
        for bad in ("rel/x", "/a/../b", "/Users/m/Library/Mobile Documents/x"):
            with self.subTest(bad=bad):
                self.assertTrue(signing.path_problems(Path(bad)))
        self.assertEqual(signing.path_problems(Path("/Users/m/Library/Application Support/Freya/release-signing")), [])

    def test_synced_folders(self):
        for p in ("/Users/m/Library/Mobile Documents/com~apple~CloudDocs/s",
                  "/Users/m/Library/CloudStorage/GoogleDrive-x/My Drive/s"):
            self.assertIn("synced folder", signing.check_dir(Path(p), BUNDLES, UID)[0])


class Conf(Tmp):
    def conf(self, text, mode=0o600):
        p = self.t / "release.conf"
        p.write_text(text)
        os.chmod(p, mode)
        return p

    def test_good(self):
        got = unattended.read_conf(self.conf("# x\nFREYA_SIGNING=key\n\nFREYA_SIGNING_DIR=/a/b c/s\n"
                                             "FREYA_TESTFLIGHT_GROUP=Freya testers\n"), UID)
        self.assertEqual(got, {"FREYA_SIGNING": "key", "FREYA_SIGNING_DIR": "/a/b c/s",
                               "FREYA_TESTFLIGHT_GROUP": "Freya testers"})

    def test_refusals(self):
        cases = {
            "FREYA_SIGNING=key\n": "missing FREYA_SIGNING_DIR",
            "FREYA_SIGNING=account\nFREYA_SIGNING_DIR=/a\n": "must be key",
            "FREYA_SIGNING=key\nFREYA_SIGNING_DIR=rel\n": "absolute path",
            "FREYA_SIGNING=key\nFREYA_SIGNING_DIR=/a/../b\n": "absolute path",
            "FREYA_SIGNING=key\nFREYA_SIGNING_DIR=/a\nFREYA_SIGNING_OP_ITEM=op://v/i\n": "unknown key",
            'FREYA_SIGNING=key\nFREYA_SIGNING_DIR="/a"\n': "without quotes",
            "FREYA_SIGNING=key\nFREYA_SIGNING_DIR=$(touch /tmp/x)\n": "without quotes",
            "FREYA_SIGNING=key\nFREYA_SIGNING=key\nFREYA_SIGNING_DIR=/a\n": "twice",
            "export FREYA_SIGNING=key\n": "KEY=value",
        }
        for text, want in cases.items():
            with self.subTest(text=text), self.assertRaises(unattended.ConfError) as e:
                unattended.read_conf(self.conf(text), UID)
            self.assertIn(want, str(e.exception))

    def test_file_mode_and_symlink(self):
        with self.assertRaisesRegex(unattended.ConfError, "expected 600"):
            unattended.read_conf(self.conf("FREYA_SIGNING=key\nFREYA_SIGNING_DIR=/a\n", 0o644), UID)
        link = self.t / "l.conf"
        link.symlink_to(self.conf("FREYA_SIGNING=key\nFREYA_SIGNING_DIR=/a\n"))
        with self.assertRaisesRegex(unattended.ConfError, "not a regular file"):
            unattended.read_conf(link, UID)


class BuildNumber(unittest.TestCase):
    def test_next(self):
        nb = unattended.next_build
        self.assertEqual(nb("20261230", []), "2026123001")
        self.assertEqual(nb("20261230", ["2026122901", "2026122902"]), "2026123001")
        self.assertEqual(nb("20261230", ["2026123001", "2026123003", "junk"]), "2026123004")
        with self.assertRaisesRegex(ValueError, "clock"):
            nb("20261230", ["2026123101"])
        with self.assertRaisesRegex(ValueError, "no build number left"):
            nb("20261230", ["2026123099"])


class Review(Tmp):
    """The review record a real unattended release needs (unattended.py review)."""

    def problems(self, commit=COMMIT, checkout=None):
        return "\n".join(unattended.check_review(self.t / "reviews", commit, UID, checkout)[0])

    def test_complete_record_passes(self):
        write_review(self.t / "reviews", COMMIT)
        problems, summary = unattended.check_review(self.t / "reviews", COMMIT, UID)
        self.assertEqual(problems, [])
        self.assertIn("review record OK for 01234567", summary)
        self.assertIn("independent reviewer, security reviewer", summary)

    def test_missing(self):
        self.assertIn("does not exist", self.problems())

    def test_incomplete(self):
        for key in ("goals", "requirements.by", "ui.note", "usability", "security", "security.by", "author", "commit"):
            with self.subTest(key=key):
                write_review(self.t / "reviews", COMMIT, **{key: None})
                self.assertIn("missing", self.problems())

    def test_failed_or_pending(self):
        for key, value in (("goals", "partly"), ("requirements", "not met"), ("ui", "failed"),
                           ("usability", "pending"), ("security", "Passed")):
            with self.subTest(key=key, value=value):
                write_review(self.t / "reviews", COMMIT, **{key: value})
                self.assertIn(f"{key} is '{value}'", self.problems())

    def test_reviewer_is_the_author(self):
        for by in ("coding session", "Coding-Session", "CODING SESSION"):
            with self.subTest(by=by):
                write_review(self.t / "reviews", COMMIT, **{"ui.by": by})
                self.assertIn("ui was reviewed by the author", self.problems())

    def test_another_commit(self):
        other = "f" * 40
        write_review(self.t / "reviews", COMMIT, commit=other)          # right file name, wrong commit inside
        self.assertIn("for another commit", self.problems())
        write_review(self.t / "reviews", other)                         # a record only for another commit
        self.assertIn("does not exist", self.problems("e" * 40))
        self.assertIn("not a full commit hash", self.problems(COMMIT[:8]))

    def test_file_rules(self):
        write_review(self.t / "reviews", COMMIT, mode=0o644)
        self.assertIn("expected 600", self.problems())
        real = write_review(self.t / "elsewhere", COMMIT)
        (self.t / "reviews" / f"{COMMIT}.review").unlink()
        (self.t / "reviews" / f"{COMMIT}.review").symlink_to(real)
        self.assertIn("not a regular file", self.problems())
        write_review(self.t / "reviews2", COMMIT, **{"x.note": "y"})
        self.assertIn("unknown key", "\n".join(unattended.check_review(self.t / "reviews2", COMMIT, UID)[0]))

    def test_inside_the_checkout_refused(self):
        write_review(self.t / "reviews", COMMIT)
        self.assertIn("inside the checkout", self.problems(checkout=self.t))
        self.assertEqual(self.problems(checkout=self.t / "repo"), "")

    def test_cli(self):
        write_review(self.t / "reviews", COMMIT, ui="failed")
        r = subprocess.run([sys.executable, str(LAMARAL / "unattended.py"), "review", str(self.t / "reviews"), COMMIT],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 1)
        self.assertIn("ui is 'failed'", r.stderr)
        write_review(self.t / "reviews", COMMIT)
        r = subprocess.run([sys.executable, str(LAMARAL / "unattended.py"), "review", str(self.t / "reviews"), COMMIT],
                           capture_output=True, text=True)
        self.assertEqual((r.returncode, r.stderr), (0, ""))


class PowerLid(unittest.TestCase):
    def test_power(self):
        self.assertTrue(unattended.on_ac("Now drawing from 'AC Power'\n -InternalBattery-0 (id=1) 100%; charged;"))
        self.assertFalse(unattended.on_ac("Now drawing from 'Battery Power'\n"))
        self.assertFalse(unattended.on_ac(""))

    def test_lid(self):
        self.assertTrue(unattended.lid_closed('  "AppleClamshellState" = Yes\n'))
        self.assertFalse(unattended.lid_closed('  "AppleClamshellState" = No\n'))
        self.assertFalse(unattended.lid_closed(""))      # a desktop Mac has no lid


class ScreenState(Tmp):
    def state(self, users):
        p = self.t / "ioreg.plist"
        p.write_bytes(plistlib.dumps({"IOConsoleUsers": users}))
        return subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "screen-state", "--ioreg-file",
                               str(p)], capture_output=True, text=True, check=True).stdout.strip()

    def test_states(self):
        self.assertEqual(self.state([{"kCGSSessionOnConsoleKey": True, "CGSSessionScreenIsLocked": True}]), "locked")
        self.assertEqual(self.state([{"kCGSSessionOnConsoleKey": True}]), "unlocked")
        self.assertEqual(self.state([]), "unknown")


def bash(script: str, env: dict | None = None, check=False) -> subprocess.CompletedProcess:
    e = {k: v for k, v in os.environ.items() if not k.startswith("FREYA_")}
    e.update(env or {})
    return subprocess.run(["bash", "-c", script], cwd=ROOT, env=e, capture_output=True, text=True, check=check)


class SigningShFolder(Tmp):
    """signing.sh's folder source on Linux: the parts before the macOS keychain."""

    def test_copy_only(self):
        fill(self.t / "s")
        before = tree_hash(self.t / "s")
        out = self.t / "work"
        out.mkdir()
        r = bash('. tool/lamaral/signing.sh; signing_source_check; echo "src=$SIGN_SOURCE"; '
                 'signing_file AuthKey.p8 "$OUT/k"; cat "$OUT/k"; echo; '
                 'signing_value asc-key-id; echo; signing_unattended_ok && echo unattended-ok',
                 {"FREYA_SIGNING_DIR": str(self.t / "s"), "OUT": str(out)})
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.split(), ["src=dir", "fake-AuthKey.p8", "fake-asc-key-id", "unattended-ok"])
        self.assertEqual(stat.S_IMODE((out / "k").stat().st_mode), 0o600)
        self.assertEqual(tree_hash(self.t / "s"), before)

    def test_failed_read_leaves_folder(self):
        fill(self.t / "s")
        before = tree_hash(self.t / "s")
        r = bash('. tool/lamaral/signing.sh; SIGN_SOURCE=dir; w=$(mktemp -d); signing_file nope "$w/x"',
                 {"FREYA_SIGNING_DIR": str(self.t / "s")})
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("missing from the signing folder", r.stderr)
        self.assertEqual(tree_hash(self.t / "s"), before)

    def test_refusals(self):
        fill(self.t / "s")
        both = bash(". tool/lamaral/signing.sh; signing_source_check",
                    {"FREYA_SIGNING_DIR": str(self.t / "s"), "FREYA_SIGNING_OP_ITEM": "op://v/i"})
        self.assertIn("not both", both.stderr)
        os.chmod(self.t / "s", 0o755)
        bad = bash(". tool/lamaral/signing.sh; signing_source_check", {"FREYA_SIGNING_DIR": str(self.t / "s")})
        self.assertNotEqual(bad.returncode, 0)
        self.assertIn("expected 700", bad.stderr)

    def test_needs_screen_three_cases(self):
        fill(self.t / "s")
        q = '. tool/lamaral/signing.sh; if signing_needs_screen "$M"; then echo screen; else echo none; fi'
        self.assertEqual(bash(q, {"M": "account"}).stdout.strip(), "screen")
        self.assertEqual(bash(q, {"M": "account", "FREYA_SIGNING_DIR": str(self.t / "s")}).stdout.strip(), "screen")
        self.assertEqual(bash(q, {"M": "key", "FREYA_SIGNING_OP_ITEM": "op://v/i"}).stdout.strip(), "screen")
        self.assertEqual(bash(q, {"M": "key", "FREYA_SIGNING_DIR": str(self.t / "s")}).stdout.strip(), "none")

    def test_days_limit_60(self):
        r = bash('. tool/lamaral/signing.sh; echo "$SIGN_RENEW_DAYS"; for d in 59 60 400; do '
                 'signing_days_ok $d && echo ok || echo renew; done')
        self.assertEqual(r.stdout.split(), ["60", "renew", "ok", "ok"])

    def test_purge_stale_work(self):
        tmp = self.t / "tmp"
        tmp.mkdir()
        dead, live, young, other = (tmp / f"freya-sign.{n}" for n in ("dead", "live", "young", "x"))
        for d in (dead, live, young):
            d.mkdir()
            (d / "AuthKey.p8").write_text("fake")
        (dead / "owner.pid").write_text("999999\n")                 # no such process
        (live / "owner.pid").write_text(f"{os.getpid()}\n")          # this test: alive
        (tmp / "freya-sign.file").write_text("not a folder")
        r = bash('. tool/lamaral/signing.sh; signing_purge_stale_work', {"TMPDIR": str(tmp)})
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(dead.exists())
        self.assertTrue(live.exists() and young.exists() and not other.exists())
        old = time.time() - 3600
        os.utime(young, (old, old))                                    # an hour old, never got an owner
        bash('. tool/lamaral/signing.sh; signing_purge_stale_work', {"TMPDIR": str(tmp)})
        self.assertFalse(young.exists())
        self.assertTrue(live.exists())

    def test_purge_keeps_a_running_runs_keychain(self):
        """signing_purge_stale: the keychain of a run still going stays on the search list and is not deleted."""
        tmp = self.t / "tmp"
        live, dead = tmp / "freya-sign.live", tmp / "freya-sign.dead"
        for d in (live, dead):
            d.mkdir(parents=True)
        (live / "owner.pid").write_text(f"{os.getpid()}\n")
        (dead / "owner.pid").write_text("999999\n")
        (self.t / "bin").mkdir()
        log = self.t / "security.log"
        sec = self.t / "bin" / "security"
        sec.write_text("#!/usr/bin/env bash\n"
                       f'echo "$*" >>"{log}"\n'
                       'if [ "$*" = "list-keychains -d user" ]; then\n'
                       f'  printf \'    "%s"\\n\' /Users/m/Library/Keychains/login.keychain-db '
                       f'"{live}/freya-release.keychain-db" "{dead}/freya-release.keychain-db"\n'
                       "fi\n")
        sec.chmod(0o755)
        r = bash('. tool/lamaral/signing.sh; signing_purge_stale', {"PATH": f"{self.t / 'bin'}:{os.environ['PATH']}"})
        self.assertEqual(r.returncode, 0, r.stderr)
        calls = log.read_text().splitlines()
        self.assertIn(f"delete-keychain {dead}/freya-release.keychain-db", calls)
        self.assertFalse([c for c in calls if c.startswith("delete-keychain") and str(live) in c])
        reset = [c for c in calls if c.startswith("list-keychains -d user -s")]
        self.assertEqual(len(reset), 1)
        self.assertIn(f"{live}/freya-release.keychain-db", reset[0])
        self.assertNotIn(str(dead), reset[0])

    def test_op_mode_unchanged(self):
        r = bash('. tool/lamaral/signing.sh; signing_unattended_ok || echo needs-someone; '
                 'PATH=/nonexistent:$PATH signing_source_check', {"FREYA_SIGNING_OP_ITEM": "op://v/i",
                                                                  "PATH": "/usr/bin:/bin"})
        self.assertIn("needs-someone", r.stdout)
        self.assertIn("(op) is not installed", r.stderr)     # still the 1Password route, unchanged


FAKE_OP = r'''#!/usr/bin/env bash
# fake 1Password CLI: op read [--force] [--file-mode m] [--out-file f] op://v/i/<field>; FAKE_OP_TAG varies contents
out='' mode=0644 ref=''
while [ $# -gt 0 ]; do
  case "$1" in read|--force) ;; --file-mode) mode=$2; shift ;; --out-file) out=$2; shift ;; op://*) ref=$1 ;; esac
  shift
done
field=${ref##*/}
[ -z "${OP_LOG:-}" ] || echo "$field" >>"$OP_LOG"
[ "${FAKE_OP_FAIL:-}" != "$field" ] || exit 1
if [ -n "$out" ]; then printf 'fake-%s%s' "$field" "${FAKE_OP_TAG:-}" >"$out"; chmod "$mode" "$out"
else printf 'fake-%s%s' "$field" "${FAKE_OP_TAG:-}"; fi
'''


class Fill(Tmp):
    def setUp(self):
        super().setUp()
        (self.t / "bin").mkdir()
        op = self.t / "bin" / "op"
        op.write_text(FAKE_OP)
        op.chmod(0o755)
        self.target = self.t / "home" / "Freya" / "release-signing"

    def run_fill(self, *args, prove="true", **env):
        e = {"PATH": f"{self.t / 'bin'}:{os.environ['PATH']}", "FREYA_SIGNING_OP_ITEM": "op://Claude/Freya",
             "FREYA_FILL_PROVE": prove, "OP_LOG": str(self.t / "op.log"), **env}
        return subprocess.run(["bash", "tool/lamaral/signing-fill.sh", *args], cwd=ROOT, capture_output=True,
                              text=True, env={**{k: v for k, v in os.environ.items() if not k.startswith("FREYA_")},
                                              **e})

    def test_fill_then_refill_non_empty(self):
        r = self.run_fill(str(self.target))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(signing.check_dir(self.target, BUNDLES, UID), [])
        self.assertEqual((self.target / "asc-key-id").read_text(), "fake-asc-key-id")
        self.assertEqual(stat.S_IMODE(self.target.parent.stat().st_mode), 0o700)
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")          # the folder has files: still swapped
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.target / "asc-key-id").read_text(), "fake-asc-key-id-v2")
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_failed_proof_keeps_old(self):
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        before = tree_hash(self.target)
        r = self.run_fill(str(self.target), prove="false", FAKE_OP_TAG="-v2")
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(tree_hash(self.target), before)
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_proof_after_move_fails_puts_old_back(self):
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        before = tree_hash(self.target)
        # the proof passes for the .new folder and fails for the moved one
        r = self.run_fill(str(self.target), prove='case "$FREYA_SIGNING_DIR" in *.new) true ;; *) false ;; esac',
                          FAKE_OP_TAG="-v2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("old folder is back", r.stderr)
        self.assertEqual(tree_hash(self.target), before)
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_failed_read_changes_nothing(self):
        r = self.run_fill(str(self.target), FAKE_OP_FAIL="distribution.p12")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("could not read 'distribution.p12'", r.stderr)
        self.assertFalse(self.target.exists())
        self.assertFalse(Path(str(self.target) + ".new").exists())

    def test_interrupted_old_refused(self):
        Path(str(self.target) + ".old").mkdir(parents=True)
        r = self.run_fill(str(self.target))
        self.assertIn("stopped mid-swap", r.stderr)
        self.assertNotEqual(r.returncode, 0)

    def wrap(self, tool: str, body: str) -> None:
        """A stand-in for mv or rm on PATH that misbehaves in one case and runs the real tool otherwise."""
        real = shutil.which(tool)
        w = self.t / "bin" / tool
        w.write_text(f"#!/usr/bin/env bash\n{body}\nexec {real} \"$@\"\n")
        w.chmod(0o755)

    def test_failed_move_aside_keeps_good_folder(self):
        """Reviewer's case 1: moving the old folder aside fails. It must stay exactly as it was."""
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        before = tree_hash(self.target)
        self.wrap("mv", 'case "${@: -1}" in *.old) echo "mv: refused (test)" >&2; exit 1 ;; esac')
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("untouched", r.stderr)
        self.assertEqual(tree_hash(self.target), before)
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_stop_while_deleting_old_keeps_new(self):
        """Reviewer's case 2: the run is stopped while the old folder is being deleted. The new folder stays."""
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        # only when there is an old folder to delete (the start of a run also clears a leftover .trash)
        self.wrap("rm", 'case "$*" in *.trash*) [ ! -e "${@: -1}" ] || { kill -TERM "$PPID"; exit 1; } ;; esac')
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("it stays", r.stderr)
        self.assertEqual((self.target / "asc-key-id").read_text(), "fake-asc-key-id-v2")
        self.assertEqual(signing.check_dir(self.target, BUNDLES, UID), [])
        trash = Path(str(self.target) + ".trash")
        self.assertTrue(trash.exists())
        (self.t / "bin" / "rm").unlink()
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v3")          # the next run clears it and fills again
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(trash.exists())
        self.assertEqual((self.target / "asc-key-id").read_text(), "fake-asc-key-id-v3")

    def stop_on_mv(self, pattern: str, when: str, sig: str = "TERM") -> None:
        """A stand-in mv that sends the fill a stop signal right before or right after the move matching pattern."""
        real = shutil.which("mv")
        run = f'{real} "$@" || exit $?'
        stop = f'kill -{sig} "$PPID"; sleep 1'
        body = (f'case "$*" in {pattern}) ' + (f"{stop}; exit 1" if when == "before" else f"{run}; {stop}; exit 0")
                + " ;; esac")
        self.wrap("mv", body)

    def test_stop_right_after_each_rename(self):
        """Reviewer's round-2 cases: a stop signal right after a rename, before any flag could follow it. What is
        undone is read from the folders on disk: the old folder comes back, never nested, never left at .old."""
        cases = (('*release-signing\\ *release-signing.old', "after", "aside"),      # old moved to .old
                 ('*release-signing.new\\ *', "after", "placed"),                     # new moved into place
                 ('*release-signing.trash', "before", "commit"))                     # just before the commit
        for pattern, when, name in cases:
            with self.subTest(name):
                shutil.rmtree(self.target.parent, ignore_errors=True)
                (self.t / "bin" / "mv").unlink(missing_ok=True)
                self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
                before = tree_hash(self.target)
                self.stop_on_mv(pattern, when)
                r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")
                self.assertNotEqual(r.returncode, 0)
                self.assertIn("the old folder is back in place", r.stderr)
                self.assertEqual(tree_hash(self.target), before)
                self.assertEqual(signing.check_dir(self.target, BUNDLES, UID), [])
                self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_hangup_after_moving_new_in_puts_old_back(self):
        """The terminal or session closing (SIGHUP) is a stop like any other: the old folder comes back."""
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        before = tree_hash(self.target)
        self.stop_on_mv('*release-signing.new\\ *', "after", sig="HUP")
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")
        self.assertEqual(r.returncode, 129)
        self.assertIn("the old folder is back in place", r.stderr)
        self.assertEqual(tree_hash(self.target), before)
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_stop_right_after_commit_keeps_new(self):
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        self.stop_on_mv('*release-signing.trash', "after")
        r = self.run_fill(str(self.target), FAKE_OP_TAG="-v2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("it stays", r.stderr)
        self.assertEqual((self.target / "asc-key-id").read_text(), "fake-asc-key-id-v2")
        self.assertEqual(signing.check_dir(self.target, BUNDLES, UID), [])
        (self.t / "bin" / "mv").unlink()
        self.assertEqual(self.run_fill(str(self.target), FAKE_OP_TAG="-v3").returncode, 0)
        self.assertEqual(sorted(p.name for p in self.target.parent.iterdir()), ["release-signing"])

    def test_first_fill_stopped_after_placing_leaves_nothing(self):
        self.stop_on_mv('*release-signing.new\\ *', "after")
        r = self.run_fill(str(self.target))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("no folder in place now", r.stderr)
        self.assertEqual(list(self.target.parent.iterdir()), [])

    def test_synced_path_refused_before_any_read(self):
        synced = self.t / "Library" / "Mobile Documents" / "x" / "release-signing"
        r = self.run_fill(str(synced))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("synced folder", r.stderr)
        self.assertFalse((self.t / "op.log").exists())
        self.assertFalse((self.t / "Library").exists())

    def test_refusals(self):
        self.assertIn("absolute path", self.run_fill("rel").stderr)
        self.assertIn("outside the repository", self.run_fill(str(ROOT / "x")).stderr)
        self.assertIn("FREYA_SIGNING_OP_ITEM", self.run_fill(str(self.target), FREYA_SIGNING_OP_ITEM="x").stderr)

    def test_check(self):
        self.assertEqual(self.run_fill(str(self.target)).returncode, 0)
        before = tree_hash(self.target)
        r = self.run_fill("--check", str(self.target))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("matches the item", r.stdout)
        r = self.run_fill("--check", str(self.target), FAKE_OP_TAG="-new")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("differs from the item", r.stderr)
        self.assertEqual(tree_hash(self.target), before)


class Cert(Tmp):
    def run_cert(self, *args):
        # FREYA_TEST_NO_KEYCHAIN: the macOS test import needs a certificate Apple issued; the Mac check list covers it
        return subprocess.run(["bash", "tool/lamaral/signing-cert.sh", *args], cwd=ROOT, capture_output=True,
                              text=True, env={**os.environ, "FREYA_TEST_NO_KEYCHAIN": "1"})

    def issue(self, w: Path, key: Path, cn="Apple Distribution: Freya Test (HG522KG7YY)") -> Path:
        """Stands in for Apple: a certificate for the request's key, as DER."""
        pem = self.t / "issued.pem"
        subprocess.run(["openssl", "req", "-x509", "-key", str(key), "-out", str(pem), "-days", "30",
                        "-subj", f"/CN={cn}/OU=HG522KG7YY"], check=True, capture_output=True)
        der = self.t / "distribution.cer"
        subprocess.run(["openssl", "x509", "-in", str(pem), "-outform", "DER", "-out", str(der)], check=True)
        return der

    def test_request_p12_clean(self):
        w = self.t / "cert"
        r = self.run_cert("request", str(w))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(stat.S_IMODE(w.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((w / "key.pem").stat().st_mode), 0o600)
        txt = subprocess.run(["openssl", "req", "-in", str(w / "request.csr"), "-noout", "-text"],
                             capture_output=True, text=True, check=True).stdout
        self.assertIn("2048 bit", txt)
        r = self.run_cert("p12", str(w), str(self.issue(w, w / "key.pem")))
        self.assertEqual(r.returncode, 0, r.stderr)
        for f in ("distribution.p12", "p12-password"):
            self.assertEqual(stat.S_IMODE((w / f).stat().st_mode), 0o600)
        subprocess.run([SCRIPT_OPENSSL, "pkcs12", "-in", str(w / "distribution.p12"), "-passin",
                        f"file:{w / 'p12-password'}", "-noout"], check=True, capture_output=True)
        self.assertEqual(self.run_cert("clean", str(w)).returncode, 0)
        self.assertFalse(w.exists())

    def test_uses_the_items_password(self):
        w = self.t / "cert"
        self.assertEqual(self.run_cert("request", str(w)).returncode, 0)
        (w / "p12-password").write_text("from-the-item")
        os.chmod(w / "p12-password", 0o600)
        r = self.run_cert("p12", str(w), str(self.issue(w, w / "key.pem")))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((w / "p12-password").read_text(), "from-the-item")
        subprocess.run([SCRIPT_OPENSSL, "pkcs12", "-in", str(w / "distribution.p12"), "-passin", "pass:from-the-item",
                        "-noout"], check=True, capture_output=True)

    def test_wrong_cert_refused(self):
        w = self.t / "cert"
        self.assertEqual(self.run_cert("request", str(w)).returncode, 0)
        other = self.t / "other.pem"
        subprocess.run(["openssl", "genrsa", "-out", str(other), "2048"], check=True, capture_output=True)
        r = self.run_cert("p12", str(w), str(self.issue(w, other)))
        self.assertIn("does not belong to key.pem", r.stderr)
        self.assertFalse((w / "distribution.p12").exists())
        r = self.run_cert("p12", str(w), str(self.issue(w, w / "key.pem", cn="Apple Development: X (HG522KG7YY)")))
        self.assertIn("not an Apple Distribution certificate", r.stderr)

    def test_request_refusals(self):
        self.assertIn("absolute path", self.run_cert("request", "rel").stderr)
        (self.t / "exists").mkdir()
        self.assertIn("use a new folder", self.run_cert("request", str(self.t / "exists")).stderr)


STUBS = {
    # flutter: the version check is the first thing after the unattended checks
    "flutter": 'echo "Flutter 3.47.9 • channel stable"',
    # pmset: also keeps a copy of status-last.txt as it is mid-run (the STARTED line)
    "pmset": '[ -z "${SNAP:-}" ] || cp build/lamaral/status-last.txt "$SNAP"; '
             # FAKE_HUP: the session running release.sh closes now (SIGHUP to release.sh, the parent of $(...))
             '[ -z "${FAKE_HUP:-}" ] || { kill -HUP "$(ps -o ppid= -p "$PPID" | tr -d " ")"; sleep 2; }; '
             'echo "Now drawing from \'${FAKE_POWER:-AC Power}\'"',
    "ioreg": 'echo "  \\"AppleClamshellState\\" = ${FAKE_LID:-No}"',
    "xcodebuild": '[ "$1" != -checkFirstLaunchStatus ] || exit "${FAKE_FIRST_LAUNCH:-0}"; echo "Xcode 27.3"',
    # xcrun: "no altool", so the run stops at the preconditions on Linux and on a Mac alike, before any keychain work
    "xcrun": 'exit 1',
    # caffeinate: records its arguments and its pid, then stays (it must not hold up the release)
    "caffeinate": 'echo "$$ $*" >>"$CAFF_LOG"; exec sleep 20',
}


class Release(Tmp):
    """release.sh in a throwaway repo with a local origin and stand-in Mac tools: the unattended checks, the status
    line from the first step on, the background caffeinate and the tag-only push. Nothing here touches this repo."""

    def setUp(self):
        super().setUp()
        self.repo, self.origin = self.t / "repo", self.t / "origin.git"
        git = lambda *a, cwd=None: subprocess.run(["git", *a], cwd=cwd or self.repo, check=True,  # noqa: E731
                                                  capture_output=True, text=True)
        self.git = git
        (self.repo / "tool" / "lamaral").mkdir(parents=True)
        for f in ("release.sh", "signing.sh", "signing.py", "unattended.py", "release_guard.py", "asc_status.py",
                  "features.conf"):
            shutil.copy2(LAMARAL / f, self.repo / "tool" / "lamaral" / f)
        (self.repo / ".gitignore").write_text("/build/\n")
        git("init", "-q", "-b", "lamaral", cwd=self.repo)
        git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "base")
        git("add", "-A")
        git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "tools")
        git("init", "-q", "--bare", str(self.origin), cwd=self.t)
        git("remote", "add", "origin", str(self.origin))
        git("-c", "user.name=t", "-c", "user.email=t@t", "tag", "-a", "lamaral-2026122901", "-m", "b", "HEAD~1")
        git("push", "-q", "origin", "lamaral", "refs/tags/lamaral-2026122901")
        git("fetch", "-q", "origin")
        self.bin = self.t / "bin"
        self.bin.mkdir()
        for name, body in STUBS.items():
            f = self.bin / name
            f.write_text(f"#!/usr/bin/env bash\n{body}\n")
            f.chmod(0o755)
        fill(self.t / "signing")
        self.conf = self.t / "release.conf"
        self.conf.write_text(f"FREYA_SIGNING=key\nFREYA_SIGNING_DIR={self.t / 'signing'}\n")
        os.chmod(self.conf, 0o600)
        self.caff = self.t / "caff.log"
        self.addCleanup(self.kill_caffeinate)
        self.review()          # a complete record for HEAD, so the later unattended checks can be reached

    def kill_caffeinate(self):
        if self.caff.exists():
            for line in self.caff.read_text().splitlines():
                try:
                    os.kill(int(line.split()[0]), 15)
                except (ProcessLookupError, ValueError):
                    pass

    def release(self, *args, **env):
        e = {k: v for k, v in os.environ.items() if not k.startswith("FREYA_")}
        e.update({"PATH": f"{self.bin}:{os.environ['PATH']}", "FLUTTER": str(self.bin / "flutter"),
                  "FREYA_RELEASE_CONF": str(self.conf), "CAFF_LOG": str(self.caff), "HOME": str(self.t)})
        e.update(env)
        t0 = time.monotonic()
        r = subprocess.run(["bash", "tool/lamaral/release.sh", *args], cwd=self.repo, capture_output=True,
                           text=True, env=e, timeout=60)
        r.elapsed = time.monotonic() - t0
        return r

    def status(self):
        return (self.repo / "build" / "lamaral" / "status-last.txt").read_text().strip()

    def test_usage(self):
        for args in (("--unattended", "2026123001"), ("--unattended", "--push-only"), ("--check-signing", "x"),
                     ("--bogus",)):
            with self.subTest(args=args):
                self.assertEqual(self.release(*args).returncode, 2)
                self.assertIn("FAILED at step 'arguments'", self.status())

    def test_env_refused_with_status(self):
        for var in ("FREYA_SIGNING", "FREYA_SIGNING_DIR", "FREYA_SIGNING_OP_ITEM", "FREYA_TESTFLIGHT_GROUP"):
            for mode in ("--unattended", "--check-signing"):
                with self.subTest(var=var, mode=mode):
                    r = self.release(mode, **{var: "x"})
                    self.assertEqual(r.returncode, 1)
                    self.assertIn("release.conf only", r.stderr)
                    self.assertIn("FAILED at step 'settings'", self.status())
                    self.assertEqual(r.stdout.strip().splitlines()[-1], self.status())

    def test_bad_conf_with_status(self):
        os.chmod(self.conf, 0o644)
        r = self.release("--unattended")
        self.assertIn("expected 600", r.stderr)
        self.assertEqual(self.status(), "FREYA RELEASE FAILED at step 'settings' (exit 1): see the lines above and "
                                        "build/lamaral/")
        r = self.release("--check-signing", FREYA_RELEASE_CONF=str(self.t / "missing.conf"))
        self.assertIn("does not exist", r.stderr)
        self.assertTrue(self.status().startswith("FREYA SIGNING CHECK FAILED at step 'settings'"))

    def test_no_network_with_status(self):
        self.git("remote", "set-url", "origin", str(self.t / "gone.git"))
        r = self.release("--unattended")
        self.assertEqual(r.returncode, 1)
        self.assertIn("FAILED at step 'build-number'", self.status())

    def test_wrong_branch_with_status(self):
        self.git("checkout", "-q", "-b", "other")
        self.release("--unattended")
        self.assertTrue(self.status().startswith("FREYA RELEASE 2026"))
        self.assertIn("FAILED at step 'branch'", self.status())

    def test_started_line_replaces_last_ok(self):
        """A run killed mid-way must not leave the previous run's OK behind: STARTED is written first."""
        (self.repo / "build" / "lamaral").mkdir(parents=True)
        (self.repo / "build" / "lamaral" / "status-last.txt").write_text("FREYA RELEASE 2026122901 OK: old\n")
        snap = self.t / "snap.txt"
        self.release("--unattended", FAKE_POWER="Battery Power", SNAP=str(snap))
        self.assertTrue(snap.read_text().startswith("STARTED "), snap.read_text())
        self.assertIn("if this stays, the run was stopped", snap.read_text())
        self.assertIn("FAILED at step 'unattended-checks'", self.status())

    def test_hangup_is_a_failure(self):
        """Reviewer's case: the terminal or session closes mid-run. The last line and status-last.txt must say FAILED,
        never OK, and the exit status must not be 0."""
        r = self.release("--unattended", FAKE_HUP="1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("FAILED at step 'unattended-checks' (exit 129)", self.status())
        self.assertEqual(r.stdout.strip().splitlines()[-1], self.status())
        self.assertNotIn(" OK", self.status())

    def test_exit_zero_without_final_status_is_a_failure(self):
        """on_exit: status 0 with no STATUS_OK (a run cut short) is reported as a failure, with a non-zero status."""
        src = (self.repo / "tool" / "lamaral" / "release.sh").read_text()
        cut = src.replace('if [ "$MODE" = check ]; then\n  STEP=signing-check', 'exit 0\nif [ "$MODE" = check ]; then\n  STEP=signing-check', 1)
        self.assertNotEqual(cut, src)
        (self.repo / "tool" / "lamaral" / "release.sh").write_text(cut)
        r = self.release("--unattended")
        self.assertEqual(r.returncode, 1)
        self.assertIn("ended early, no final step reached", self.status())
        self.assertIn("FAILED", self.status())

    def test_dry_run_ok_line_in_both_modes(self):
        """Reviewer's case: the dry run's OK line itself must not stop the run under set -e in account mode. The
        release's own lines (from the dry-run OK block to its exit) run under set -euo pipefail with the end of a
        dry run as context; on_exit must then report DRY RUN OK with exit 0."""
        src = (self.repo / "tool" / "lamaral" / "release.sh").read_text()
        start = src.index('  echo "dry run OK: local tag $TAG removed')
        block = src[start:src.index("  exit 0\n", start)]
        on_exit = src[src.index("on_exit() {"):src.index("\n}\n", src.index("on_exit() {")) + 3]
        for signing, want in (("account", "built, signed, nothing uploaded"),
                              ("key", "built, signed and validated, nothing uploaded")):
            with self.subTest(signing=signing):
                script = ("set -euo pipefail\nsigning_cleanup() { :; }\n" + on_exit +
                          "\nmkdir -p build/lamaral\ntrap on_exit EXIT\nLABEL='FREYA RELEASE' B=2026123001 "
                          f"TAG=lamaral-2026123001 SIGNING={signing} TAG_SET=0 TAG_KEEP=0 STEP=validate "
                          "STATUS_OK=''\n" + block + "  exit 0\n")
                r = subprocess.run(["bash", "-c", script], cwd=self.repo, capture_output=True, text=True)
                self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
                self.assertEqual(self.status(), f"FREYA RELEASE 2026123001 DRY RUN OK: {want}")

    def test_head_ahead_refused(self):
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "unreviewed")
        r = self.release("--unattended")
        self.assertIn("build origin/lamaral exactly", r.stderr)
        self.assertIn("FAILED at step 'unattended-checks'", self.status())

    def test_mac_conditions_refused(self):
        for env, want in (({"FAKE_POWER": "Battery Power"}, "not on AC power"), ({"FAKE_LID": "Yes"}, "lid closed"),
                          ({"FAKE_FIRST_LAUNCH": "1"}, "first launch")):
            with self.subTest(env=env):
                r = self.release("--unattended", **env)
                self.assertIn(want, r.stderr)
                self.assertIn("FAILED at step 'unattended-checks'", self.status())

    def test_push_must_work_unattended(self):
        self.git("config", "remote.origin.pushurl", str(self.t / "no-such-remote.git"))
        r = self.release("--unattended")
        self.assertIn("git push --dry-run", r.stderr)
        self.assertIn("FAILED at step 'unattended-checks'", self.status())

    def head(self) -> str:
        return self.git("rev-parse", "HEAD").stdout.strip()

    def review(self, for_commit=None, **change) -> Path:
        return write_review(self.t / "reviews", for_commit or self.head(), **change)

    def test_checks_pass_then_build_number_and_caffeinate(self):
        """All unattended checks pass, the review record (setUp) included; the run stops later only at the stand-in
        xcrun (no altool). Build number 2026…: the next free one; caffeinate ran in the background with -w on the
        release's own pid."""
        r = self.release("--unattended")
        self.assertIn("unattended: build number 20", r.stdout)
        self.assertIn("review record OK for", r.stdout)
        self.assertNotIn("unattended-checks", self.status())
        self.assertNotIn("'review'", self.status())
        self.assertIn("FAILED at step 'preconditions'", self.status())
        line = self.caff.read_text().split()
        self.assertEqual(line[1:4], ["-i", "-s", "-w"])
        self.assertTrue(line[4].isdigit())
        self.assertLess(r.elapsed, 15)                 # caffeinate (20 s) did not hold the release up

    def test_real_release_refused_without_a_complete_record(self):
        """Missing, incomplete, failed, reviewed by the author, or for another commit: a real unattended release stops
        at step 'review', before the Mac checks and before anything is built."""
        other = self.git("rev-parse", "HEAD~1").stdout.strip()
        cases = (("missing", {}, "does not exist"),
                 ("incomplete", {"security.by": None}, "security.by (who reviewed) is missing"),
                 ("failed", {"usability": "failed"}, "usability is 'failed'"),
                 ("author", {"goals.by": "coding session"}, "reviewed by the author"),
                 ("other commit", {"commit": other}, "for another commit"))
        for name, change, want in cases:
            with self.subTest(name):
                shutil.rmtree(self.t / "reviews", ignore_errors=True)
                if name != "missing":
                    self.review(**change)
                r = self.release("--unattended", FAKE_POWER="Battery Power")
                self.assertEqual(r.returncode, 1)
                self.assertIn(want, r.stderr)
                self.assertIn("no complete review record", r.stderr)
                self.assertIn("FAILED at step 'review'", self.status())
                self.assertNotIn("not on AC power", r.stderr)      # stopped before the Mac checks
        shutil.rmtree(self.t / "reviews")
        self.review(for_commit=other)                               # a good record, but for the parent commit
        self.assertIn("FAILED at step 'review'", (self.release("--unattended"), self.status())[1])

    def test_dry_run_goes_on_without_a_record(self):
        shutil.rmtree(self.t / "reviews")
        r = self.release("--unattended", "--dry-run")
        self.assertIn("does not exist", r.stderr)
        self.assertIn("a real release of", r.stdout)
        self.assertIn("would be refused at step 'review'", r.stdout)
        self.assertIn("FAILED at step 'preconditions'", self.status())   # went on to the stand-in xcrun

    def test_check_signing_says_a_release_would_be_refused(self):
        shutil.rmtree(self.t / "reviews")
        r = self.release("--check-signing")
        self.assertIn("would be refused at step 'review'", r.stdout)
        self.assertIn("the signing check goes on", r.stdout)
        self.assertNotIn("'review'", self.status())
        self.review()
        r = self.release("--check-signing")
        self.assertIn("review record OK for", r.stdout)
        self.assertNotIn("would be refused", r.stdout)

    def by_hand(self, *extra, **env):
        """release.sh <build> as run by hand, account mode or key mode from the local signing folder (environment)."""
        return self.release("2026123005", *extra, **env)

    KEY_ENV = property(lambda self: {"FREYA_SIGNING": "key", "FREYA_SIGNING_DIR": str(self.t / "signing")})

    def test_by_hand_release_refused_without_a_complete_record(self):
        """Every real upload needs the record, by hand too: account mode and key mode from the local folder."""
        for name, env in (("account", {}), ("key", self.KEY_ENV)):
            for case, change, want in (("missing", None, "does not exist"),
                                       ("failed", {"security": "failed"}, "security is 'failed'"),
                                       ("author", {"ui.by": "coding session"}, "reviewed by the author")):
                with self.subTest(signing=name, case=case):
                    shutil.rmtree(self.t / "reviews", ignore_errors=True)
                    if change is not None:
                        self.review(**change)
                    r = self.by_hand(**env)
                    self.assertEqual(r.returncode, 1)
                    self.assertIn(want, r.stderr)
                    self.assertIn("no complete review record", r.stderr)
                    self.assertEqual(self.status(), "FREYA RELEASE 2026123005 FAILED at step 'review' (exit 1): see the "
                                                    "lines above and build/lamaral/")

    def test_by_hand_release_with_a_record_goes_on(self):
        for name, env in (("account", {}), ("key", self.KEY_ENV)):
            with self.subTest(signing=name):
                r = self.by_hand(**env)
                self.assertIn("review record OK for", r.stdout)
                self.assertNotIn("'review'", self.status())
                self.assertIn("FAILED at step", self.status())     # later, at the stand-in tools

    def test_by_hand_dry_run_unchanged(self):
        """By-hand dry runs stay as they were: no record needed, and none is checked."""
        shutil.rmtree(self.t / "reviews")
        r = self.by_hand("--dry-run")
        self.assertNotIn("review", r.stdout + r.stderr)
        self.assertNotIn("'review'", self.status())

    def test_behind_is_not_called_diverged(self):
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "merged on GitHub")
        self.git("push", "-q", "origin", "lamaral")
        self.git("reset", "-q", "--hard", "HEAD~1")
        r = self.release("--unattended")
        self.assertIn("HEAD is behind origin/lamaral by 1 commit(s)", r.stderr)
        self.assertNotIn("diverged", r.stderr)
        self.git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "local")
        r = self.release("--unattended")
        self.assertIn("have diverged", r.stderr)

    def push_fn(self) -> str:
        src = (self.repo / "tool" / "lamaral" / "release.sh").read_text()
        start = src.index("push_and_summary() {")
        return src[start:src.index("\n}\n", start) + 3]

    def test_unattended_pushes_the_tag_only(self):
        """After the upload: only the tag goes, even with a local commit and with origin/lamaral moved on GitHub."""
        g = self.git
        g("-c", "user.name=t", "-c", "user.email=t@t", "tag", "-a", "lamaral-2026123001", "-m", "b")
        tagged = g("rev-parse", "HEAD").stdout.strip()
        g("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "made during the run")
        other = self.t / "other"                       # someone merges on GitHub during the run
        g("clone", "-q", "-b", "lamaral", str(self.origin), str(other), cwd=self.t)
        g("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "merged", cwd=other)
        g("push", "-q", "origin", "lamaral", cwd=other)
        remote_branch = g("ls-remote", str(self.origin), "refs/heads/lamaral").stdout.split()[0]
        script = (self.push_fn() + '\nfeatures_line() { echo f; }\nUNATTENDED=1 MODE=release TAG=lamaral-2026123001 '
                  'B=2026123001\npush_and_summary\n')
        r = subprocess.run(["bash", "-c", script], cwd=self.repo, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        tags = g("ls-remote", str(self.origin), "refs/tags/lamaral-2026123001^{}").stdout.split()
        self.assertEqual(tags[0], tagged)
        self.assertEqual(g("ls-remote", str(self.origin), "refs/heads/lamaral").stdout.split()[0], remote_branch)

    def test_attended_push_unchanged(self):
        self.assertIn("git push --atomic origin lamaral", self.push_fn())


# --- App Store Connect follow-up ----------------------------------------------------------------------------------

def ec_key(folder: Path) -> tuple[Path, Path]:
    key, pub = folder / "AuthKey.p8", folder / "pub.pem"
    raw = subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout"], capture_output=True,
                         check=True).stdout
    subprocess.run(["openssl", "pkcs8", "-topk8", "-nocrypt", "-out", str(key)], input=raw, check=True)
    subprocess.run(["openssl", "ec", "-in", str(key), "-pubout", "-out", str(pub)], check=True, capture_output=True)
    return key, pub


def raw_to_der(raw: bytes) -> bytes:
    def integer(b: bytes) -> bytes:
        b = b.lstrip(b"\x00") or b"\x00"
        if b[0] & 0x80:
            b = b"\x00" + b
        return b"\x02" + bytes([len(b)]) + b
    body = integer(raw[:32]) + integer(raw[32:])
    return b"\x30" + bytes([len(body)]) + body


class Token(Tmp):
    def test_der_to_raw(self):
        r, s = b"\x01" * 32, b"\x80" + b"\x02" * 31
        self.assertEqual(asc_status.der_to_raw(raw_to_der(r + s)), r + s)
        short = b"\x00" * 31 + b"\x05"
        self.assertEqual(asc_status.der_to_raw(raw_to_der(short + s)), short + s)
        with self.assertRaises(ValueError):
            asc_status.der_to_raw(b"\x31\x00")

    def test_token_verifies(self):
        key, pub = ec_key(self.t)
        tok = asc_status.make_token("ABCDE12345", "11111111-2222-3333-4444-555555555555", str(key), 1_800_000_000)
        h, p, sig = tok.split(".")
        pad = lambda x: base64.urlsafe_b64decode(x + "=" * (-len(x) % 4))  # noqa: E731
        self.assertEqual(json.loads(pad(h)), {"alg": "ES256", "kid": "ABCDE12345", "typ": "JWT"})
        claims = json.loads(pad(p))
        self.assertEqual(claims["aud"], "appstoreconnect-v1")
        self.assertEqual(claims["exp"] - claims["iat"], 1200)
        (self.t / "sig.der").write_bytes(raw_to_der(pad(sig)))
        v = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(self.t / "sig.der")],
                           input=f"{h}.{p}".encode(), capture_output=True)
        self.assertEqual(v.returncode, 0, v.stderr)


class FakeAsc:
    """A tiny App Store Connect: builds by number, internal groups, group links. Records every call."""

    def __init__(self, states, groups, linked=(), status_for=None, beta=("IN_BETA_TESTING",)):
        self.states, self.groups, self.linked = list(states), groups, set(linked)
        self.beta = list(beta)
        self.calls, self.status_for = [], status_for or {}
        fake = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def send(self, code, body=None):
                data = json.dumps(body).encode() if body is not None else b""
                self.send_response(code)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def do_GET(self):
                fake.calls.append(("GET", self.path, self.headers.get("Authorization", "")))
                for prefix, code in fake.status_for.items():
                    if self.path.startswith(prefix):
                        return self.send(code, {"errors": [{"title": "no", "detail": "refused"}]})
                if self.path.startswith("/v1/builds?"):
                    st = fake.states.pop(0) if len(fake.states) > 1 else fake.states[0]
                    data = [] if st is None else [{"id": "b1", "attributes": {"processingState": st,
                                                                                "expired": False}}]
                    return self.send(200, {"data": data})
                if self.path.startswith("/v1/builds/b1/buildBetaDetail"):
                    st = fake.beta.pop(0) if len(fake.beta) > 1 else fake.beta[0]
                    return self.send(200, {"data": {"attributes": {"internalBuildState": st}}})
                if self.path.startswith("/v1/betaGroups?"):
                    return self.send(200, {"data": fake.groups})
                if "/relationships/builds" in self.path:
                    return self.send(200, {"data": [{"type": "builds", "id": i} for i in fake.linked]})
                self.send(404, {"errors": []})

            def do_POST(self):
                n = int(self.headers.get("Content-Length", 0))
                body = json.loads(self.rfile.read(n))
                fake.calls.append(("POST", self.path, body))
                fake.linked.update(x["id"] for x in body["data"])
                self.send(204)

        self.server = http.server.HTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def close(self):
        self.server.shutdown()


def group(gid="g1", name="Freya", all_builds=False):
    return {"id": gid, "attributes": {"name": name, "isInternalGroup": True, "hasAccessToAllBuilds": all_builds}}


class Follow(Tmp):
    def setUp(self):
        super().setUp()
        self.key, _ = ec_key(self.t)

    def wait(self, fake, group_name=None, timeout=10):
        self.addCleanup(fake.close)
        said = []
        c = asc_status.Client(fake.base, "ABCDE12345", "11111111-2222-3333-4444-555555555555", str(self.key))
        asc_status.wait(c, "6847155372", "2026123001", group_name, timeout, 0, say=said.append, sleep=lambda s: None)
        return said

    def test_processed_and_added(self):
        fake = FakeAsc([None, "PROCESSING", "PROCESSING", "VALID"], [group()])
        said = self.wait(fake)
        self.assertEqual(said[:3], ["App Store Connect: build 2026123001 NOT YET LISTED",
                                    "App Store Connect: build 2026123001 PROCESSING",
                                    "App Store Connect: build 2026123001 VALID"])
        self.assertIn('internal group "Freya" added', said[-3])
        self.assertEqual(said[-2], "App Store Connect: build 2026123001 IN_BETA_TESTING")
        self.assertTrue(said[-1].startswith("in beta testing: build 2026123001 VALID; internal group \"Freya\" added"))
        posts = [c for c in fake.calls if c[0] == "POST"]
        self.assertEqual(posts, [("POST", "/v1/betaGroups/g1/relationships/builds",
                                  {"data": [{"type": "builds", "id": "b1"}]})])
        first = fake.calls[0]
        self.assertIn("filter%5Bapp%5D=6847155372", first[1])
        self.assertIn("filter%5Bversion%5D=2026123001", first[1])
        self.assertTrue(first[2].startswith("Bearer ey"))

    def test_already_and_all_builds(self):
        self.assertIn("already has it", self.wait(FakeAsc(["VALID"], [group()], linked=["b1"]))[-1])
        fake = FakeAsc(["VALID"], [group(all_builds=True)])
        self.assertIn("has every build", self.wait(fake)[-1])
        self.assertFalse([c for c in fake.calls if c[0] == "POST"])

    def test_beta_state_waited_for_and_refused(self):
        said = self.wait(FakeAsc(["VALID"], [group()], beta=["PROCESSING", "READY_FOR_BETA_TESTING",
                                                             "IN_BETA_TESTING"]))
        self.assertIn("App Store Connect: build 2026123001 READY_FOR_BETA_TESTING", said)
        self.assertTrue(said[-1].endswith("IN_BETA_TESTING"))
        for st in ("MISSING_EXPORT_COMPLIANCE", "PROCESSING_EXCEPTION", "EXPIRED"):
            with self.subTest(st=st), self.assertRaisesRegex(asc_status.AscError, f"stopped at {st}"):
                self.wait(FakeAsc(["VALID"], [group()], beta=[st]))
        with self.assertRaisesRegex(asc_status.AscError, "not in beta testing after 0 minutes"):
            self.wait(FakeAsc(["VALID"], [group()], beta=["READY_FOR_BETA_TESTING"]), timeout=0)

    def test_refused_build(self):
        for st in ("INVALID", "FAILED"):
            with self.subTest(st=st), self.assertRaisesRegex(asc_status.AscError, "Apple refused"):
                self.wait(FakeAsc(["PROCESSING", st], [group()]))

    def test_groups(self):
        two = [group("g1", "Freya"), group("g2", "Family")]
        with self.assertRaisesRegex(asc_status.AscError, "2 internal groups"):
            self.wait(FakeAsc(["VALID"], two))
        self.assertIn('"Family"', self.wait(FakeAsc(["VALID"], two), group_name="Family")[-1])
        with self.assertRaisesRegex(asc_status.AscError, "found 0"):
            self.wait(FakeAsc(["VALID"], two), group_name="Nope")
        with self.assertRaisesRegex(asc_status.AscError, "0 internal groups"):
            self.wait(FakeAsc(["VALID"], []))
        unsure = {"id": "g3", "attributes": {"name": "Freya"}}             # Apple didn't say it is internal
        with self.assertRaisesRegex(asc_status.AscError, "0 internal groups"):
            self.wait(FakeAsc(["VALID"], [unsure]))

    def test_auth_refused(self):
        with self.assertRaisesRegex(asc_status.AscError, "HTTP 401 .*revoked"):
            self.wait(FakeAsc(["VALID"], [group()], status_for={"/v1/builds?": 401}))

    def test_server_errors_retried_then_timeout(self):
        fake = FakeAsc(["PROCESSING"], [group()], status_for={"/v1/builds?": 503})
        self.addCleanup(fake.close)
        c = asc_status.Client(fake.base, "ABCDE12345", "11111111-2222-3333-4444-555555555555", str(self.key))
        t = [0.0]

        def sleep(s):
            t[0] += 60
        said = []
        with self.assertRaisesRegex(asc_status.AscError, "not processed after 3 minutes"):
            asc_status.wait(c, "6847155372", "2026123001", None, 180, 60, say=said.append, sleep=sleep,
                            clock=lambda: t[0])
        self.assertTrue(all("HTTP 503; trying again" in s for s in said))
        self.assertEqual(len(said), 4)

    def test_cli_base_guard(self):
        r = subprocess.run([sys.executable, str(LAMARAL / "asc_status.py"), "wait", "--key-id", "K", "--issuer", "I",
                            "--p8", "x", "--app", "1", "--build", "2"], capture_output=True, text=True,
                           env={**os.environ, "FREYA_ASC_BASE": "https://example.com"})
        self.assertEqual(r.returncode, 2)
        self.assertIn("127.0.0.1", r.stderr)


if __name__ == "__main__":
    unittest.main()
