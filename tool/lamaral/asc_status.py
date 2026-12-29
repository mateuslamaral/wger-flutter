#!/usr/bin/env python3
"""After a key-mode upload: follow the build in App Store Connect until Apple has processed it and an internal
TestFlight group has it. Used by tool/lamaral/release.sh (FREYA_SIGNING=key), with the same Developer-role key.

  asc_status.py wait --key-id <id> --issuer <uuid> --p8 <AuthKey.p8> --app <apple-id> --build <number>
                     [--group <internal group name>] [--timeout <s>] [--interval <s>]

Steps: find the build (app, CFBundleVersion) → wait while processingState is PROCESSING → VALID goes on, FAILED or
INVALID stops → pick the internal group (the one named, or the only one; Apple must say isInternalGroup true) → the
build is in it if the group has access to all builds or lists the build; otherwise it is added (a Developer key may
manage internal groups) → wait until the build's internal beta state is IN_BETA_TESTING (testers can install it);
PROCESSING_EXCEPTION, MISSING_EXPORT_COMPLIANCE or EXPIRED stops.
Prints one line per change and a last line "in beta testing: …"; exit 0 then, 1 otherwise (refused build, no
group, refused call, timeout). Network errors, 429 and 5xx are retried until the timeout.

The key signs an ES256 token with `openssl dgst` (the .p8 is passed as a file path, never its contents); tokens
live 20 minutes and are renewed. FREYA_ASC_BASE may point at http://127.0.0.1:<port> for tests only.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

DEFAULT_BASE = "https://api.appstoreconnect.apple.com"
TOKEN_LIFE = 1200


class AscError(Exception):
    pass


class Retry(Exception):
    pass


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der: bytes, size: int = 32) -> bytes:
    """ECDSA signature: DER SEQUENCE { INTEGER r, INTEGER s } → r || s, each `size` bytes (JWS ES256)."""
    def length(buf: bytes, i: int) -> tuple[int, int]:
        n = buf[i]
        if n < 0x80:
            return n, i + 1
        k = n & 0x7F
        return int.from_bytes(buf[i + 1:i + 1 + k], "big"), i + 1 + k

    if not der or der[0] != 0x30:
        raise ValueError("not a DER sequence")
    _, i = length(der, 1)
    out = b""
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("not a DER integer")
        n, i = length(der, i + 1)
        v = der[i:i + n].lstrip(b"\x00")
        if len(v) > size:
            raise ValueError("integer too long")
        out += v.rjust(size, b"\x00")
        i += n
    return out


def make_token(key_id: str, issuer: str, p8: str, now: float) -> str:
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"iss": issuer, "iat": int(now), "exp": int(now) + TOKEN_LIFE, "aud": "appstoreconnect-v1"}
    signing_input = (b64url(json.dumps(header, separators=(",", ":")).encode()) + "."
                     + b64url(json.dumps(payload, separators=(",", ":")).encode()))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", p8], input=signing_input.encode(),
                         capture_output=True, check=True).stdout
    return signing_input + "." + b64url(der_to_raw(der))


class Client:
    def __init__(self, base: str, key_id: str, issuer: str, p8: str):
        self.base, self.key_id, self.issuer, self.p8 = base, key_id, issuer, p8
        self._token, self._made = "", 0.0

    def token(self) -> str:
        now = time.time()
        if not self._token or now - self._made > TOKEN_LIFE - 300:
            self._token, self._made = make_token(self.key_id, self.issuer, self.p8, now), now
        return self._token

    def call(self, method: str, path: str, query: dict | None = None, body: dict | None = None):
        url = self.base + path + ("?" + urllib.parse.urlencode(query) if query else "")
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method, headers={
            "Authorization": "Bearer " + self.token(), "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            if e.code >= 500 or e.code == 429:
                raise Retry(f"HTTP {e.code}") from None
            detail = ""
            try:
                errs = json.loads(e.read()).get("errors") or []
                detail = "; ".join(f"{x.get('title', '')}: {x.get('detail', '')}" for x in errs)
            except Exception:  # noqa: BLE001 - the status code is enough
                pass
            hint = {401: " (key ID, issuer or .p8 don't match, or the key was revoked)",
                    403: " (the key's role is not allowed this; Developer may manage internal groups only)"}
            raise AscError(f"{method} {path}: HTTP {e.code}{hint.get(e.code, '')} {detail}".strip()) from None
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            raise Retry(f"network: {e}") from None


def find_build(c: Client, app: str, build: str) -> dict | None:
    got = c.call("GET", "/v1/builds", {"filter[app]": app, "filter[version]": build, "limit": "5",
                                       "fields[builds]": "version,processingState,expired"})
    data = got.get("data") or []
    if len(data) > 1:
        raise AscError(f"{len(data)} builds numbered {build} for app {app}")
    return data[0] if data else None


def internal_group(c: Client, app: str, name: str | None) -> dict:
    got = c.call("GET", "/v1/betaGroups", {"filter[app]": app, "filter[isInternalGroup]": "true", "limit": "50",
                                           "fields[betaGroups]": "name,isInternalGroup,hasAccessToAllBuilds"})
    groups = [g for g in got.get("data") or [] if (g.get("attributes") or {}).get("isInternalGroup") is True]
    if name:
        groups = [g for g in groups if (g.get("attributes") or {}).get("name") == name]
        if len(groups) != 1:
            raise AscError(f"internal group {name!r}: found {len(groups)}")
    elif len(groups) != 1:
        raise AscError(f"{len(groups)} internal groups: name one with FREYA_TESTFLIGHT_GROUP in release.conf")
    return groups[0]


def ensure_in_group(c: Client, group: dict, build_id: str) -> str:
    attrs = group.get("attributes") or {}
    if attrs.get("hasAccessToAllBuilds"):
        return "has every build"
    gid = group["id"]
    linked = c.call("GET", f"/v1/betaGroups/{gid}/relationships/builds", {"limit": "200"})
    if any(x.get("id") == build_id for x in linked.get("data") or []):
        return "already has it"
    c.call("POST", f"/v1/betaGroups/{gid}/relationships/builds", body={"data": [{"type": "builds", "id": build_id}]})
    return "added"


BETA_DONE = "IN_BETA_TESTING"
BETA_STOP = ("PROCESSING_EXCEPTION", "MISSING_EXPORT_COMPLIANCE", "EXPIRED")


def internal_beta_state(c: Client, build_id: str) -> str:
    got = c.call("GET", f"/v1/builds/{build_id}/buildBetaDetail",
                 {"fields[buildBetaDetails]": "internalBuildState"})
    return ((got.get("data") or {}).get("attributes") or {}).get("internalBuildState") or "?"


def wait(c: Client, app: str, build: str, group: str | None, timeout: float, interval: float,
         say=print, sleep=time.sleep, clock=time.monotonic) -> None:
    end = clock() + timeout
    last = None
    grouped = None          # (group name, how) once the build is in the internal group
    while True:
        try:
            if grouped:
                beta = internal_beta_state(c, grouped[2])
                if beta != last:
                    say(f"App Store Connect: build {build} {beta}")
                    last = beta
                if beta in BETA_STOP:
                    raise AscError(f"build {build} stopped at {beta} for internal testing: see App Store Connect")
                if beta == BETA_DONE:
                    say(f"in beta testing: build {build} VALID; internal group \"{grouped[0]}\" {grouped[1]}; "
                        f"{BETA_DONE}")
                    return
                if clock() >= end:
                    raise AscError(f"build {build} not in beta testing after {int(timeout // 60)} minutes "
                                   f"(last: {last})")
                sleep(interval)
                continue
            b = find_build(c, app, build)
            state = "NOT YET LISTED" if b is None else (b.get("attributes") or {}).get("processingState", "?")
            if state != last:
                say(f"App Store Connect: build {build} {state}")
                last = state
            if state in ("FAILED", "INVALID"):
                raise AscError(f"Apple refused build {build} after the upload ({state}): see App Store Connect "
                               f"and the mail Apple sent; upload a fixed build with a new number")
            if b is not None and (b.get("attributes") or {}).get("expired"):
                raise AscError(f"build {build} is marked expired")
            if state == "VALID":
                g = internal_group(c, app, group)
                how = ensure_in_group(c, g, b["id"])
                name = (g.get("attributes") or {}).get("name", g["id"])
                say(f"processed: build {build} VALID; internal group \"{name}\" {how}")
                grouped = (name, how, b["id"])
                last = None
                continue
        except Retry as e:
            say(f"App Store Connect: {e}; trying again")
        if clock() >= end:
            raise AscError(f"build {build} not processed after {int(timeout // 60)} minutes (last: {last})")
        sleep(interval)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="asc_status.py")
    sub = ap.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("wait")
    w.add_argument("--key-id", required=True)
    w.add_argument("--issuer", required=True)
    w.add_argument("--p8", required=True)
    w.add_argument("--app", required=True)
    w.add_argument("--build", required=True)
    w.add_argument("--group")
    w.add_argument("--timeout", type=float, default=5400)
    w.add_argument("--interval", type=float, default=60)
    a = ap.parse_args(argv[1:])
    base = os.environ.get("FREYA_ASC_BASE", DEFAULT_BASE)
    if base != DEFAULT_BASE and not base.startswith("http://127.0.0.1:"):
        print("asc_status: FREYA_ASC_BASE may only point at http://127.0.0.1 (tests)", file=sys.stderr)
        return 2
    try:
        wait(Client(base, a.key_id, a.issuer, a.p8), a.app, a.build, a.group, a.timeout, a.interval,
             say=lambda m: print(m, flush=True))
    except (AscError, subprocess.CalledProcessError) as e:
        print(f"asc_status: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
