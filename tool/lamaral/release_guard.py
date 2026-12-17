#!/usr/bin/env python3
"""Freya release guards for tool/lamaral/release.sh (implementation review R1, build 09).

  release_guard.py ipa-fresh <flutter-build-log> <ipa> <start-epoch>
      exit 0 only if `flutter build ipa` reported "Built IPA to" AND <ipa> exists with an mtime after <start-epoch>.
      `flutter build ipa` exits 0 even when its IPA export fails (it logs `error: exportArchive …` and keeps the
      archive): a stale IPA from an earlier build must never pass as this build's.
  release_guard.py export-started <xcodebuild-export-log>
      exit 1 when the log proves the export failed BEFORE anything could be uploaded (account / signing errors,
      no upload activity); exit 0 otherwise (the upload may have started: keep the tag, check App Store Connect).
"""
from __future__ import annotations

import os
import re
import sys
from pathlib import Path

BUILT_IPA = re.compile(r"Built IPA to ")
# xcodebuild -exportArchive failures that happen before any upload: no account, no certificate, no profile.
PRE_UPLOAD = re.compile(
    r"error: exportArchive:? .*(No Accounts|No signing certificate|No profiles? for|requires a provisioning profile"
    r"|doesn't include signing certificate|No Team Found|account .* not (found|available))",
    re.IGNORECASE,
)
UPLOAD_ACTIVITY = re.compile(r"upload|EXPORT SUCCEEDED|Uploaded ", re.IGNORECASE)


def ipa_fresh(log_text: str, ipa: Path, start_epoch: float) -> str | None:
    """None when fresh, else the reason."""
    if not BUILT_IPA.search(log_text):
        errors = sorted({l.strip() for l in log_text.splitlines() if "error: exportArchive" in l})
        detail = ("; ".join(errors)) if errors else "no 'Built IPA to' line"
        return f"flutter build ipa did not build an IPA ({detail})"
    if not ipa.is_file():
        return f"{ipa} missing"
    if ipa.stat().st_mtime <= start_epoch:
        return f"{ipa} is older than this build (stale IPA)"
    return None


def export_started(log_text: str) -> bool:
    """False only when the log shows a pre-upload signing/account failure and no upload activity."""
    lines = log_text.splitlines()
    if not any(PRE_UPLOAD.search(l) for l in lines):
        return True
    activity = [l for l in lines if UPLOAD_ACTIVITY.search(l) and not PRE_UPLOAD.search(l)]
    return bool(activity)


# Security review W-F10: the health project never uses an App Store Connect API key (uploads go through the
# Xcode-signed-in account). Any trace of one in the release tooling fails the release.
ASC_KEY_RE = re.compile(r"AuthKey_[A-Z0-9]+\.p8|-authenticationKey(Path|ID|IssuerID)|--apiKey|--apiIssuer|"
                        r"APP_STORE_CONNECT_API_KEY|asc_key", re.IGNORECASE)


def asc_key_hits(paths: list[Path]) -> list[str]:
    hits = []
    for p in paths:
        for n, line in enumerate(p.read_text(errors="replace").splitlines(), 1):
            if ASC_KEY_RE.search(line) and "ASC_KEY_RE" not in line and "asc_key_hits" not in line:
                hits.append(f"{p}:{n}: {line.strip()}")
    return hits


def main(argv: list[str]) -> int:
    if len(argv) >= 3 and argv[1] == "no-asc-key":
        hits = asc_key_hits([Path(a) for a in argv[2:]])
        for h in hits:
            print(f"release guard: App Store Connect key reference (W-F10): {h}", file=sys.stderr)
        return 1 if hits else 0
    if len(argv) == 5 and argv[1] == "ipa-fresh":
        reason = ipa_fresh(Path(argv[2]).read_text(errors="replace"), Path(argv[3]), float(argv[4]))
        if reason:
            print(f"release guard: {reason}", file=sys.stderr)
            return 1
        print("IPA fresh OK")
        return 0
    if len(argv) == 3 and argv[1] == "export-started":
        text = Path(argv[2]).read_text(errors="replace") if os.path.exists(argv[2]) else ""
        return 0 if export_started(text) else 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
