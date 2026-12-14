#!/usr/bin/env python3
"""Compare a `flutter test --file-reporter json:<path>` run with tool/lamaral/known_failures.txt.

The failing set must EQUAL the known list (freya-groundwork-PLAN.md §G3, DG6): new failures and stale entries both
fail. Names are package:test's `testStart.test.name`, used as-is (it already carries the group prefix).

Each known entry is `<file>::<test name>::expect=<substring>`. The substring must occur in that test's error and print
output (whitespace runs collapsed on both sides), so a known test that starts failing for ANOTHER reason is caught
("WRONG REASON"). An entry without `::expect=` is rejected.

usage: check_results.py <results.json> <known_failures.txt> [--root .] [--min-passed N] [--max-skipped N]
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path


def _rel(path: str, root: Path) -> str:
    p = path[len("file://"):] if path.startswith("file://") else path
    try:
        return os.path.relpath(p, str(root)) if os.path.isabs(p) else p
    except ValueError:
        return p


def load_results(json_path: Path, root: Path) -> tuple[set[str], int, int, int]:
    """Returns (failing "file::name", passed, failed, skipped)."""
    suites: dict[int, str] = {}
    tests: dict[int, tuple[str, int]] = {}
    failing: set[str] = set()
    passed = failed = skipped = 0
    for raw in Path(json_path).read_text(encoding="utf-8").splitlines():
        if not raw.strip():
            continue
        try:
            e = json.loads(raw)
        except ValueError:
            continue
        t = e.get("type")
        if t == "suite":
            suites[e["suite"]["id"]] = e["suite"].get("path") or ""
        elif t == "testStart":
            tests[e["test"]["id"]] = (e["test"]["name"], e["test"].get("suiteID", -1))
        elif t == "testDone":
            if e.get("hidden"):
                continue
            name, sid = tests.get(e["testID"], (f"<unknown test {e['testID']}>", -1))
            file = _rel(suites.get(sid, ""), root)
            if name.startswith("loading "):
                name = "loading " + _rel(name[len("loading "):], root)
            if e.get("skipped"):
                skipped += 1
            elif e.get("result") in ("failure", "error"):
                failed += 1
                failing.add(f"{file}::{name}")
            else:
                passed += 1
    return failing, passed, failed, skipped


EXPECT_SEP = "::expect="


def _squash(s: str) -> str:
    return re.sub(r"\s+", " ", s).strip()


def load_messages(json_path: Path, root: Path) -> dict[str, str]:
    """"file::name" -> every error and print message of that test, joined (whitespace collapsed)."""
    suites: dict[int, str] = {}
    tests: dict[int, tuple[str, int]] = {}
    msgs: dict[int, list[str]] = {}
    for raw in Path(json_path).read_text(encoding="utf-8").splitlines():
        if not raw.strip():
            continue
        try:
            e = json.loads(raw)
        except ValueError:
            continue
        t = e.get("type")
        if t == "suite":
            suites[e["suite"]["id"]] = e["suite"].get("path") or ""
        elif t == "testStart":
            tests[e["test"]["id"]] = (e["test"]["name"], e["test"].get("suiteID", -1))
        elif t == "error":
            msgs.setdefault(e.get("testID"), []).append(str(e.get("error", "")))
        elif t == "print":
            msgs.setdefault(e.get("testID"), []).append(str(e.get("message", "")))
    out: dict[str, str] = {}
    for tid, parts in msgs.items():
        if tid not in tests:
            continue
        name, sid = tests[tid]
        file = _rel(suites.get(sid, ""), root)
        if name.startswith("loading "):
            name = "loading " + _rel(name[len("loading "):], root)
        out[f"{file}::{name}"] = _squash("\n".join(parts))
    return out


def load_known_entries(txt_path: Path) -> dict[str, str | None]:
    """"file::name" -> expected substring (None when the line has no ::expect=)."""
    out: dict[str, str | None] = {}
    for line in Path(txt_path).read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        line = line.rstrip("\n")
        if EXPECT_SEP in line:
            key, expect = line.rsplit(EXPECT_SEP, 1)
            out[key] = expect
        else:
            out[line] = None
    return out


def load_known(txt_path: Path) -> set[str]:
    return set(load_known_entries(txt_path))


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="check_results.py")
    ap.add_argument("results")
    ap.add_argument("known")
    ap.add_argument("--root", default=".")
    ap.add_argument("--min-passed", type=int, default=None)
    ap.add_argument("--max-skipped", type=int, default=None)
    a = ap.parse_args(argv)
    root = Path(a.root).resolve()
    failing, passed, failed, skipped = load_results(Path(a.results), root)
    entries = load_known_entries(Path(a.known))
    known = set(entries)
    messages = load_messages(Path(a.results), root)
    print(f"passed {passed}  failed {failed}  skipped {skipped}")
    ok = True
    unexpected = sorted(failing - known)
    stale = sorted(known - failing)
    if unexpected:
        ok = False
        print("UNEXPECTED failures (fix or explain):")
        for n in unexpected:
            print(f"  {n}")
    if stale:
        ok = False
        print("STALE known failures (now pass — remove the line):")
        for n in stale:
            print(f"  {n}")
    missing = sorted(k for k, v in entries.items() if not v)
    if missing:
        ok = False
        print(f"MISSING {EXPECT_SEP}<substring> (every known failure states why it fails):")
        for n in missing:
            print(f"  {n}")
    wrong = sorted(k for k, v in entries.items()
                   if v and k in failing and _squash(v) not in messages.get(k, ""))
    if wrong:
        ok = False
        print("WRONG REASON (fails, but without the expected message — read why):")
        for n in wrong:
            print(f"  {n}  (expected: {entries[n]!r})")
    if a.min_passed is not None and passed < a.min_passed:
        ok = False
        print(f"PASS FLOOR: passed {passed} < min {a.min_passed}")
    if a.max_skipped is not None and skipped > a.max_skipped:
        ok = False
        print(f"SKIP CEILING: skipped {skipped} > max {a.max_skipped}")
    if ok:
        print(f"known-failures OK ({len(known)})")
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
