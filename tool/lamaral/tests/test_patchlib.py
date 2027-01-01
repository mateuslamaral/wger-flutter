"""Tests for tool/lamaral/patchlib.py (freya-groundwork-PLAN.md §G1). Stdlib unittest only.

Run: python3 -m unittest discover -s tool/lamaral/tests -t tool/lamaral
"""
from __future__ import annotations

import difflib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from contextlib import redirect_stdout
from pathlib import Path

HERE = Path(__file__).resolve().parent
TOOL = HERE.parent
REPO = TOOL.parents[1]
sys.path.insert(0, str(TOOL))

import patchlib  # noqa: E402
from patchlib import PatchError, Session, comment, read_features, run  # noqa: E402

ALL_OFF = {"reminders": False, "live_activity": False, "widget": False}


def git_show(path: str) -> str | None:
    try:
        return subprocess.run(["git", "-C", str(REPO), "show", f"HEAD:{path}"], check=True,
                              capture_output=True, text=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return None


class Base(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="patchlib-test-"))
        (self.tmp / "tool/lamaral/patches").mkdir(parents=True)
        (self.tmp / "tool/lamaral/swift").mkdir(parents=True)

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write(self, rel: str, content: str) -> Path:
        p = self.tmp / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
        return p

    def read(self, rel: str) -> str:
        return (self.tmp / rel).read_text(encoding="utf-8")

    def patch(self, name: str, body: str) -> None:
        self.write(f"tool/lamaral/patches/{name}.py",
                   "from patchlib import *  # noqa\n" + textwrap.dedent(body))

    def run_apply(self, features=None, **kw) -> Session:
        return run(self.tmp, features=features or ALL_OFF, **kw)

    def session(self, feature: str = "t", mode: str = "apply", features=None) -> Session:
        s = Session(self.tmp, mode=mode, features=features or ALL_OFF)
        s.feature = feature
        return s

    def markers_out(self, features=None) -> list[str]:
        s = run(self.tmp, features=features or ALL_OFF, mode="markers")
        return sorted(f"{n}\t{m}" for m, n in s.marker_counts().items())


