#!/usr/bin/env python3
"""Freya release guards for tool/lamaral/release.sh (implementation review R1, build 09).

  release_guard.py ipa-fresh <flutter-build-log> <ipa> <start-epoch>
      exit 0 only if `flutter build ipa` reported "Built IPA to" AND <ipa> exists with an mtime after <start-epoch>.
      `flutter build ipa` exits 0 even when its IPA export fails (it logs `error: exportArchive …` and keeps the
      archive): a stale IPA from an earlier build must never pass as this build's.
  release_guard.py export-started <xcodebuild-export-log>
      exit 1 when the log proves the export failed BEFORE anything could be uploaded (account / signing errors,
      no upload activity); exit 0 otherwise (the upload may have started: keep the tag, check App Store Connect).
  release_guard.py upload-started <altool-upload-log>
      Same contract for `xcrun altool --upload-package` (FREYA_SIGNING=key): exit 1 only when the log shows an
      authentication / authorization refusal and no transfer activity.
  release_guard.py no-asc-key <file>...
      Security review W-F10, amended for FREYA_SIGNING=key: the release tooling may pass an App Store Connect key
      only through variables filled at runtime from the password manager. Fails on any literal key material: a key
      file name with its ID, a literal --api-key / --api-issuer value, a UUID (issuer IDs are UUIDs), a private-key
      block, password or --auth-string authentication, and xcodebuild's -authenticationKey* upload path (the upload
      is altool, after an offline export).
  release_guard.py no-signing-files
      Fails when git tracks a signing secret anywhere in the repository: *.p8, *.p12, *.pfx, *.mobileprovision,
      *.provisionprofile, *.cer, *.certSigningRequest, AuthKey_* or a key-ID file, or any file holding a
      private-key block. Run from the repository root.
  release_guard.py no-signing-history <rev-range>
      The same check over every commit in <rev-range> (e.g. origin/lamaral..HEAD): a secret added in one commit and
      deleted in a later one would still be published by the push.
"""
from __future__ import annotations

import os
import re
import subprocess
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


# altool refusals that happen before any byte is sent: bad key, wrong issuer, role not allowed, no such app.
# Calibrated on real altool 27.10.4 output (tests/fixtures/altool-*.txt, fake key, 2026-12-17/18): auth refusals,
# and argument / file / package / app-lookup errors that stop altool before any transfer.
ALTOOL_PRE_UPLOAD = re.compile(
    r"NOT_AUTHORIZED|failed to authenticate|auth issue|credentials are missing or invalid|"
    r"Unable to find Apple ID|File not found|Verify the file path|FailedToExpandPackage|Expected --\S+ argument|"
    r"Unknown (option|argument)|Missing (required )?(option|argument)|"
    r"Authentication failed|Unable to authenticate|\b401\b|\b403\b|FORBIDDEN|"
    r"ENTITY_ERROR\.NOT_FOUND|Could not find (the )?(private key|AuthKey)|Failed to (load|read) (the )?(private key|p8)",
    re.IGNORECASE,
)
# --show-progress lines and anything that means a transfer or a delivery exists. Unknown output counts as started.
ALTOOL_ACTIVITY = re.compile(r"UPLOAD SUCCEEDED|Uploaded |\bbytes\b|Transferring|progress|\d+(\.\d+)? ?%|"
                             r"delivery[- ]?(id|uuid)|package.*(upload|deliver)", re.IGNORECASE)


def upload_started(log_text: str) -> bool:
    """False only when the altool log shows a pre-upload auth refusal and no transfer activity."""
    lines = log_text.splitlines()
    if not any(ALTOOL_PRE_UPLOAD.search(l) for l in lines):
        return True
    return any(ALTOOL_ACTIVITY.search(l) and not ALTOOL_PRE_UPLOAD.search(l) for l in lines)


