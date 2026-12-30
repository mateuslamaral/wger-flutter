#!/usr/bin/env python3
"""Helpers for tool/lamaral/release.sh --unattended and --check-signing (releases with nobody at the Mac).

Plan: /mnt/project-files/freya/release/unattended-signing-plan.md (v2) and health runbooks/freya-release-signing.md.
No secret passes through this script.

  unattended.py conf <file>
      Reads the unattended settings file. It must be a regular file of this user, mode 0600, not a symlink, with only
      `KEY=value` lines (blank lines and # comments allowed, no quotes, no spaces around =, each key once):
        FREYA_SIGNING=key                     required, and only "key"
        FREYA_SIGNING_DIR=/absolute/path      required: the local signing folder
        FREYA_TESTFLIGHT_GROUP=<name>         optional: the internal TestFlight group; needed if there is more than one
      The file is parsed, never sourced. Prints "KEY<TAB>value" lines; exit 1 with the reason otherwise.
  unattended.py next-build <today YYYYMMDD> [<build-number>...]
      The next build number YYYYMMDDnn: one more than the highest given if that is from today, else today's 01.
      Exit 1 if a given build is from a later day than today (wrong clock) or today's 99 is used.
  unattended.py power        (stdin: `pmset -g batt`)      exit 0 on AC power, 1 on battery or unreadable
  unattended.py lid          (stdin: `ioreg -r -k AppleClamshellState -d 1`)  exit 1 if the lid is closed
  unattended.py review <folder> <commit> [<checkout>]
      The review record of one commit: <folder>/<full 40-hex commit>.review, read with the same file rules as
      release.conf (regular file of this user, mode 0600, not a symlink, KEY=value lines). A real unattended release
      needs it complete; dry runs and --check-signing only report it. Keys, each once:
        commit=<the same 40-hex commit>
        author=<who wrote the code: a role, e.g. "coding session">
        goals=met              goals.by=<reviewer>          goals.note=<short result>
        requirements=met       requirements.by=…            requirements.note=…
        ui=passed              ui.by=…                      ui.note=…
        usability=passed       usability.by=…               usability.note=…
        security=passed        security.by=…                security.note=…
      Every reviewer must differ from the author. Roles only: the fork is public, so this code, its tests and its
      messages never carry a person's name or address (the record itself stays on the Mac, outside the repo).
      Refused when the record lies inside <checkout>. Exit 0 with a one-line summary; exit 1 with every problem.
"""
from __future__ import annotations

import os
import re
import stat
import sys
from pathlib import Path

KEYS = {"FREYA_SIGNING", "FREYA_SIGNING_DIR", "FREYA_TESTFLIGHT_GROUP"}
REQUIRED = {"FREYA_SIGNING", "FREYA_SIGNING_DIR"}


class ConfError(Exception):
    pass


def read_settings(path: Path, uid: int, keys: set[str], key_re: str) -> dict[str, str]:
    """KEY=value lines of a file only this user can have written: regular, owned, 0600, not a symlink."""
    try:
        st = path.lstat()
    except FileNotFoundError:
        raise ConfError(f"{path} does not exist") from None
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise ConfError(f"{path} is not a regular file")
    if st.st_uid != uid:
        raise ConfError(f"{path} is not owned by this user")
    if stat.S_IMODE(st.st_mode) != 0o600:
        raise ConfError(f"{path} has mode {stat.S_IMODE(st.st_mode):o}, expected 600")
    out: dict[str, str] = {}
    for n, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = re.fullmatch(rf"({key_re})=([^\t\"'`$\\]*)", line)
        if not m:
            raise ConfError(f"line {n}: expected KEY=value without quotes, tabs, $ or backslashes")
        key, value = m.group(1), m.group(2)
        if key not in keys:
            raise ConfError(f"line {n}: unknown key {key}")
        if key in out:
            raise ConfError(f"line {n}: {key} given twice")
        if value != value.strip() or not value:
            raise ConfError(f"line {n}: {key} is empty or has spaces around its value")
        out[key] = value
    return out


def read_conf(path: Path, uid: int) -> dict[str, str]:
    out = read_settings(path, uid, KEYS, r"[A-Z_]+")
    missing = REQUIRED - out.keys()
    if missing:
        raise ConfError("missing " + ", ".join(sorted(missing)))
    if out["FREYA_SIGNING"] != "key":
        raise ConfError("FREYA_SIGNING must be key (unattended releases never use Xcode's sign-in)")
    if not out["FREYA_SIGNING_DIR"].startswith("/") or "/../" in out["FREYA_SIGNING_DIR"] + "/":
        raise ConfError("FREYA_SIGNING_DIR must be an absolute path without ..")
    return out


