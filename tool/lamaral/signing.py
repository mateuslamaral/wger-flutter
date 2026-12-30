#!/usr/bin/env python3
"""Freya key-mode signing helpers for tool/lamaral/release.sh (FREYA_SIGNING=key).

No secret passes through this script: it reads decoded provisioning profiles (plists, which hold no private key)
and the public certificate, and writes the ExportOptions plist.

  signing.py profile <decoded-profile.plist> <bundle-id> <team-id> [--cert-der <file>] [--now <epoch>]
      Checks an App Store distribution profile: application-identifier == <team>.<bundle-id>, team matches, no
      device list (not development / ad hoc), get-task-allow false, not expired, and (--cert-der) it includes
      that certificate. Prints "<uuid>\\t<name>\\t<days>".
      Warns on stderr when it expires within WARN_DAYS; exit 1 on any failure (expired included).
  signing.py cert-days <pem-file> [--now <epoch>]
      Days until the certificate's notAfter (openssl). Prints the number; warns within WARN_DAYS; exit 1 if expired.
  signing.py export-plist <out> <team-id> <identity-sha1> <bundle-id>=<profile-uuid>...
      Manual-signing ExportOptions for an offline export (destination export, that identity, those profiles).
  signing.py check-dir <dir> <bundle-id>...
      The local signing folder (FREYA_SIGNING_DIR): a real folder of this user, mode 0700, outside iCloud Drive and
      Google Drive, holding exactly the item's fields as regular non-empty 0600 files of this user (no symlink, no
      other file; Finder's .DS_Store is ignored). Reads names, sizes and modes only, never the contents.
      Exit 1 with one line per problem.
  signing.py check-path <dir>
      Only the path rules of check-dir (absolute, no . or .., not inside iCloud Drive or Google Drive), for a folder
      that doesn't exist yet: signing-fill.sh runs it before any secret is written.
"""
from __future__ import annotations

import plistlib
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

WARN_DAYS = 30
DAY = 86400


def _epoch(value) -> float:
    if isinstance(value, datetime):
        if value.tzinfo is None:
            value = value.replace(tzinfo=timezone.utc)
        return value.timestamp()
    raise ValueError(f"not a date: {value!r}")