class InsertReplace(Base):
    def test_insert_after_applies(self):
        self.write("a.dart", "a\nB\nc\n")
        s = self.session()
        s.insert_after("a.dart", "B\n", "x // lamaral:t:one\n", "lamaral:t:one")
        s.commit()
        self.assertEqual(self.read("a.dart"), "a\nB\nx // lamaral:t:one\nc\n")
        self.assertEqual(s.results[0].status, "applied")

    def test_anchor_not_found_fails_with_details(self):
        self.write("a.dart", "a\nc\n")
        self.patch("20_hooks", 'insert_after("a.dart", "B\\n", "x // lamaral:hooks:one\\n", "lamaral:hooks:one")\n')
        with self.assertRaises(PatchError) as cm:
            self.run_apply()
        msg = str(cm.exception)
        for part in ("a.dart", "lamaral:hooks:one", "expected 1", "found 0", repr("B\n")):
            self.assertIn(part, msg)

    def test_anchor_count_mismatch_fails(self):
        self.write("a.dart", "B\nB\n")
        s = self.session()
        s.insert_after("a.dart", "B\n", "x // lamaral:t:one\n", "lamaral:t:one")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("found 2", s.results[0].detail)

    def test_count_two_inserts_at_both(self):
        self.write("a.dart", "B\nB\n")
        self.patch("20_hooks", 'insert_after("a.dart", "B\\n", "x // lamaral:hooks:two\\n", "lamaral:hooks:two", count=2)\n')
        self.run_apply()
        self.assertEqual(self.read("a.dart"), "B\nx // lamaral:hooks:two\nB\nx // lamaral:hooks:two\n")
        self.assertEqual(self.markers_out(), ["2\tlamaral:hooks:two"])

    def test_marker_already_present_is_a_leak(self):
        self.write("a.dart", "B\nold // lamaral:t:one\n")
        s = self.session()
        s.insert_after("a.dart", "B\n", "x // lamaral:t:one\n", "lamaral:t:one")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("already present", s.results[0].detail)
        self.assertIn("test.sh leak", s.results[0].detail)

    def test_two_insertions_after_one_anchor(self):
        self.write("a.dart", "A\nz\n")
        self.patch("20_hooks", """
            insert_after("a.dart", "A\\n", "t1 // lamaral:hooks:m1\\n", "lamaral:hooks:m1")
            insert_after("a.dart", "A\\n", "t2 // lamaral:hooks:m2\\n", "lamaral:hooks:m2")
        """)
        self.run_apply()
        out1 = self.read("a.dart")
        self.assertEqual(out1, "A\nt2 // lamaral:hooks:m2\nt1 // lamaral:hooks:m1\nz\n")
        self.write("a.dart", "A\nz\n")
        self.run_apply()
        self.assertEqual(self.read("a.dart"), out1)

    def test_insert_before(self):
        self.write("a.dart", "a\nB\n")
        s = self.session()
        s.insert_before("a.dart", "B\n", "x // lamaral:t:one\n", "lamaral:t:one")
        s.commit()
        self.assertEqual(self.read("a.dart"), "a\nx // lamaral:t:one\nB\n")

    def test_replace_applies(self):
        self.write("a.dart", "a\nold\n")
        s = self.session()
        s.replace("a.dart", "old\n", "new // lamaral:t:one\n", "lamaral:t:one")
        s.commit()
        self.assertEqual(s.results[0].status, "applied")
        self.assertEqual(self.read("a.dart"), "a\nnew // lamaral:t:one\n")

    def test_marker_must_be_in_text_once(self):
        self.write("a.dart", "B\n")
        with self.assertRaises(PatchError):
            self.session().insert_after("a.dart", "B\n", "x\n", "lamaral:t:one")
        with self.assertRaises(PatchError):
            self.session().insert_after("a.dart", "B\n", "x lamaral:t:one lamaral:t:one\n", "lamaral:t:one")

    def test_marker_feature_must_match_file(self):
        self.write("a.dart", "B\n")
        self.patch("20_hooks", 'insert_after("a.dart", "B\\n", "x // lamaral:widget:x\\n", "lamaral:widget:x")\n')
        with self.assertRaises(PatchError):
            self.run_apply()

    def test_duplicate_marker_in_run_fails(self):
        self.write("a.dart", "B\nC\n")
        self.patch("20_hooks", """
            insert_after("a.dart", "B\\n", "x // lamaral:hooks:one\\n", "lamaral:hooks:one")
            insert_after("a.dart", "C\\n", "y // lamaral:hooks:one\\n", "lamaral:hooks:one")
        """)
        with self.assertRaises(PatchError):
            self.run_apply()

    def test_marker_boundary(self):
        self.write("a.dart", "B\nq // lamaral:hooks:h2-call\n")
        s = self.session("hooks")
        s.insert_after("a.dart", "B\n", "x // lamaral:hooks:h2\n", "lamaral:hooks:h2")
        self.assertEqual(s.results[0].status, "applied")

    def test_failure_is_transactional(self):
        self.write("x.dart", "B\n")
        self.write("y.dart", "nothing\n")
        self.write("lib/lamaral/feature_roster.dart", "stale roster\n")
        self.write("tool/lamaral/.arb_applied", "stale\n")
        self.patch("20_hooks", """
            insert_after("x.dart", "B\\n", "x // lamaral:hooks:one\\n", "lamaral:hooks:one")
            insert_after("y.dart", "B\\n", "y // lamaral:hooks:two\\n", "lamaral:hooks:two")
        """)
        before = {p: self.read(p) for p in ("x.dart", "y.dart", "lib/lamaral/feature_roster.dart",
                                             "tool/lamaral/.arb_applied")}
        with self.assertRaises(PatchError):
            self.run_apply()
        for p, c in before.items():
            self.assertEqual(self.read(p), c, p)

    def test_hooks_may_anchor_on_hook_output(self):
        self.write("a.dart", "A\n")
        self.patch("20_hooks", """
            insert_after("a.dart", "A\\n", "HOOK // lamaral:hooks:one\\n", "lamaral:hooks:one")
            insert_after("a.dart", "HOOK // lamaral:hooks:one\\n", "more // lamaral:hooks:two\\n", "lamaral:hooks:two")
        """)
        s = self.run_apply()
        self.assertEqual([r.status for r in s.results], ["applied", "applied"])