# area → the one value that passes. Anything else (failed, pending, a typo) is a failed review.
REVIEW_AREAS = {"goals": "met", "requirements": "met", "ui": "passed", "usability": "passed", "security": "passed"}
REVIEW_KEYS = {"commit", "author"} | {f"{a}{s}" for a in REVIEW_AREAS for s in ("", ".by", ".note")}
COMMIT_RE = r"[0-9a-f]{40}"


def who(name: str) -> str:
    """Reviewer names compared without case, spacing or punctuation: "Coding session" == "coding-session"."""
    return re.sub(r"[^a-z0-9]", "", name.lower())


def check_review(folder: Path, commit: str, uid: int, checkout: Path | None = None) -> tuple[list[str], str]:
    """(problems, summary) for the review record of commit in folder. No problems = a real release may go on."""
    if not re.fullmatch(COMMIT_RE, commit):
        return [f"not a full commit hash: {commit!r}"], ""
    path = folder / f"{commit}.review"
    if checkout is not None:
        try:
            path.resolve().relative_to(checkout.resolve())
            return [f"{path} is inside the checkout: review records live outside the repo (next to release.conf)"], ""
        except ValueError:
            pass
    try:
        rec = read_settings(path, uid, REVIEW_KEYS, r"[a-z.]+")
    except ConfError as e:
        return [f"review record: {e}"], ""
    except UnicodeDecodeError:
        return [f"review record: {path} is not UTF-8 text"], ""
    problems = []
    if rec.get("commit") != commit:
        problems.append(f"commit is {rec.get('commit', '(missing)')}, not {commit}: the record is for another commit")
    author = rec.get("author", "")
    if not author:
        problems.append("author is missing")
    reviewers = []
    for area, passing in REVIEW_AREAS.items():
        value, by, note = rec.get(area), rec.get(f"{area}.by"), rec.get(f"{area}.note")
        if value is None:
            problems.append(f"{area} is missing")
        elif value != passing:
            problems.append(f"{area} is {value!r}, not {passing!r}")
        if not by:
            problems.append(f"{area}.by (who reviewed) is missing")
        elif author and who(by) == who(author):
            problems.append(f"{area} was reviewed by the author ({by}): the reviewer must be someone else")
        elif by not in reviewers:
            reviewers.append(by)
        if not note:
            problems.append(f"{area}.note (the short result) is missing")
    summary = (f"review record OK for {commit[:8]}: goals and requirements met; UI, usability and security reviews "
               f"passed (reviewers: {', '.join(reviewers)}; author: {author})")
    return problems, summary


def next_build(today: str, builds: list[str]) -> str:
    if not re.fullmatch(r"20\d{6}", today):
        raise ValueError(f"today is not YYYYMMDD: {today!r}")
    nums = sorted(int(b) for b in builds if re.fullmatch(r"20\d{8}", b))
    if not nums:
        return today + "01"
    top = nums[-1]
    day, nn = str(top)[:8], top % 100
    if day > today:
        raise ValueError(f"the highest build {top} is from a later day than today ({today}): check the Mac's clock")
    if day < today:
        return today + "01"
    if nn >= 99:
        raise ValueError(f"build {top}: no build number left for today")
    return str(top + 1)


def on_ac(pmset: str) -> bool:
    return "'AC Power'" in pmset


def lid_closed(ioreg: str) -> bool:
    return re.search(r'"AppleClamshellState"\s*=\s*Yes', ioreg) is not None


def main(argv: list[str]) -> int:
    if len(argv) == 3 and argv[1] == "conf":
        try:
            conf = read_conf(Path(argv[2]), os.getuid())
        except (ConfError, UnicodeDecodeError) as e:
            print(f"release.conf: {e}", file=sys.stderr)
            return 1
        for k in sorted(conf):
            print(f"{k}\t{conf[k]}")
        return 0
    if len(argv) >= 3 and argv[1] == "next-build":
        try:
            print(next_build(argv[2], argv[3:]))
        except ValueError as e:
            print(f"build number: {e}", file=sys.stderr)
            return 1
        return 0
    if len(argv) == 2 and argv[1] == "power":
        if on_ac(sys.stdin.read()):
            return 0
        print("the Mac is not on AC power: an unattended release could stop when it sleeps", file=sys.stderr)
        return 1
    if len(argv) == 2 and argv[1] == "lid":
        if lid_closed(sys.stdin.read()):
            print("the lid is closed: keep it open for an unattended release", file=sys.stderr)
            return 1
        return 0
    if len(argv) in (4, 5) and argv[1] == "review":
        problems, summary = check_review(Path(argv[2]), argv[3], os.getuid(),
                                         Path(argv[4]) if len(argv) == 5 else None)
        if problems:
            print(f"review record of {argv[3][:8]}: " + "; ".join(problems), file=sys.stderr)
            return 1
        print(summary)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
