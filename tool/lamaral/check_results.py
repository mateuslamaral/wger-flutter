#!/usr/bin/env python3
"""Compare a `flutter test --file-reporter json:<path>` run with tool/lamaral/known_failures.txt.

The failing set must EQUAL the known list (freya-groundwork-PLAN.md §G3, DG6): new failures and stale entries both
fail. Names are package:test's `testStart.test.name`, used as-is (it already carries the group prefix).

usage: check_results.py <results.json> <known_failures.txt> [--root .] [--min-passed N]
"""
from __future__ import annotations

import argparse
import json
import os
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


def load_known(txt_path: Path) -> set[str]:
    out = set()
    for line in Path(txt_path).read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.lstrip().startswith("#"):
            out.add(line.rstrip("\n"))
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="check_results.py")
    ap.add_argument("results")
    ap.add_argument("known")
    ap.add_argument("--root", default=".")
    ap.add_argument("--min-passed", type=int, default=None)
    a = ap.parse_args(argv)
    failing, passed, failed, skipped = load_results(Path(a.results), Path(a.root).resolve())
    known = load_known(Path(a.known))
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
    if a.min_passed is not None and passed < a.min_passed:
        ok = False
        print(f"PASS FLOOR: passed {passed} < min {a.min_passed}")
    if ok:
        print(f"known-failures OK ({len(known)})")
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