class AppendFile(Base):
    HOST = "ios/RestActivity/RestWidget.swift"

    def setUp(self):
        super().setUp()
        self.write(self.HOST, "import SwiftUI\nimport WidgetKit\n\nstruct X {}\n")

    def append(self, snippet: str, features=None, **kw) -> Session:
        self.write("tool/lamaral/swift/s.swift", snippet)
        s = self.session("hooks", features=features)
        s.append_file(self.HOST, "swift/s.swift", "lamaral:hooks:sw", **kw)
        return s

    def test_append_file_with_begin_end(self):
        s = self.append("enum A {}\n")
        s.commit()
        out = self.read(self.HOST)
        self.assertTrue(out.endswith("\n// lamaral:hooks:sw begin (tool/lamaral/swift/s.swift)\nenum A {}\n"
                                     "// lamaral-end:hooks:sw\n"), out)
        self.assertEqual(patchlib.Session._count_marker(out, "lamaral:hooks:sw"), 1)
        self.assertEqual(s.marker_counts(), {"lamaral:hooks:sw": 1})

    def test_append_snippet_with_marker_fails(self):
        s = self.append("// lamaral:widget:x\nenum A {}\n")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("snippet contains a marker", s.results[0].detail)

    def test_append_subst_and_unresolved_placeholder(self):
        s = self.append("let a = {{A}}\nlet b = {{B}}\n", subst={"A": "1"})
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("unresolved {{B}}", s.results[0].detail)

    def test_append_import_allow_list(self):
        s = self.append("import AppIntents\nenum A {}\n")
        self.assertEqual(s.results[0].status, "applied")
        # Foundation: the widget logic snippet compiles standalone (watch-plan contract delta, 2026-12-14)
        s1 = self.append("import Foundation\nenum A {}\n")
        self.assertEqual(s1.results[0].status, "applied")
        self.assertIn("Foundation", patchlib.HOST_IMPORTS["ios/RestActivity/RestWidget.swift"])
        s2 = self.append("import Foo\nenum A {}\n")
        self.assertEqual(s2.results[0].status, "broken")
        self.assertIn("not allowed in RestWidget.swift", s2.results[0].detail)

    def test_append_tag_filter(self):
        s = self.append("A()\nB() // @feature(widget)\nC() // @feature(live_activity)\n",
                        features={"reminders": False, "live_activity": False, "widget": True})
        s.commit()
        out = self.read(self.HOST)
        self.assertIn("A()\n", out)
        self.assertIn("B() // @feature(widget)", out)
        self.assertNotIn("C()", out)

    def test_append_tagged_one_liner_kept_whole(self):
        line = "if #available(iOS 16.2, *) { P.register(with: registry) } // @feature(widget)"
        s = self.append(line + "\n", features={"reminders": False, "live_activity": False, "widget": True})
        s.commit()
        self.assertIn(line + "\n", self.read(self.HOST))
        self.write(self.HOST, "import SwiftUI\nimport WidgetKit\n\nstruct X {}\n")
        s = self.append(line + "\n")
        s.commit()
        self.assertNotIn("P.register", self.read(self.HOST))

    def test_append_unknown_tag_fails(self):
        s = self.append("X() // @feature(bogus)\n")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("unknown feature bogus", s.results[0].detail)

    def test_append_unbalanced_tagged_line_fails(self):
        s = self.append("if x { // @feature(widget)\n}\n")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("one statement per line", s.results[0].detail)

    def test_append_requires_host_imports(self):
        s = self.append("enum A {}\n", require_imports={"ActivityKit"})
        self.assertEqual(s.results[0].status, "broken")
        s2 = self.append("enum A {}\n", require_imports={"WidgetKit", "SwiftUI"})
        self.assertEqual(s2.results[0].status, "applied")


