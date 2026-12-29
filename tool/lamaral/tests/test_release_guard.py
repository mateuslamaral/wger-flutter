"""Tests for tool/lamaral/release_guard.py and its use in release.sh (implementation review R1, build 09)."""
from __future__ import annotations

import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
LAMARAL = HERE.parent
sys.path.insert(0, str(LAMARAL))

import release_guard  # noqa: E402

# From the build-09 pre-review dry run (release-dry-run.log): the archive was built, the IPA export failed, and
# `flutter build ipa` still exited 0 — an IPA from an earlier build was left in build/ios/ipa.
FAILED_EXPORT = """Xcode archive done.                                         79.5s
✓ Built build/ios/archive/Runner.xcarchive (230.1MB)
Building App Store IPA...                                        1,096ms
Encountered error while creating the IPA:
error: exportArchive No Accounts
error: exportArchive No signing certificate "iOS Distribution" found

Try distributing the app in Xcode:
  open /x/build/ios/archive/Runner.xcarchive
"""
GOOD_BUILD = """Building App Store IPA...                                          49.2s
✓ Built IPA to build/ios/ipa (35.2MB)
To upload to the App Store either:
"""


class IpaFresh(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.ipa = Path(self.dir.name) / "wger.ipa"

    def tearDown(self):
        self.dir.cleanup()

    def test_stale_ipa_after_failed_export_is_refused(self):
        self.ipa.write_bytes(b"old")
        os.utime(self.ipa, (time.time() - 3600, time.time() - 3600))
        reason = release_guard.ipa_fresh(FAILED_EXPORT, self.ipa, time.time() - 60)
        self.assertIsNotNone(reason)
        self.assertIn("No Accounts", reason)
        self.assertIn('No signing certificate "iOS Distribution" found', reason)

    def test_built_line_but_stale_file_is_refused(self):
        self.ipa.write_bytes(b"old")
        start = time.time()
        os.utime(self.ipa, (start - 10, start - 10))
        self.assertIn("stale", release_guard.ipa_fresh(GOOD_BUILD, self.ipa, start))

    def test_built_line_but_missing_file_is_refused(self):
        self.assertIn("missing", release_guard.ipa_fresh(GOOD_BUILD, self.ipa, time.time()))

    def test_fresh_ipa_passes(self):
        start = time.time() - 120
        self.ipa.write_bytes(b"new")
        self.assertIsNone(release_guard.ipa_fresh(GOOD_BUILD, self.ipa, start))

    def test_cli_exit_codes(self):
        log = Path(self.dir.name) / "build.log"
        log.write_text(FAILED_EXPORT)
        self.ipa.write_bytes(b"x")
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "ipa-fresh", str(log), str(self.ipa),
                            str(time.time() - 60)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 1, r.stderr)
        log.write_text(GOOD_BUILD)
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "ipa-fresh", str(log), str(self.ipa),
                            str(time.time() - 60)], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


class ExportStarted(unittest.TestCase):
    def test_signing_failure_before_upload_did_not_start(self):
        log = "error: exportArchive No Accounts\nerror: exportArchive No signing certificate \"iOS Distribution\" found\n** EXPORT FAILED **\n"
        self.assertFalse(release_guard.export_started(log))

    def test_unknown_failure_counts_as_started(self):
        self.assertTrue(release_guard.export_started("error: something odd\n** EXPORT FAILED **\n"))
        self.assertTrue(release_guard.export_started(""))

    def test_signing_error_with_upload_activity_counts_as_started(self):
        log = "Uploading package to the App Store...\nerror: exportArchive No signing certificate \"x\" found\n"
        self.assertTrue(release_guard.export_started(log))