# Security review W-F10 (amended for FREYA_SIGNING=key): literal key material in the release tooling fails the
# release. Variables ("$KEY_ID", "$P8") are allowed; their values come from the password manager at runtime.
ASC_KEY_RE = re.compile(
    r"AuthKey_[A-Z0-9]{6,}\.p8"                                   # a key file named with its key ID
    r"|--api-?key[ =]+['\"]?[A-Z0-9]{6,}"                          # literal --api-key / --apiKey value
    r"|--api-?issuer[ =]+['\"]?[0-9a-f]{8}-"                       # literal issuer ID
    r"|\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"  # any UUID
    r"|BEGIN (EC |ENCRYPTED |RSA )?PRIVATE KEY"
    r"|--auth-string|--username|--app-password|--password"
    r"|-authenticationKey(Path|ID|IssuerID)"
    r"|APP_STORE_CONNECT_API_KEY",
    re.IGNORECASE,
)
ALTOOL_PASSWORD_RE = re.compile(r"altool.*\s-(u|p)\s")    # short forms of --username / --password


def asc_key_hits(paths: list[Path]) -> list[str]:
    hits = []
    for p in paths:
        for n, line in enumerate(p.read_text(errors="replace").splitlines(), 1):
            if ((ASC_KEY_RE.search(line) or ALTOOL_PASSWORD_RE.search(line))
                    and "ASC_KEY_RE" not in line and "asc_key_hits" not in line):
                hits.append(f"{p}:{n}: {line.strip()}")
    return hits


SIGNING_FILE_RE = re.compile(
    r"\.(p8|p12|pfx|mobileprovision|provisionprofile|cer|certSigningRequest|keychain|keychain-db)"
    r"(\.(b64|base64|enc|gpg|age|asc|txt|bak))?$"
    r"|(^|/)AuthKey([_.][^/]*)?$"
    r"|(^|/)(asc|api)[-_]?key[-_]?id[^/]*$",
    re.IGNORECASE,
)
PRIVATE_KEY_BLOCK = r"-----BEGIN (EC |ENCRYPTED |RSA )?PRIVATE KEY-----"


def signing_file_hits(tracked: list[str], with_key_block: list[str]) -> list[str]:
    hits = [f"{t}: signing file" for t in tracked if SIGNING_FILE_RE.search(t)]
    hits += [f"{t}: holds a private-key block" for t in with_key_block]
    return hits


def history_hits(rev_range: str) -> list[str]:
    added = _git_lines("log", "-z", "--no-renames", "-m", "--diff-filter=A", "--name-only", "--format=",
                       rev_range)
    hits = [f"{h} (in {rev_range})" for h in signing_file_hits(sorted({a.strip() for a in added if a.strip()}), [])]
    shas = _git_lines("log", "-z", "--format=%h", "-G", PRIVATE_KEY_BLOCK, rev_range)
    hits += [f"commit {c.strip()} adds or removes a private-key block" for c in shas if c.strip()]
    return hits


def _git_lines(*args: str) -> list[str]:
    r = subprocess.run(["git", *args], capture_output=True)
    if r.returncode not in (0, 1):           # git grep: 1 = no match
        raise RuntimeError(f"git {' '.join(args)} failed: {r.stderr.decode(errors='replace').strip()}")
    return [x for x in r.stdout.decode(errors="replace").split("\0") if x]


def main(argv: list[str]) -> int:
    if len(argv) == 2 and argv[1] == "no-signing-files":
        hits = signing_file_hits(_git_lines("ls-files", "-z"),
                                 _git_lines("grep", "-l", "-z", "-I", "-E", "-e", PRIVATE_KEY_BLOCK, "--", "."))
        for h in hits:
            print(f"release guard: tracked signing secret: {h}", file=sys.stderr)
        return 1 if hits else 0
    if len(argv) == 3 and argv[1] == "no-signing-history":
        hits = history_hits(argv[2])
        for h in hits:
            print(f"release guard: signing secret in history: {h}", file=sys.stderr)
        return 1 if hits else 0
    if len(argv) == 3 and argv[1] == "upload-started":
        text = Path(argv[2]).read_text(errors="replace") if os.path.exists(argv[2]) else ""
        return 0 if upload_started(text) else 1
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