class MarkersAndXml(Base):
    def test_xml_marker_in_entitlements(self):
        src = REPO / "ios/Runner/Runner.entitlements"
        self.write("Runner.entitlements", src.read_text())
        s = self.session("t")
        s.insert_before("Runner.entitlements", "</dict>\n</plist>",
                        "\t<!-- lamaral:t:grp -->\n\t<key>com.apple.security.application-groups</key>\n"
                        "\t<array/>\n", "lamaral:t:grp")
        s.commit()
        out = self.read("Runner.entitlements")
        self.assertEqual(out.count("lamaral:t:grp"), 1)
        if shutil.which("plutil"):
            r = subprocess.run(["plutil", "-lint", str(self.tmp / "Runner.entitlements")], capture_output=True)
            self.assertEqual(r.returncode, 0, r.stdout)

    def test_pbx_marker_inside_build_settings_line(self):
        pbx = git_show(patchlib.PBXPROJ)
        if pbx is None:
            self.skipTest("git HEAD pbxproj unavailable")
        self.write(patchlib.PBXPROJ, pbx)
        self.patch("20_hooks", """
            insert_before(PBXPROJ, "\\t\\t\\t\\tINFOPLIST_FILE = RestActivity/Info.plist;\\n",
                          "\\t\\t\\t\\tCODE_SIGN_ENTITLEMENTS = x; /* lamaral:hooks:ent */\\n", "lamaral:hooks:ent", count=3)
        """)
        self.run_apply()
        self.assertEqual(self.read(patchlib.PBXPROJ).count("/* lamaral:hooks:ent */"), 3)
        self.assertEqual(self.markers_out(), ["3\tlamaral:hooks:ent"])

    def test_comment_helper(self):
        m = "lamaral:t:x"
        self.assertEqual(comment(m, "a.dart"), "// " + m)
        self.assertEqual(comment(m, "a.swift"), "// " + m)
        self.assertEqual(comment(m, "x/project.pbxproj"), "/* " + m + " */")
        self.assertEqual(comment(m, "Runner.entitlements"), "<!-- " + m + " -->")
        self.assertEqual(comment(m, "Info.plist"), "<!-- " + m + " -->")

    def test_roster_generated_preformatted(self):
        feats = {"reminders": False, "live_activity": True, "widget": False}
        self.patch("40_live_activity", '"""stub"""\n')
        self.run_apply(features=feats)
        p = self.tmp / "lib/lamaral/feature_roster.dart"
        out = p.read_text()
        self.assertIn("  static const bool liveActivity = true;\n", out)
        self.assertIn("  static const bool reminders = false;\n", out)
        self.assertIn("  static const bool widget = false;\n", out)
        self.assertIn("    'reminders': reminders,\n    'live_activity': liveActivity,\n    'widget': widget,\n"
                      "    'passkeys': passkeys,\n    'app_lock': appLock,\n", out)
        self.assertTrue(all(len(l) <= 100 for l in out.splitlines()))
        past = 1_000_000_000
        os.utime(p, (past, past))
        self.run_apply(features=feats)
        self.assertEqual(int(p.stat().st_mtime), past)


ARB_PT = """{
    "pause": "Pausar",
    "@pause": {},
    "setOf": "Defina {current} de {total}",
    "other": "x"
}
"""
ARB_EN = """{
    "pause": "Pause",
    "setOf": "Set {current} of {total}",
    "other": "y"
}
"""