def check_profile(prof: dict, bundle_id: str, team: str, now: float,
                  cert_der: bytes | None = None) -> tuple[str, str, int, list[str]]:
    """(uuid, name, days_left, problems). problems empty = usable."""
    problems = []
    if cert_der is not None and cert_der not in (prof.get("DeveloperCertificates") or []):
        problems.append("does not include the Apple Distribution certificate from the .p12")
    ent = prof.get("Entitlements") or {}
    want_appid = f"{team}.{bundle_id}"
    if ent.get("application-identifier") != want_appid:
        problems.append(f"application-identifier is {ent.get('application-identifier')!r}, expected {want_appid!r}")
    if team not in (prof.get("TeamIdentifier") or []):
        problems.append(f"team {team} not in TeamIdentifier {prof.get('TeamIdentifier')!r}")
    if prof.get("ProvisionedDevices") or prof.get("ProvisionsAllDevices"):
        problems.append("not an App Store profile (it lists devices: development / ad hoc / enterprise)")
    if ent.get("get-task-allow") is True:
        problems.append("get-task-allow is true (development profile)")
    uuid, name = prof.get("UUID", ""), prof.get("Name", "")
    if not uuid or not name:
        problems.append("UUID or Name missing")
    try:
        days = int((_epoch(prof.get("ExpirationDate")) - now) // DAY)
    except ValueError as e:
        problems.append(str(e))
        days = -1
    if days < 0:
        problems.append("expired")
    return uuid, name, days, problems


def cert_days(pem: Path, now: float) -> int:
    out = subprocess.run(["openssl", "x509", "-noout", "-enddate", "-in", str(pem)],
                         capture_output=True, text=True, check=True).stdout.strip()
    # notAfter=Jul 23 12:05:48 2027 GMT
    stamp = out.split("=", 1)[1]
    end = datetime.strptime(stamp, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=timezone.utc)
    return int((end.timestamp() - now) // DAY)


def export_plist(team: str, identity: str, profiles: dict[str, str]) -> bytes:
    return plistlib.dumps({
        "method": "app-store-connect",
        "destination": "export",           # offline: the upload is a separate altool step
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": identity,     # SHA-1 of the temp keychain's identity: never another one
        "provisioningProfiles": dict(sorted(profiles.items())),
        "testFlightInternalTestingOnly": True,
        "manageAppVersionAndBuildNumber": False,
        "uploadSymbols": True,
    })


VALUE_FIELDS = ("asc-key-id", "asc-issuer-id", "asc-app-id", "p12-password")
FILE_FIELDS = ("AuthKey.p8", "distribution.p12")
SYNCED = ("/Library/Mobile Documents/", "/Library/CloudStorage/", "/Google Drive/", "/My Drive/")


def dir_fields(bundles: list[str]) -> list[str]:
    return [*VALUE_FIELDS, *FILE_FIELDS, *(f"{b}.mobileprovision" for b in bundles)]


def path_problems(path: Path) -> list[str]:
    if not path.is_absolute():
        return [f"{path} is not an absolute path"]
    problems = []
    if any(part in (".", "..") for part in str(path).split("/")):
        problems.append(f"{path} contains . or ..")
    if any(s in str(path) + "/" for s in SYNCED):
        problems.append(f"{path} is inside a synced folder (iCloud Drive or Google Drive)")
    return problems


def check_dir(path: Path, bundles: list[str], uid: int) -> list[str]:
    """Problems with the local signing folder; empty = usable. Never opens a file."""
    import stat
    problems = path_problems(path)
    if not path.is_absolute():
        return problems
    try:
        st = path.lstat()
    except FileNotFoundError:
        return problems + [f"{path} does not exist (run tool/lamaral/signing-fill.sh)"]
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        return problems + [f"{path} is not a real folder (symlink or file)"]
    if st.st_uid != uid:
        problems.append(f"{path} is not owned by this user")
    if stat.S_IMODE(st.st_mode) != 0o700:
        problems.append(f"{path} has mode {stat.S_IMODE(st.st_mode):o}, expected 700")
    want = dir_fields(bundles)
    have = sorted(e.name for e in path.iterdir() if e.name != ".DS_Store")
    for name in sorted(set(want) - set(have)):
        problems.append(f"missing field: {name}")
    for name in sorted(set(have) - set(want)):
        problems.append(f"unexpected entry: {name} (the folder holds the item's fields only)")
    for name in sorted(set(want) & set(have)):
        fst = (path / name).lstat()
        if not stat.S_ISREG(fst.st_mode):
            problems.append(f"{name} is not a regular file (symlink or folder)")
            continue
        if fst.st_uid != uid:
            problems.append(f"{name} is not owned by this user")
        if stat.S_IMODE(fst.st_mode) != 0o600:
            problems.append(f"{name} has mode {stat.S_IMODE(fst.st_mode):o}, expected 600")
        if fst.st_size == 0:
            problems.append(f"{name} is empty")
    return problems


def _opt(argv: list[str], flag: str) -> tuple[list[str], str | None]:
    if flag in argv:
        i = argv.index(flag)
        return argv[:i] + argv[i + 2:], argv[i + 1]
    return argv, None


def _warn(what: str, days: int) -> None:
    if 0 <= days <= WARN_DAYS:
        print(f"WARNING: {what} expires in {days} days: renew it now (runbook: Freya release signing)",
              file=sys.stderr)


def main(argv: list[str]) -> int:
    argv, now_s = _opt(argv, "--now")
    argv, cert_path = _opt(argv, "--cert-der")
    now = float(now_s) if now_s is not None else time.time()
    if len(argv) == 5 and argv[1] == "profile":
        prof = plistlib.loads(Path(argv[2]).read_bytes())
        cert = Path(cert_path).read_bytes() if cert_path else None
        uuid, name, days, problems = check_profile(prof, argv[3], argv[4], now, cert)
        for p in problems:
            print(f"signing: profile for {argv[3]}: {p}", file=sys.stderr)
        if problems:
            return 1
        _warn(f"App Store profile for {argv[3]}", days)
        print(f"{uuid}\t{name}\t{days}")
        return 0
    if len(argv) == 3 and argv[1] == "cert-days":
        days = cert_days(Path(argv[2]), now)
        if days < 0:
            print("signing: the Apple Distribution certificate has expired", file=sys.stderr)
            return 1
        _warn("the Apple Distribution certificate", days)
        print(days)
        return 0
    if len(argv) >= 6 and argv[1] == "export-plist":
        pairs = {}
        for a in argv[5:]:
            bundle, sep, uuid = a.partition("=")
            if not sep or not bundle or not uuid:
                print(f"signing: bad bundle=uuid pair {a!r}", file=sys.stderr)
                return 2
            pairs[bundle] = uuid
        Path(argv[2]).write_bytes(export_plist(argv[3], argv[4], pairs))
        return 0
    if len(argv) == 3 and argv[1] == "check-path":
        problems = path_problems(Path(argv[2]))
        for p in problems:
            print(f"signing folder: {p}", file=sys.stderr)
        return 1 if problems else 0
    if len(argv) >= 3 and argv[1] == "check-dir":
        import os
        problems = check_dir(Path(argv[2]), argv[3:], os.getuid())
        for p in problems:
            print(f"signing folder: {p}", file=sys.stderr)
        return 1 if problems else 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