class ReleaseScript(unittest.TestCase):
    """release.sh wires the guards in the right places (R1)."""

    @classmethod
    def setUpClass(cls):
        cls.src = (LAMARAL / "release.sh").read_text()

    def pos(self, needle: str) -> int:
        i = self.src.find(needle)
        self.assertGreaterEqual(i, 0, f"release.sh lacks: {needle}")
        return i

    def test_old_outputs_deleted_before_the_build(self):
        rm = self.pos("rm -rf build/ios/ipa build/ios/archive")
        start = self.pos("BUILD_START=$(date +%s)")
        build = self.pos('"$FLUTTER" build ipa --release --build-number="$B" 2>&1 | tee "$BUILD_LOG"')
        self.assertLess(rm, start)
        self.assertLess(start, build)

    def test_fresh_ipa_required_not_just_present(self):
        self.pos('release_guard.py ipa-fresh "$BUILD_LOG" build/ios/ipa/wger.ipa "$BUILD_START"')
        self.assertNotIn("[ -f build/ios/ipa/wger.ipa ] || die", self.src)

    def test_signing_failure_before_upload_removes_the_tag(self):
        keep = self.pos("TAG_KEEP=1 ")
        guard = self.pos('release_guard.py export-started "$UPLOAD_LOG"')
        self.assertLess(keep, guard)
        block = self.src[guard:guard + 400]
        self.assertRegex(block, re.compile(r"TAG_KEEP=0.*\n\s*die ", re.S))



class NoAscKey(unittest.TestCase):
    """W-F10 amended: runtime variables pass, literal key material fails."""

    def hits(self, text: str) -> list[str]:
        from release_guard import asc_key_hits
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "x.sh"
            f.write_text(text)
            return asc_key_hits([f])

    def test_runtime_variables_pass(self):
        for line in ('xcrun altool "$1" "$2" --api-key "$SIGN_KEY_ID" --api-issuer "$SIGN_ISSUER" \\',
                     '    --p8-file-path "$SIGN_WORK/AuthKey.p8" --output-format normal',
                     'xcodebuild -exportArchive -allowProvisioningUpdates',
                     '[[ "$SIGN_ISSUER" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]'):
            self.assertEqual(self.hits(line + "\n"), [], line)

    def test_literal_key_material_fails(self):
        for line in ("xcodebuild -exportArchive -authenticationKeyPath ~/keys/key.p8",
                     "cp ~/Downloads/AuthKey_AB12CD34EF.p8 .",
                     "xcrun altool --upload-package x.ipa --api-key AB12CD34EF --api-issuer \"$I\"",
                     "xcrun altool --upload-package x.ipa --apiKey 'AB12CD34EF'",
                     "xcrun altool --upload-package x.ipa --api-key \"$K\" --api-issuer 57246542-96fe-1a63-e053-0824d011072a",
                     "ISSUER=57246542-96fe-1a63-e053-0824d011072a",
                     "-----BEGIN " + "PRIVATE KEY-----",   # split so this file never holds the marker
                     "xcrun altool --upload-package x.ipa --auth-string \"$P8\"",
                     "xcrun altool --upload-package x.ipa --username me --password @keychain:x",
                     "export APP_STORE_CONNECT_API_KEY=1",
                     "xcrun altool --upload-package x.ipa -u me -p @env:PW"):
            self.assertEqual(len(self.hits(line + "\n")), 1, line)

    def test_release_tooling_is_clean(self):
        from release_guard import asc_key_hits
        files = (sorted(LAMARAL.glob("*.sh")) + [LAMARAL / "signing.py"] + sorted(LAMARAL.glob("watch/*.sh"))
                 + sorted(LAMARAL.glob("watch/*.plist")))
        self.assertEqual(asc_key_hits(files), [])


class NoSigningFiles(unittest.TestCase):
    def test_signing_files_are_refused(self):
        from release_guard import signing_file_hits
        bad = ["ios/AuthKey_AB12CD34EF.p8", "keys/dist.p12", "x/y.pfx", "ios/Freya.mobileprovision",
               "a.provisionprofile", "dist.cer", "req.certSigningRequest", "tool/lamaral/AuthKey.txt",
               "secrets/asc_key_id.txt", "api-key-id", "ci/dist.p12.b64", "AuthKey", "x/AuthKey.p8.enc",
               "build.keychain-db", "old.keychain"]
        self.assertEqual(len(signing_file_hits(bad, [])), len(bad))
        self.assertEqual(len(signing_file_hits([], ["notes.md"])), 1)

    def test_ordinary_files_pass(self):
        from release_guard import signing_file_hits
        ok = ["tool/lamaral/signing.sh", "tool/lamaral/signing.py", "ios/Runner/Info.plist",
              "lib/features/certificates.dart", "README.md"]
        self.assertEqual(signing_file_hits(ok, []), [])

    def test_this_repository_is_clean(self):
        root = LAMARAL.parent.parent
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "no-signing-files"], cwd=root,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