class Arb(Base):
    def setUp(self):
        super().setUp()
        self.write("lib/l10n/app_pt_BR.arb", ARB_PT)
        self.write("lib/l10n/app_en.arb", ARB_EN)

    def test_arb_set_preserves_formatting(self):
        s = self.session("l10n")
        s.arb_set("pt_BR", "pause", "Descanso")
        s.commit()
        out = self.read("lib/l10n/app_pt_BR.arb")
        diff = [l for l in difflib.ndiff(ARB_PT.splitlines(), out.splitlines()) if l[:1] in "+-"]
        self.assertEqual(diff, ['-     "pause": "Pausar",', '+     "pause": "Descanso",'])
        json.loads(out)

    def test_arb_set_missing_key_fails(self):
        s = self.session("l10n")
        s.arb_set("pt_BR", "nope", "x")
        self.assertEqual(s.results[0].status, "broken")

    def test_arb_set_already_our_value_fails(self):
        s = self.session("l10n")
        s.arb_set("pt_BR", "pause", "Pausar")
        self.assertIn("upstream already has our value", s.results[0].detail)

    def test_arb_set_expect_guards_upstream_change(self):
        s = self.session("l10n")
        s.arb_set("pt_BR", "pause", "Descanso", expect="Pausa")
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("upstream changed", s.results[0].detail)

    def test_arb_set_placeholder_mismatch_fails(self):
        s = self.session("l10n")
        s.arb_set("pt_BR", "setOf", "Série {atual} de {total}")
        self.assertEqual(s.results[0].status, "broken")
        s2 = self.session("l10n")
        s2.arb_set("pt_BR", "setOf", "Série {current} de {total}")
        self.assertEqual(s2.results[0].status, "applied")

    def test_arb_add_appends_a_missing_translation(self):
        en = self.read("lib/l10n/app_en.arb")
        self.write("lib/l10n/app_en.arb", en.rstrip()[:-1].rstrip() + ',\n  "extra": "{n, plural, one{{n} x} other{{n} xs}}"\n}\n')
        s = self.session("l10n")
        s.arb_add("pt_BR", "extra", "{n, plural, one{{n} y} other{{n} ys}}")
        s.commit()
        out = self.read("lib/l10n/app_pt_BR.arb")
        diff = [l for l in difflib.ndiff(ARB_PT.splitlines(), out.splitlines()) if l[:1] in "+-"]
        self.assertIn('+     "extra": "{n, plural, one{{n} y} other{{n} ys}}"', diff)
        self.assertEqual(json.loads(out)["extra"], "{n, plural, one{{n} y} other{{n} ys}}")
        self.assertEqual({k: v for k, v in json.loads(out).items() if k != "extra"}, json.loads(ARB_PT))

    def test_arb_add_leaves_upstreams_translation(self):
        s = self.session("l10n")
        s.arb_add("pt_BR", "pause", "Descanso")
        s.commit()
        self.assertEqual(s.results[0].status, "superseded")
        self.assertEqual(self.read("lib/l10n/app_pt_BR.arb"), ARB_PT)

    def test_arb_add_wants_an_english_text_with_the_same_placeholders(self):
        data = json.loads(ARB_EN)
        data["extra"] = "{n} x"
        data["day"] = "{n, plural, =0{today} other{{n} days}}"
        self.write("lib/l10n/app_en.arb", json.dumps(data))
        s = self.session("l10n")
        s.arb_add("pt_BR", "extra", "{m} y")
        s.arb_add("pt_BR", "nope", "y")
        s.arb_add("pt_BR", "day", "{n, plural, =0{hoje} other{{n} dias}}")
        self.assertIn("placeholders", s.results[0].detail)
        self.assertIn("not in app_en.arb", s.results[1].detail)
        self.assertEqual(s.results[2].status, "applied")

    def test_arb_set_conflict_between_features(self):
        self.patch("10_l10n_fixes", 'arb_set("pt_BR", "pause", "Descanso")\n')
        self.patch("30_reminders", 'arb_set("pt_BR", "pause", "Pausa")\n')
        with self.assertRaises(PatchError) as cm:
            self.run_apply(features={"reminders": True, "live_activity": False, "widget": False})
        self.assertIn("set by both", str(cm.exception))

    def test_arb_applied_regenerated(self):
        self.write("tool/lamaral/.arb_applied", "stale\tline\tx\n")
        self.patch("10_l10n_fixes", 'arb_set("pt_BR", "pause", "Descanso")\narb_set("en", "other", "z")\n')
        self.run_apply()
        self.assertEqual(self.read("tool/lamaral/.arb_applied"), "pt_BR\tpause\tl10n\nen\tother\tl10n\n")


