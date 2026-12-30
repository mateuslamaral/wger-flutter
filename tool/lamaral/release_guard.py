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
  release_guard.py intent-text <file>...
      App Store processing rejects App Intent texts that name Apple's brands (ITMS-90626 "Invalid Siri Support",
      build 2026122801: "App Intent description '...' cannot contain 'apple'"). In every given .swift file that
      imports AppIntents, each string literal (titles, descriptions, parameters, display representations, dialogs,
      shortcut phrases) must not contain Apple, Siri or an Apple product/OS name as a word; for every given
      .xcstrings catalog, the localizations of those literals' keys are checked too. Exit 1 with one line per hit.
  release_guard.py screen-lock [--ioreg-file <plist>]
      Signing needs the Mac's screen unlocked: a locked screen hides Xcode's sign-in from xcodebuild ("No Accounts",
      both failed exports of 2026-12-28/29) and keeps 1Password from answering in key mode. Reads the console
      session from `ioreg -n Root -d1 -a` (or <plist>, for tests). Locked: exit 1 with the reason. Unlocked: exit 0.
      Unreadable: a warning, exit 0 (the release goes on; the signing step reports its own error).
      Key mode reading the local signing folder (FREYA_SIGNING_DIR) needs neither, so release.sh skips it there.
  release_guard.py screen-state [--ioreg-file <plist>]
      Prints "locked", "unlocked" or "unknown" for the release log (proof that a run signed with the screen locked).
      Always exit 0.
"""
from __future__ import annotations

import os
import plistlib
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


# ITMS-90626 (build 2026122801). Apple publishes no list; this is a conservative one: the company, Siri and the
# product/OS names (Apple trademark guidelines). Whole words, any case. "relógio" is how our texts say watch.
INTENT_TERMS = re.compile(r"\b(apple|siri|iphone|ipad|ipod|watchos|ios|ipados|macos|mac|airpods|homepod|"
                          r"apple\s*watch|healthkit|facetime|imessage|carplay)\b", re.IGNORECASE)
_SWIFT_TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\\n]|\\.)*"', re.DOTALL)


# A file holds intent texts if it imports AppIntents or uses intent types (snippets appended by patches carry no
# imports). Literals with no space that look like a URL or a reverse-DNS id are identifiers, not texts.
_INTENT_FILE = re.compile(r"^\s*import AppIntents\b|\b(AppIntent|AppEnum|AppEntity|AppShortcut|IntentDescription|"
                          r"StartWorkoutIntent|WidgetConfigurationIntent|LocalizedStringResource)\b", re.MULTILINE)
_NOT_TEXT = re.compile(r"^(?:[a-z][a-z0-9+.-]*://\S*|[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+)$")


def swift_literals(text: str) -> list[str]:
    """String literals of a Swift source, comments skipped (single-line literals only, as our intent files use)."""
    return [m.group(0)[1:-1] for m in _SWIFT_TOKEN.finditer(text) if m.group(0).startswith('"')]


def intent_text_hits(paths: list[Path]) -> list[str]:
    import json
    hits: list[str] = []
    keys: set[str] = set()
    for p in paths:
        if p.suffix != ".swift":
            continue
        text = p.read_text(errors="replace")
        if not _INTENT_FILE.search(text):
            continue
        if '"""' in text:
            hits.append(f"{p}: multi-line string literal in an App Intent file (not checkable; use single-line texts)")
        for lit in swift_literals(text):
            if _NOT_TEXT.match(lit):
                continue
            keys.add(lit)
            m = INTENT_TERMS.search(lit)
            if m:
                hits.append(f"{p}: '{lit}' contains '{m.group(0)}'")
    for p in paths:
        if p.suffix != ".xcstrings":
            continue
        strings = json.loads(p.read_text()).get("strings", {})
        for key, entry in strings.items():
            if key not in keys:
                continue
            for lang, loc in (entry.get("localizations") or {}).items():
                value = (loc.get("stringUnit") or {}).get("value", "")
                m = INTENT_TERMS.search(value)
                if m:
                    hits.append(f"{p} [{lang}] '{key}' → '{value}' contains '{m.group(0)}'")
    return hits


# Identifier fields of extract.actionsdata (type names, protocol ids, versions): never shown to people.
_METADATA_IDS = {"identifier", "fullyQualifiedTypeName", "mangledTypeName", "mangledTypeNameByBundleIdentifier",
                 "systemProtocols", "systemProtocolDefaults", "typeSpecificMetadata", "name", "introducedVersion",
                 "generator", "version", "toolsVersion", "bundleIdentifier", "valueType", "typeName"}


