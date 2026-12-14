#!/usr/bin/env python3
"""Drift guard for the patched (never committed) Freya tree (health repo runbooks/freya-groundwork-PLAN.md, G
implementation review B2).

The manifest is every file an apply writes: the shell-identity paths (pbxproj, Info.plist, fastlane Appfile, every
file of the AppIcon set), every patchlib target, lib/lamaral/feature_roster.dart and tool/lamaral/.arb_applied.
A file-sync client (the repo lives in a Google-Drive-synced folder) or a stray tool can write any of them back
between apply and `flutter build ipa`; the hashes catch that.

CLI:
  manifest.py files                 the manifest, one path per line
  manifest.py hash                  "<sha256>  <path>" per manifest file ("-" for a missing file)
  manifest.py check <hash-file>     exit 1 and list every path whose hash differs from <hash-file>
  manifest.py arb-check             every .arb_applied line (lang, key) differs from HEAD in lib/l10n/app_<lang>.arb

Stdlib only, Python >= 3.9.
"""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import patchlib  # noqa: E402

ROOT = HERE.parents[1]
SHELL_TARGETS = ("ios/Runner.xcodeproj/project.pbxproj", "ios/Runner/Info.plist", "ios/fastlane/Appfile")
ICON_DIR = "ios/Runner/Assets.xcassets/AppIcon.appiconset"


def files(root: Path = ROOT) -> list[str]:
    out = set(SHELL_TARGETS)
    icon_dir = root / ICON_DIR
    if icon_dir.is_dir():
        out.update(str(p.relative_to(root)) for p in icon_dir.iterdir() if p.is_file())
    out.update(patchlib.run(root, mode="targets").targets)
    out.add(patchlib.ROSTER_PATH)
    out.add(patchlib.ARB_APPLIED_PATH)
    return sorted(out)


def hashes(root: Path = ROOT) -> dict[str, str]:
    out = {}
    for rel in files(root):
        p = root / rel
        out[rel] = hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else "-"
    return out


def read_hash_file(path: Path) -> dict[str, str]:
    out = {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if line.strip():
            digest, rel = line.split("  ", 1)
            out[rel] = digest
    return out


def drift(saved: dict[str, str], now: dict[str, str]) -> list[str]:
    return sorted(rel for rel in set(saved) | set(now) if saved.get(rel) != now.get(rel))


def arb_problems(root: Path = ROOT) -> list[str]:
    applied = root / patchlib.ARB_APPLIED_PATH
    if not applied.is_file():
        return [f"{patchlib.ARB_APPLIED_PATH} missing (run apply-identity.sh)"]
    problems = []
    cache: dict[str, tuple[dict, dict]] = {}
    for n, line in enumerate(applied.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) != 3:
            problems.append(f".arb_applied:{n}: malformed line {line!r}")
            continue
        lang, key, _feature = parts
        rel = f"lib/l10n/app_{lang}.arb"
        if rel not in cache:
            try:
                work = json.loads((root / rel).read_text(encoding="utf-8"))
                head = json.loads(subprocess.run(["git", "show", f"HEAD:{rel}"], cwd=root, check=True,
                                                 capture_output=True, text=True).stdout)
            except (OSError, ValueError, subprocess.CalledProcessError) as e:
                problems.append(f"{rel}: cannot read ({e})")
                cache[rel] = ({}, {})
                continue
            cache[rel] = (work, head)
        work, head = cache[rel]
        if not work and not head:
            continue
        if key not in work:
            problems.append(f"{rel}: {key} missing")
        elif work.get(key) == head.get(key):
            # Every applied ARB edit changes upstream's value (patchlib refuses no-op edits), so equal = lost.
            problems.append(f"{rel}: {key} has upstream's value (our edit is gone)")
    return problems


def main(argv: list[str]) -> int:
    if not argv or argv[0] not in ("files", "hash", "check", "arb-check"):
        print(__doc__.split("CLI:")[1].split("Stdlib")[0].rstrip(), file=sys.stderr)
        return 2
    cmd = argv[0]
    if cmd == "files":
        print("\n".join(files()))
        return 0
    if cmd == "hash":
        for rel, digest in hashes().items():
            print(f"{digest}  {rel}")
        return 0
    if cmd == "check":
        if len(argv) != 2:
            print("usage: manifest.py check <hash-file>", file=sys.stderr)
            return 2
        bad = drift(read_hash_file(Path(argv[1])), hashes())
        if bad:
            print(f"MANIFEST DRIFT since {argv[1]} ({len(bad)} file(s) changed after apply):")
            for rel in bad:
                print(f"  {rel}")
            return 1
        print(f"manifest unchanged ({argv[1]})")
        return 0
    problems = arb_problems()
    if problems:
        print("ARB check FAILED:")
        for p in problems:
            print(f"  {p}")
        return 1
    n = sum(1 for l in (ROOT / patchlib.ARB_APPLIED_PATH).read_text(encoding="utf-8").splitlines() if l.strip())
    print(f"ARB check OK ({n} applied edits present)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