class Pbx(Base):
    def setUp(self):
        super().setUp()
        pbx = git_show(patchlib.PBXPROJ)
        if pbx is None:
            self.skipTest("git HEAD pbxproj unavailable")
        self.pbx = pbx
        self.write(patchlib.PBXPROJ, pbx)

    def test_pbx_insert(self):
        s = self.session("t")
        s.pbx_insert("/* End PBXBuildFile section */", "\t\tX /* lamaral:t:pbx */ = {isa = PBXBuildFile; };\n",
                     "lamaral:t:pbx")
        s.commit()
        out = self.read(patchlib.PBXPROJ)
        self.assertIn("\t\tX /* lamaral:t:pbx */ = {isa = PBXBuildFile; };\n/* End PBXBuildFile section */", out)
        self.assertEqual(out.count("lamaral:t:pbx"), 1)

    def test_pbx_set_existing_and_insert(self):
        s = self.session("t")
        s.pbx_set("CODE_SIGN_ENTITLEMENTS", "RestActivity/RestActivity.entitlements",
                  "PRODUCT_MODULE_NAME = WgerRestWidget;", "lamaral:t:ent")
        s.commit()
        out = self.read(patchlib.PBXPROJ)
        self.assertEqual(out.count(
            "CODE_SIGN_ENTITLEMENTS = RestActivity/RestActivity.entitlements; /* lamaral:t:ent */"), 3)
        self.assertEqual(out.count("CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;"), 3)
        self.assertEqual(s.marker_counts(), {"lamaral:t:ent": 3})

    def test_pbx_set_count_mismatch(self):
        s = self.session("t")
        s.pbx_set("CODE_SIGN_ENTITLEMENTS", "x", "PRODUCT_MODULE_NAME = WgerRestWidget;", "lamaral:t:ent", count=2)
        self.assertEqual(s.results[0].status, "broken")
        self.assertIn("found 3", s.results[0].detail)