class NoSigningHistory(unittest.TestCase):
    def test_secret_added_then_deleted_is_found(self):
        with tempfile.TemporaryDirectory() as d:
            def git(*a):
                subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *a], cwd=d,
                               check=True, capture_output=True)
            git("init", "-q")
            Path(d, "README").write_text("x\n")
            git("add", "."); git("commit", "-qm", "base")
            git("tag", "base")
            Path(d, "dist.p12").write_bytes(b"x")
            Path(d, "notes.txt").write_text("-----BEGIN " + "PRIVATE KEY-----\n")
            git("add", "."); git("commit", "-qm", "oops")
            git("rm", "-q", "dist.p12", "notes.txt"); git("commit", "-qm", "remove")
            Path(d, "readme2").write_bytes(b"binary")
            git("add", "."); git("commit", "-qm", "plain")
            git("mv", "readme2", "renamed.p12"); git("commit", "-qm", "rename into a signing file")
            git("rm", "-q", "renamed.p12"); git("commit", "-qm", "remove again")
            r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "no-signing-files"], cwd=d,
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, "HEAD's tree is clean")
            r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "no-signing-history",
                                "base..HEAD"], cwd=d, capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)
            self.assertIn("dist.p12", r.stderr)
            self.assertIn("private-key block", r.stderr)
            self.assertIn("renamed.p12", r.stderr)
            r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "no-signing-history",
                                "HEAD..HEAD"], cwd=d, capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)


class UploadStarted(unittest.TestCase):
    def test_real_altool_refusal_did_not_start(self):
        log = (HERE / "fixtures" / "altool-401-refusal.txt").read_text()
        self.assertFalse(release_guard.upload_started(log))

    def test_real_argument_and_file_errors_did_not_start(self):
        for name in ("altool-upload-401-no-app-id.txt", "altool-missing-file.txt"):
            log = (HERE / "fixtures" / name).read_text()
            self.assertFalse(release_guard.upload_started(log), name)

    def test_refusal_hint_tells_401_from_403(self):
        def hint(text):
            with tempfile.TemporaryDirectory() as d:
                f = Path(d) / "log"
                f.write_text(text)
                return subprocess.run(["bash", "-c", f'. "{LAMARAL}/signing.sh"; signing_refusal_hint "{f}"'],
                                      capture_output=True, text=True).stdout
        self.assertIn("Not a role problem", hint((HERE / "fixtures" / "altool-401-refusal.txt").read_text()))
        self.assertIn("App Manager", hint("ERROR: received status code 403, FORBIDDEN_ERROR\n"))
        self.assertIn("before contacting", hint((HERE / "fixtures" / "altool-missing-file.txt").read_text()))
        self.assertNotIn("App Manager", hint((HERE / "fixtures" / "altool-401-refusal.txt").read_text()))

    def test_upload_passes_the_apple_id(self):
        src = (LAMARAL / "signing.sh").read_text()
        self.assertIn('--apple-id "$SIGN_APP_ID"', src)

    def test_progress_line_counts_as_started(self):
        self.assertTrue(release_guard.upload_started("Upload 45% complete\nERROR: received status code 401, auth issue.\n"))

    def test_auth_refusal_before_transfer_did_not_start(self):
        log = ("Running altool at path '/x/altool'...\n"
               "ERROR: [ContentDelivery.Uploader] Unable to authenticate. (401) NOT_AUTHORIZED\n")
        self.assertFalse(release_guard.upload_started(log))

    def test_role_refusal_before_transfer_did_not_start(self):
        self.assertFalse(release_guard.upload_started("ERROR: 403 FORBIDDEN_ERROR: role not allowed\n"))

    def test_unknown_failure_counts_as_started(self):
        self.assertTrue(release_guard.upload_started("ERROR: something odd happened\n"))

    def test_refusal_after_transfer_counts_as_started(self):
        log = "Upload progress: 40%\nTransferring 120000000 bytes\nERROR: (401) NOT_AUTHORIZED\n"
        self.assertTrue(release_guard.upload_started(log))


