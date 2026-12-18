"""Tests for tool/lamaral/signing.py (FREYA_SIGNING=key profile / certificate / export checks)."""
from __future__ import annotations

import plistlib
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
LAMARAL = HERE.parent
sys.path.insert(0, str(LAMARAL))

import signing  # noqa: E402

TEAM = "HG522KG7YY"
NOW = datetime(2026, 12, 17, tzinfo=timezone.utc)
CERT = b"\x30\x82fake-der"


def store_profile(bundle="org.lamaral.wger", days=200, **over) -> dict:
    p = {
        "Name": f"Freya {bundle} App Store",
        "UUID": "00000000-0000-0000-0000-000000000001",
        "TeamIdentifier": [TEAM],
        "ExpirationDate": NOW + timedelta(days=days),
        "DeveloperCertificates": [CERT],
        "Entitlements": {"application-identifier": f"{TEAM}.{bundle}", "get-task-allow": False,
                         "beta-reports-active": True},
    }
    p.update(over)
    return p


class Profile(unittest.TestCase):
    def check(self, prof, bundle="org.lamaral.wger", cert=CERT):
        return signing.check_profile(prof, bundle, TEAM, NOW.timestamp(), cert)

    def test_store_profile_passes(self):
        uuid, name, days, problems = self.check(store_profile())
        self.assertEqual(problems, [])
        self.assertEqual((uuid, days), ("00000000-0000-0000-0000-000000000001", 200))

    def test_wrong_bundle_fails(self):
        self.assertTrue(self.check(store_profile("org.lamaral.wger.rest"))[3])

    def test_development_profile_fails(self):
        dev = store_profile(ProvisionedDevices=["abc"])
        dev["Entitlements"]["get-task-allow"] = True
        self.assertEqual(len(self.check(dev)[3]), 2)

    def test_other_team_fails(self):
        self.assertTrue(self.check(store_profile(TeamIdentifier=["ZZZZZZZZZZ"]))[3])

    def test_expired_fails(self):
        self.assertIn("expired", self.check(store_profile(days=-1))[3])

    def test_other_certificate_fails(self):
        self.assertTrue(self.check(store_profile(), cert=b"other")[3])

    def test_warning_starts_at_30_days(self):
        with tempfile.TemporaryDirectory() as d:
            for days, warned in ((30, True), (31, False)):
                f = Path(d) / "p.plist"
                f.write_bytes(plistlib.dumps(store_profile(days=days)))
                r = subprocess.run([sys.executable, str(LAMARAL / "signing.py"), "profile", str(f),
                                    "org.lamaral.wger", TEAM, "--now", str(NOW.timestamp())],
                                   capture_output=True, text=True)
                self.assertEqual("WARNING" in r.stderr, warned, days)

    def test_cli_warns_within_30_days(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "p.plist"
            f.write_bytes(plistlib.dumps(store_profile(days=10)))
            c = Path(d) / "c.der"
            c.write_bytes(CERT)
            r = subprocess.run([sys.executable, str(LAMARAL / "signing.py"), "profile", str(f), "org.lamaral.wger",
                                TEAM, "--cert-der", str(c), "--now", str(NOW.timestamp())],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("expires in 10 days", r.stderr)
            self.assertEqual(r.stdout.strip().split("\t")[2], "10")


class CertDays(unittest.TestCase):
    def test_self_signed_certificate(self):
        with tempfile.TemporaryDirectory() as d:
            pem = Path(d) / "c.pem"
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout",
                            str(Path(d) / "k.pem"), "-out", str(pem), "-days", "20", "-subj", "/CN=Freya test"],
                           check=True, capture_output=True)
            r = subprocess.run([sys.executable, str(LAMARAL / "signing.py"), "cert-days", str(pem)],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn(r.stdout.strip(), ("19", "20"))
            self.assertIn("WARNING", r.stderr)
            far = datetime.now(timezone.utc) + timedelta(days=40)
            r = subprocess.run([sys.executable, str(LAMARAL / "signing.py"), "cert-days", str(pem),
                                "--now", str(far.timestamp())], capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)


class ExportPlist(unittest.TestCase):
    def test_manual_offline_export(self):
        d = plistlib.loads(signing.export_plist(TEAM, "AB" * 20, {"org.lamaral.wger": "U1",
                                                                  "org.lamaral.wger.rest": "U2"}))
        self.assertEqual(d["signingCertificate"], "AB" * 20)
        self.assertEqual(d["destination"], "export")
        self.assertEqual(d["signingStyle"], "manual")
        self.assertEqual(d["method"], "app-store-connect")
        self.assertEqual(d["provisioningProfiles"], {"org.lamaral.wger": "U1", "org.lamaral.wger.rest": "U2"})
        self.assertTrue(d["testFlightInternalTestingOnly"])


if __name__ == "__main__":
    unittest.main()