def _metadata_texts(o, parent: str = ""):
    """Every string that can be shown to people: all strings except those under identifier fields."""
    if parent in _METADATA_IDS:
        return
    if isinstance(o, dict):
        for k, v in o.items():
            yield from _metadata_texts(v, k)
    elif isinstance(o, list):
        for v in o:
            yield from _metadata_texts(v, parent)
    elif isinstance(o, str) and not _NOT_TEXT.match(o):
        yield o


def intent_metadata_hits(archive: Path) -> tuple[list[str], int]:
    import json
    hits: list[str] = []
    files = sorted(archive.rglob("Metadata.appintents/extract.actionsdata"))
    for f in files:
        for text in _metadata_texts(json.loads(f.read_text(errors="replace"))):
            m = INTENT_TERMS.search(text)
            if m:
                hits.append(f"{f.relative_to(archive)}: '{text}' contains '{m.group(0)}'")
    return hits, len(files)


SCREEN_LOCKED = ("the Mac's screen is locked: signing can't reach Xcode's sign-in (account mode) or 1Password "
                 "(key mode). Unlock it, stay at the Mac, and run again")


def screen_locked(ioreg_plist: bytes) -> bool | None:
    """True = locked, False = unlocked, None = can't tell. macOS sets CGSSessionScreenIsLocked on the console
    session while the screen is locked and leaves it out (or false) otherwise."""
    try:
        root = plistlib.loads(ioreg_plist)
    except Exception:  # noqa: BLE001 - any parse failure means "can't tell"
        return None
    users = root.get("IOConsoleUsers") if isinstance(root, dict) else None
    if not isinstance(users, list):
        return None
    console = [u for u in users if isinstance(u, dict) and u.get("kCGSSessionOnConsoleKey") is True]
    if len(console) != 1:
        return None
    value = console[0].get("CGSSessionScreenIsLocked", False)
    return value if isinstance(value, bool) else None


def _ioreg_root() -> bytes:
    try:
        return subprocess.run(["ioreg", "-n", "Root", "-d1", "-a"], capture_output=True, check=True,
                              timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return b""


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
    if len(argv) == 3 and argv[1] == "intent-metadata":
        hits, n = intent_metadata_hits(Path(argv[2]))
        for h in hits:
            print(f"release guard: App Intent text names an Apple brand (ITMS-90626): {h}", file=sys.stderr)
        if n == 0:
            print("release guard: no Metadata.appintents in the archive (expected app, widget and watch)", file=sys.stderr)
            return 1
        if not hits:
            print(f"intent texts OK ({n} metadata files)")
        return 1 if hits else 0
    if len(argv) >= 3 and argv[1] == "intent-text":
        files = [Path(a) for a in argv[2:] if a]
        if not any(f.suffix == ".swift" for f in files):
            print("release guard: intent-text got no Swift files", file=sys.stderr)
            return 1
        hits = intent_text_hits(files)
        for h in hits:
            print(f"release guard: App Intent text names an Apple brand (ITMS-90626): {h}", file=sys.stderr)
        return 1 if hits else 0
    if len(argv) == 5 and argv[1] == "ipa-fresh":
        reason = ipa_fresh(Path(argv[2]).read_text(errors="replace"), Path(argv[3]), float(argv[4]))
        if reason:
            print(f"release guard: {reason}", file=sys.stderr)
            return 1
        print("IPA fresh OK")
        return 0
    if len(argv) in (2, 4) and argv[1] == "screen-state" and (len(argv) == 2 or argv[2] == "--ioreg-file"):
        locked = screen_locked(Path(argv[3]).read_bytes() if len(argv) == 4 else _ioreg_root())
        print({True: "locked", False: "unlocked", None: "unknown"}[locked])
        return 0
    if len(argv) in (2, 4) and argv[1] == "screen-lock" and (len(argv) == 2 or argv[2] == "--ioreg-file"):
        locked = screen_locked(Path(argv[3]).read_bytes() if len(argv) == 4 else _ioreg_root())
        if locked is None:
            print("WARNING: could not read whether the Mac's screen is locked; going on", file=sys.stderr)
            return 0
        if locked:
            print(f"release guard: {SCREEN_LOCKED}", file=sys.stderr)
            return 1
        print("screen unlocked OK")
        return 0
    if len(argv) == 3 and argv[1] == "export-started":
        text = Path(argv[2]).read_text(errors="replace") if os.path.exists(argv[2]) else ""
        return 0 if export_started(text) else 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