class KeyModeWiring(unittest.TestCase):
    """release.sh key mode: material set up before the build, removed on exit, offline export, altool upload."""

    @classmethod
    def setUpClass(cls):
        cls.src = (LAMARAL / "release.sh").read_text()
        cls.sign = (LAMARAL / "signing.sh").read_text()

    def pos(self, needle: str) -> int:
        i = self.src.find(needle)
        self.assertGreaterEqual(i, 0, f"release.sh lacks: {needle}")
        return i

    def test_default_is_the_account_and_mode_is_validated(self):
        self.pos("SIGNING=${FREYA_SIGNING:-account}")
        self.pos("case \"$SIGNING\" in account|key) ;;")

    def test_key_mode_archives_the_phone_without_flutter_signing(self):
        cfg = self.pos('"$FLUTTER" build ios --config-only --release --build-number="$B"')
        arch = self.pos('xcodebuild archive -workspace ios/Runner.xcworkspace -scheme Runner')
        self.assertLess(cfg, arch)
        self.assertIn('"${PHONE_SIGN_ARGS[@]}"', self.src[arch:arch + 300])
        self.assertNotIn("allowProvisioningUpdates", self.src[cfg:arch + 300])

    def test_bash_32_compatible(self):
        for src in (self.src, self.sign):
            self.assertNotIn("mapfile", src)
            self.assertNotIn("declare -A", src)

    def test_codesign_output_is_captured_not_piped_to_grep_q(self):
        self.assertNotRegex(self.src, r"codesign[^\n]*\|\s*grep -q")

    def test_history_guard_before_push(self):
        self.assertLess(self.pos("release_guard.py no-signing-history origin/lamaral..HEAD"),
                        self.pos("tool/lamaral/test.sh all"))

    def test_cleanup_trap_is_set_before_any_signing_material(self):
        trap = self.pos("trap on_exit EXIT")
        self.assertLess(trap, self.pos("  signing_setup "))
        body = self.src[self.pos("on_exit() {"):trap]
        self.assertIn("signing_cleanup", body)

    def test_guards_run_in_preconditions(self):
        guard = self.pos("release_guard.py no-signing-files")
        self.assertLess(guard, self.pos("tool/lamaral/test.sh all"))
        self.assertLess(self.pos("release_guard.py no-asc-key tool/lamaral/*.sh tool/lamaral/signing.py"),
                        self.pos("tool/lamaral/test.sh all"))

    def test_offline_export_before_tag_and_upload_after(self):
        export = self.pos('-exportOptionsPlist "$SIGN_WORK/ExportOptions.plist" -exportPath "$SIGN_WORK/export"')
        tag = self.pos('git tag -a "$TAG"')
        upload = self.pos('signing_altool --upload-package "$UPLOAD_IPA" "$UPLOAD_LOG"')
        self.assertLess(export, tag)
        self.assertLess(tag, upload)
        block = self.src[export - 400:export]
        self.assertNotIn("allowProvisioningUpdates", block)

    def test_key_refusal_before_upload_removes_the_tag(self):
        upload = self.pos('signing_altool --upload-package "$UPLOAD_IPA" "$UPLOAD_LOG"')
        self.assertLess(self.src.rfind("TAG_KEEP=1", 0, upload), upload)
        block = self.src[upload:upload + 500]
        self.assertRegex(block, re.compile(r"upload-started.*\n\s*TAG_KEEP=0.*\n\s*die ", re.S))

    def test_watch_archive_has_no_provisioning_updates_in_key_mode(self):
        self.pos('done < <(signing_archive_args watch)')
        self.pos('"${WATCH_SIGN_ARGS[@]}"')
        self.assertNotIn("allowProvisioningUpdates", self.sign)

    def test_watch_declares_encryption_exemption(self):
        self.pos('check "$WAPP" ITSAppUsesNonExemptEncryption false')

    def test_signing_material_is_written_by_op_to_files(self):
        self.assertIn("op read --force --file-mode 0600 --out-file", self.sign)
        self.assertIn("security create-keychain", self.sign)
        self.assertIn("security delete-keychain", self.sign)
        self.assertIn('rm -f "$SIGN_WORK/distribution.p12"', self.sign)
        self.assertNotRegex(self.sign, r"op read [^\n]*(AuthKey\.p8|distribution\.p12)[^\n]*\|")