class Orchestration(Base):
    def test_run_order(self):
        self.patch("00_identity", 'insert_before("log.txt", "END\\n", "00 // lamaral:identity:a\\n", "lamaral:identity:a")\n')
        self.patch("20_hooks", 'insert_before("log.txt", "END\\n", "20a // lamaral:hooks:a\\n", "lamaral:hooks:a")\n'
                               'insert_before("log.txt", "END\\n", "20b // lamaral:hooks:b\\n", "lamaral:hooks:b")\n')
        self.patch("10_l10n_fixes", 'insert_before("log.txt", "END\\n", "10 // lamaral:l10n:a\\n", "lamaral:l10n:a")\n')
        self.write("log.txt", "START\nEND\n")
        s = self.run_apply()
        self.assertEqual(self.read("log.txt"),
                         "START\n00 // lamaral:identity:a\n10 // lamaral:l10n:a\n20a // lamaral:hooks:a\n"
                         "20b // lamaral:hooks:b\nEND\n")
        self.assertEqual([r.marker for r in s.results],
                         ["lamaral:identity:a", "lamaral:l10n:a", "lamaral:hooks:a", "lamaral:hooks:b"])

    def test_features_conf_strict(self):
        good = "# c\nreminders=off\n\nlive_activity=on\nwidget=off\npasskeys=off\napp_lock=off\nwatch=off\ngym_ui=off\n"
        self.write("f.conf", good)
        self.assertEqual(read_features(self.tmp / "f.conf"),
                         {"reminders": False, "live_activity": True, "widget": False, "passkeys": False,
                          "app_lock": False, "watch": False, "gym_ui": False})
        for bad in ("reminders=off\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\nwatch=off\ngym_ui=off\nbogus=on\n",
                    "reminders=off\nreminders=on\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\n",
                    "reminders=maybe\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\n",
                    "reminders=off\nlive_activity=off\n"):
            self.write("f.conf", bad)
            with self.assertRaises(PatchError, msg=bad):
                read_features(self.tmp / "f.conf")

    def test_feature_on_without_patch_file_fails(self):
        with self.assertRaises(PatchError):
            self.run_apply(features={"reminders": False, "live_activity": False, "widget": True})

    def test_off_features_skipped(self):
        self.patch("50_widget", 'insert_after("missing.dart", "X\\n", "y // lamaral:widget:a\\n", "lamaral:widget:a")\n')
        self.run_apply()  # no failure

    def test_targets_mode_takes_every_conditional(self):
        self.patch("00_identity", 'replace("lib/a.dart", "a", "b // lamaral:identity:a", "lamaral:identity:a")\n')
        self.patch("20_hooks", "if enabled('widget'):\n"
                               "    insert_after('lib/c.dart', 'c', 'd // lamaral:hooks:c', 'lamaral:hooks:c')\n")
        self.patch("50_widget", 'insert_after("ios/b.swift", "b", "x // lamaral:widget:b", "lamaral:widget:b")\n')
        # no target files exist: targets mode must not open them
        s = run(self.tmp, mode="targets")
        self.assertEqual(sorted(s.targets), ["ios/b.swift", "lib/a.dart", "lib/c.dart"])

    def test_check_mode_statuses(self):
        self.write("a.dart", "A\n")
        self.patch("20_hooks", 'insert_after("a.dart", "A\\n", "x // lamaral:hooks:ok\\n", "lamaral:hooks:ok")\n'
                               'insert_after("a.dart", "Z\\n", "y // lamaral:hooks:bad\\n", "lamaral:hooks:bad")\n')
        conf = self.write("tool/lamaral/features.conf", "reminders=off\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\nwatch=off\ngym_ui=off\n")
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = patchlib.main(["check", "--root", str(self.tmp), "--features", str(conf)])
        self.assertEqual(rc, 1)
        out = buf.getvalue()
        self.assertRegex(out, r"applied\s+lamaral:hooks:ok")
        self.assertRegex(out, r"broken\s+lamaral:hooks:bad")
        self.assertEqual(self.read("a.dart"), "A\n")
        self.assertFalse((self.tmp / "lib/lamaral/feature_roster.dart").exists())

    def test_check_all_covers_off_features(self):
        self.write("a.dart", "A\n")
        self.patch("50_widget", 'insert_after("a.dart", "Z\\n", "y // lamaral:widget:w\\n", "lamaral:widget:w")\n')
        conf = self.write("tool/lamaral/features.conf", "reminders=off\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\nwatch=off\ngym_ui=off\n")
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc0 = patchlib.main(["check", "--root", str(self.tmp), "--features", str(conf)])
            rc1 = patchlib.main(["check", "--all", "--root", str(self.tmp), "--features", str(conf)])
        self.assertEqual((rc0, rc1), (0, 1))
        self.assertIn("lamaral:widget:w", buf.getvalue())

    def test_markers_command(self):
        self.write("a.dart", "A\n")
        self.patch("20_hooks", 'insert_after("a.dart", "A\\n", "x // lamaral:hooks:one\\n", "lamaral:hooks:one")\n')
        conf = self.write("tool/lamaral/features.conf", "reminders=off\nlive_activity=off\nwidget=off\npasskeys=off\napp_lock=off\nwatch=off\ngym_ui=off\n")
        buf = io.StringIO()
        with redirect_stdout(buf):
            rc = patchlib.main(["markers", "--root", str(self.tmp), "--features", str(conf)])
        self.assertEqual(rc, 0)
        self.assertEqual(buf.getvalue(), "1\tlamaral:hooks:one\n")

    def test_only_unknown_patch_fails(self):
        with self.assertRaises(PatchError):
            self.run_apply(only=["99_nope"])


if __name__ == "__main__":
    unittest.main()