class IntentText(unittest.TestCase):
    """ITMS-90626 (build 2026122801): App Intent texts must not name Apple's brands."""

    REFUSED = 'Abre a Freya no Apple Watch e começa o treino de hoje.'

    def write(self, d: Path, name: str, text: str) -> Path:
        f = d / name
        f.write_text(text)
        return f

    def test_the_refused_text_fails_and_the_reworded_one_passes(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t)
            bad = self.write(d, "a.swift", f'import AppIntents\nlet d = IntentDescription("{self.REFUSED}")\n')
            good = self.write(d, "b.swift",
                              'import AppIntents\nlet d = IntentDescription("Abre a Freya no relógio e começa o treino de hoje.")\n')
            hits = release_guard.intent_text_hits([bad])
            self.assertEqual(len(hits), 1)
            self.assertIn("'Apple'", hits[0])
            self.assertEqual(release_guard.intent_text_hits([good]), [])

    def test_every_brand_word_any_case(self):
        for word in ("apple", "SIRI", "iPhone", "iPad", "watchOS", "iOS", "AirPods", "HomePod", "HealthKit", "Mac"):
            self.assertIsNotNone(release_guard.INTENT_TERMS.search(f"Abrir no {word} agora"), word)
        for ok in ("relógio", "Freya", "Treino de hoje", "pineapple", "Macarrão", "Siriema"):
            self.assertIsNone(release_guard.INTENT_TERMS.search(ok), ok)

    def test_comments_and_files_without_app_intents_are_ignored(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t)
            ui = self.write(d, "ui.swift", 'import SwiftUI\nText("Abra a Freya no iPhone")\n')
            cmt = self.write(d, "c.swift", 'import AppIntents\n// the Apple Watch starts it\n/* "Siri" */\n'
                                           'let t: LocalizedStringResource = "Iniciar treino"\n')
            self.assertEqual(release_guard.intent_text_hits([ui, cmt]), [])

    def test_catalog_localizations_of_intent_keys_are_checked(self):
        import json
        with tempfile.TemporaryDirectory() as t:
            d = Path(t)
            src = self.write(d, "i.swift", 'import AppIntents\nlet t = LocalizedStringResource("Iniciar treino")\n')
            cat = {"strings": {
                "Iniciar treino": {"localizations": {"en": {"stringUnit": {"value": "Start on Apple Watch"}}}},
                "Abra a Freya no iPhone": {"localizations": {"en": {"stringUnit": {"value": "Open Freya on iPhone"}}}},
            }}
            xc = self.write(d, "L.xcstrings", json.dumps(cat))
            hits = release_guard.intent_text_hits([src, xc])
            self.assertEqual(len(hits), 1, hits)          # the UI-only key is not an intent text
            self.assertIn("[en] 'Iniciar treino'", hits[0])

    def test_archive_metadata_is_checked(self):
        import json
        with tempfile.TemporaryDirectory() as t:
            arc = Path(t) / "R.xcarchive"
            md = arc / "Products/Applications/Runner.app/Metadata.appintents"
            md.mkdir(parents=True)
            data = {"actions": {"X": {"title": {"key": "Iniciar treino de hoje no relógio"},
                                      "descriptionMetadata": {"descriptionText": {"key": self.REFUSED}},
                                      "fullyQualifiedTypeName": "Runner.AppleThing"}},
                    "autoShortcuts": [{"phrases": [{"key": "Treinar com ${applicationName}"}]}]}
            (md / "extract.actionsdata").write_text(json.dumps(data))
            hits, n = release_guard.intent_metadata_hits(arc)
            self.assertEqual(n, 1)
            self.assertEqual(len(hits), 1, hits)         # type names are not texts; only the description fails
            data["actions"]["X"]["descriptionMetadata"]["descriptionText"]["key"] = "Abre a Freya no relógio."
            data["autoShortcuts"][0]["phrases"].append({"key": "Abrir com a Siri"})
            (md / "extract.actionsdata").write_text(json.dumps(data))
            hits, _ = release_guard.intent_metadata_hits(arc)
            self.assertEqual(len(hits), 1, hits)
            self.assertIn("Siri", hits[0])

    def test_metadata_texts_under_any_field_identifiers_skipped(self):
        import json
        with tempfile.TemporaryDirectory() as t:
            arc = Path(t) / "R.xcarchive"
            md = arc / "Products/Applications/Runner.app/Watch/W.app/Metadata.appintents"
            md.mkdir(parents=True)
            data = {"actions": {"X": {"searchKeywords": ["Apple Watch"], "subtitle": "no iPhone",
                                      "identifier": "com.apple.link.x", "systemProtocols": ["com.apple.Workout"],
                                      "protocolDefaults": {"x": "com.apple.link.systemProtocol.StartWorkout"},
                                      "fullyQualifiedTypeName": "AppleThing"}}}
            (md / "extract.actionsdata").write_text(json.dumps(data))
            hits, _ = release_guard.intent_metadata_hits(arc)
            self.assertEqual(len(hits), 2, hits)

    def test_snippets_without_import_urls_and_multiline(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t)
            snip = self.write(d, "s.swift", 'struct X: AppIntent {\n  static let title: LocalizedStringResource = "Abrir no iPhone"\n}\n')
            url = self.write(d, "u.swift", 'import AppIntents\nlet u = "https://apps.apple.com/app/x"\nlet b = "com.apple.health"\n')
            ml = self.write(d, "m.swift", 'import AppIntents\nlet s = """\nApple\n"""\n')
            self.assertEqual(len(release_guard.intent_text_hits([snip])), 1)
            self.assertEqual(release_guard.intent_text_hits([url]), [])
            self.assertIn("multi-line", release_guard.intent_text_hits([ml])[0])

    def test_cli_refuses_an_empty_file_list(self):
        r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "intent-text", ""],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 1)

    def test_cli_refuses_an_archive_without_metadata(self):
        with tempfile.TemporaryDirectory() as t:
            r = subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "intent-metadata", t],
                               capture_output=True, text=True)
            self.assertEqual(r.returncode, 1)

    def test_our_intent_sources_are_clean(self):
        files = sorted(LAMARAL.rglob("*.swift")) + sorted(LAMARAL.rglob("*.xcstrings"))
        self.assertEqual(release_guard.intent_text_hits(files), [])

    def test_watch_privacy_manifest_declares_user_defaults(self):
        import plistlib
        m = plistlib.loads((LAMARAL / "watch/FreyaWatch/PrivacyInfo.xcprivacy").read_bytes())
        apis = {a["NSPrivacyAccessedAPIType"]: a["NSPrivacyAccessedAPITypeReasons"] for a in m["NSPrivacyAccessedAPITypes"]}
        self.assertEqual(apis.get("NSPrivacyAccessedAPICategoryUserDefaults"), ["CA92.1"])
        self.assertFalse(m["NSPrivacyTracking"])
        self.assertIn('[ -f "$WAPP/PrivacyInfo.xcprivacy" ] || die', (LAMARAL / "release.sh").read_text())

    def test_release_runs_both_checks_in_order(self):
        src = (LAMARAL / "release.sh").read_text()
        pre = src.find("release_guard.py intent-text ")
        build = src.find('"$FLUTTER" build ipa')
        post = src.find("release_guard.py intent-metadata build/ios/archive/Runner.xcarchive")
        tag = src.find('git tag -a "$TAG"')
        upload = src.find("# --- 6. Upload")
        for name, i in (("intent-text", pre), ("build", build), ("intent-metadata", post), ("tag", tag)):
            self.assertGreaterEqual(i, 0, name)
        self.assertLess(pre, build)
        self.assertLess(build, post)
        self.assertLess(post, tag)
        self.assertLess(post, upload)


if __name__ == "__main__":
    unittest.main()


def _ioreg(users) -> bytes:
    import plistlib
    return plistlib.dumps({"IORegistryEntryName": "Root", "IOConsoleUsers": users})


_CONSOLE = {"kCGSSessionOnConsoleKey": True, "kCGSessionLoginDoneKey": True, "kCGSSessionUserIDKey": 501}


class ScreenLock(unittest.TestCase):
    """Signing needs the unlocked screen (diagnosis 2026-12-29: both 'No Accounts' exports ran with it locked)."""

    def test_locked(self):
        self.assertIs(release_guard.screen_locked(_ioreg([{**_CONSOLE, "CGSSessionScreenIsLocked": True}])), True)

    def test_unlocked_key_absent_or_false(self):
        self.assertIs(release_guard.screen_locked(_ioreg([dict(_CONSOLE)])), False)
        self.assertIs(release_guard.screen_locked(_ioreg([{**_CONSOLE, "CGSSessionScreenIsLocked": False}])), False)

    def test_only_the_console_session_counts(self):
        other = {"kCGSSessionOnConsoleKey": False, "CGSSessionScreenIsLocked": True}
        self.assertIs(release_guard.screen_locked(_ioreg([other, dict(_CONSOLE)])), False)

    def test_unreadable(self):
        for raw in (b"", b"not a plist", _ioreg([]), _ioreg("x"), _ioreg([{"kCGSSessionOnConsoleKey": False}]),
                    _ioreg([dict(_CONSOLE), dict(_CONSOLE)]),
                    _ioreg([{**_CONSOLE, "CGSSessionScreenIsLocked": "yes"}])):
            self.assertIsNone(release_guard.screen_locked(raw), raw[:40])

    def run_cli(self, raw: bytes):
        with tempfile.NamedTemporaryFile(suffix=".plist") as f:
            f.write(raw)
            f.flush()
            return subprocess.run([sys.executable, str(LAMARAL / "release_guard.py"), "screen-lock",
                                   "--ioreg-file", f.name], capture_output=True, text=True)

    def test_cli_locked_stops(self):
        r = self.run_cli(_ioreg([{**_CONSOLE, "CGSSessionScreenIsLocked": True}]))
        self.assertEqual(r.returncode, 1)
        self.assertIn("screen is locked", r.stderr)

    def test_cli_unlocked_goes_on(self):
        r = self.run_cli(_ioreg([dict(_CONSOLE)]))
        self.assertEqual(r.returncode, 0)
        self.assertIn("screen unlocked OK", r.stdout)

    def test_cli_unreadable_warns_and_goes_on(self):
        r = self.run_cli(b"garbage")
        self.assertEqual(r.returncode, 0)
        self.assertIn("WARNING: could not read whether the Mac's screen is locked", r.stderr)

    def test_release_checks_before_signing_and_hints_on_no_accounts(self):
        src = (LAMARAL / "release.sh").read_text()
        guard = src.find('release_guard.py screen-lock || die')
        self.assertGreaterEqual(guard, 0)
        self.assertLess(guard, src.find("  signing_setup "))
        self.assertLess(guard, src.find('"$FLUTTER" build ipa --release'))
        self.assertLess(src.find("tool/lamaral/test.sh all"), guard)   # after the tests, right before signing
        hint = src.find("lock_hint=\" The screen is locked now")
        self.assertGreaterEqual(hint, 0)
        self.assertLess(hint, src.find('Signing errors (No Accounts / iOS Distribution)'))
        self.assertIn("or FREYA_SIGNING=key.$lock_hint\"", src)
