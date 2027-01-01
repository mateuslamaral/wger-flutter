#!/usr/bin/env bash
# Freya test harness (health repo runbooks/freya-groundwork-PLAN.md §G3, contract v3 convention 8).
# usage: tool/lamaral/test.sh [all|py|apply|analyze|leak|drift|core|swift [<feature>]|checks|suite|verify-known|reminders|live_activity|widget|passkeys|app_lock|watch|gym_ui]
#        (default: all = leak → py → verify-known → apply → analyze → swift → checks → suite → drift)
set -euo pipefail
cd "$(dirname "$0")/../.."

FLUTTER=${FLUTTER:-$HOME/sdk/flutter-3.47.9/bin/flutter}
DART=${DART:-$(dirname "$FLUTTER")/dart}
# Pass floor = the full suite's pass count INCLUDING our own test/lamaral tests (G final: 2694; reminders build 07:
# 2694 + 118 test/lamaral/reminders = 2812; + 21 review-fix tests = 2833; live activity build 08: + 71 = 2904; + 12
# implementation-review-fix tests = 2916; widget build 09: + 78 = 2994; + 16 review/security-fix tests = 3010; passkeys S3: + 21 = 3031; S4: + 15 = 3046; app_lock S5: + 17 = 3063; review fixes: + 3 = 3066; watch phone side: + 85 = 3151; review fixes: + 14 = 3165; final review: + 9 = 3174; gym_ui: + 7 gym tests, - 8 upstream gym_mode tests now known failures = 3173;
# measured 3176 at 3dbce75e; end page: + 39 end page tests, - 3 upstream summary tests now known failures = 3212;
# Dashboard scroll (H11): + 3 = 3215;
# end page review: + 12 = 3227;
# stale sync error (H10): + 9 = 3236;
# Dashboard order (H12): + 15, - 8 upstream tests on the old default order now known failures = 3243;
# start page: + 19 tests, - 1 upstream settings test now a known failure = 3261;
# swapped exercise kept on reopening (H13): + 5, + 2 gym_ui tests = 3268;
# Watch link step 2 (#11): + 102 = 3370;
# less text, icons, both languages (gym_ui): 3762 before it, + 41 tests, - 1 upstream menu test now a known failure = 3802;
# Watch link step 4 (#28): + 39 = 3841; exercise added on the end page, swiping back: + 6 = 3847;
# Watch link part 2 (#32): + 50 = 3897; review fixes: + 7 = 3904; second review: + 2 = 3906;
# toasts above the buttons of the gym pages (#33): + 34 = 3940;
# ending on one device ends the other (#34): - 1 widget test of the removed phone question, + 2 = 3941;
# the switch on, the watch status in gym mode's top bar: - 1 overlay chip test, + 6 = 3946;
# the switch PR's review (M1 an older watch app, U1 the sign on every page): + 5 = 3951;
# its code review (S1 Sem salvar after a phone set): + 1 = 3952;
# the watch keeps commands until the phone confirms them (M5): + 2 = 3954;
# nutrition pages: + 85 tests, - 21 upstream tests of the pages they replace now known failures = 4018;
# body, weight and entries pages: + 52 tests, - 14 upstream tests of the pages they replace = 4056;
# routines, week and exercise pages, the login, settings, photos and trophies: + 110 tests, - 12 upstream tests = 4154;
# an independent check of them: + 3 = 4157),
# and a skip
# ceiling (0: the suite runs with TZ=Europe/Berlin as CI does, where upstream's 7 daylight-saving tests run instead of
# skipping, so the count is the same on any Mac). A run below the floor or above the ceiling fails even when the failing set
# equals known_failures.txt (a test file that silently stops loading, or new skips, would otherwise pass).
# How to bump: after a rebase or after adding/removing tests, run `tool/lamaral/test.sh suite`, read the
# "passed N  failed F  skipped S" line, check that every difference is explained (tests added/removed upstream or
# by us; never a file that stopped loading), then set MIN_PASSED=N / MAX_SKIPPED=S here in the same commit as the
# test change, with the reason in the commit message (rebase runbook §6.1).
MIN_PASSED=4157
MAX_SKIPPED=0
FEATURES=(reminders live_activity widget passkeys app_lock watch gym_ui)

die() { echo "FAILED: $*" >&2; exit 1; }
need_flutter() {
  local v
  v=$("$FLUTTER" --version 2>/dev/null || true)   # captured: `cmd | head | grep -q` can SIGPIPE under pipefail
  [[ "$v" == *'Flutter 3.47.9'* ]] || die "$FLUTTER is not Flutter 3.47.9"
}

mode_py() {
  python3 -m unittest discover -s tool/lamaral/tests -t tool/lamaral
  echo "== py OK"
}

mode_apply() {
  need_flutter
  local out
  out=$(tool/lamaral/apply-identity.sh) || { echo "$out"; die "apply-identity.sh"; }
  echo "$out" | tail -1
  echo "$out" | tail -1 | grep -q '^identity OK: .*patches OK' || die "apply-identity.sh last line"
  "$FLUTTER" gen-l10n >/dev/null || die "flutter gen-l10n"
  echo "== apply OK"
}

mode_analyze() {
  need_flutter
  "$FLUTTER" analyze || die "flutter analyze"
  local dirs=(lib/lamaral)
  [ -d test/lamaral ] && dirs+=(test/lamaral)
  "$DART" format --output=none --set-exit-if-changed "${dirs[@]}" || die "dart format (${dirs[*]})"
  echo "== analyze OK"
}

# Upstream base = merge-base with upstream's branch (tag messages, AppIcon leak check).
UPSTREAM_REF=${FREYA_UPSTREAM_REF:-upstream/master}

mode_leak() {
  # No patched output in the COMMITTED tree (contract: leak guard): no markers, no identity, no icon. lib/lamaral too:
  # a marker spelled out in a comment there also breaks apply's one-marker-each count. Runs first in `all`.
  if git grep -n -E 'lamaral(-end)?:(identity|l10n|hooks|reminders|live_activity|widget|passkeys|app_lock|watch|gym_ui):' HEAD -- lib ios; then
    die "patched output committed in HEAD (above)"
  fi
  if git grep -n -E 'org\.lamaral\.wger|HG522KG7YY|<string>Freya</string>' HEAD -- ios; then
    die "Freya identity committed in HEAD under ios/ (above)"
  fi
  local base
  base=$(git merge-base HEAD "$UPSTREAM_REF") || die "no merge-base with $UPSTREAM_REF (git fetch upstream?)"
  git diff --quiet "$base" HEAD -- ios/Runner/Assets.xcassets/AppIcon.appiconset \
    || die "AppIcon set in HEAD differs from the upstream base ${base:0:8} (icons are build output, never committed)"
  echo "== leak OK"
}

mode_drift() {
  # The manifest as applied must still be on disk (Drive sync, editors, stray tools): B2 drift guard.
  [ -f build/lamaral/manifest.sha256 ] || die "no build/lamaral/manifest.sha256 (run apply first)"
  python3 tool/lamaral/manifest.py check build/lamaral/manifest.sha256 || die "patched tree drifted after apply"
  python3 tool/lamaral/manifest.py arb-check || die "ARB edits missing"
  echo "== drift OK"
}

mode_core() {
  need_flutter
  if [ ! -d test/lamaral/core ]; then echo "no test/lamaral/core yet (skipped)"; echo "== core OK"; return; fi
  "$FLUTTER" test test/lamaral/core || die "flutter test test/lamaral/core"
  echo "== core OK"
}

swift_typechecks() {
  local sdk_fw="$(dirname "$FLUTTER")/cache/artifacts/engine/ios-release/Flutter.xcframework/ios-arm64"
  xcrun -sdk iphoneos swiftc -c -wmo -parse-as-library -swift-version 5 -target arm64-apple-ios16.2 \
    -module-name WgerRestWidget -o /dev/null \
    ios/RestActivity/RestAttributes.swift ios/RestActivity/RestWidget.swift || die "extension Swift compile"
  echo "EXT-OK"
  xcrun -sdk iphoneos swiftc -typecheck -parse-as-library -swift-version 5 -target arm64-apple-ios15.0 \
    -F "$sdk_fw" ios/RestActivity/RestAttributes.swift ios/RestActivity/RestActivityPlugin.swift \
    || die "Runner plugin Swift typecheck"
  echo "PLUGIN-OK"
}

mode_swift() {
  local feature=${1:-}
  swift_typechecks
  local dirs=()
  if [ -n "$feature" ]; then dirs=("test/lamaral/$feature/swift"); else
    for f in "${FEATURES[@]}"; do dirs+=("test/lamaral/$f/swift"); done
  fi
  local work n=0
  work=$(mktemp -d -t freya-swift)
  for d in "${dirs[@]}"; do
    [ -d "$d" ] || continue
    for t in "$d"/*_test.swift; do
      [ -f "$t" ] || continue
      # first line: // sources: tool/lamaral/swift/a.swift tool/lamaral/swift/b.swift
      local srcs
      srcs=$(head -1 "$t" | sed -n 's#^// sources:##p')
      # shellcheck disable=SC2086
      xcrun swiftc -parse-as-library -o "$work/$(basename "$t" .swift)" "$t" $srcs || die "swiftc $t"
      "$work/$(basename "$t" .swift)" || die "swift test $t"
      n=$((n + 1))
    done
  done
  rm -rf "$work"
  echo "swift tests run: $n"
  echo "== swift OK"
}

mode_checks() {
  # Every feature's extra checks (they work on the on and the off tree); `test.sh <feature>` runs one of them.
  local f
  for f in "${FEATURES[@]}"; do
    if [ ! -f "tool/lamaral/checks/$f.sh" ]; then
      ! grep -qx "$f=on" tool/lamaral/features.conf || die "feature $f is on but has no tool/lamaral/checks/$f.sh"
      continue
    fi
    bash "tool/lamaral/checks/$f.sh" || die "checks/$f.sh"
  done
  echo "== checks OK"
}

mode_suite() {
  need_flutter
  mkdir -p build/lamaral
  rm -f build/lamaral/test-results.json
  # Berlin as CI pins it: upstream's daylight-saving tests skip in a zone without DST, which would move the count.
  TZ=Europe/Berlin "$FLUTTER" test --exclude-tags golden --reporter compact \
    --file-reporter json:build/lamaral/test-results.json >build/lamaral/test-suite.log 2>&1 || true
  tail -1 build/lamaral/test-suite.log
  python3 tool/lamaral/check_results.py build/lamaral/test-results.json tool/lamaral/known_failures.txt \
    --root . --min-passed "$MIN_PASSED" --max-skipped "$MAX_SKIPPED" || die "suite results differ from known_failures.txt (log: build/lamaral/test-suite.log)"
  # our own tests once more in a zone without DST and behind UTC, where a local-time assumption would show
  TZ=America/Sao_Paulo "$FLUTTER" test --reporter compact test/lamaral >build/lamaral/test-suite-sao-paulo.log 2>&1 ||
    die "flutter test test/lamaral with TZ=America/Sao_Paulo (log: build/lamaral/test-suite-sao-paulo.log)"
  tr '\r' '\n' <build/lamaral/test-suite-sao-paulo.log | tail -1
  echo "== suite OK"
}

mode_verify_known() {
  need_flutter
  tool/lamaral/apply-identity.sh --restore-only
  "$FLUTTER" gen-l10n >/dev/null
  local rc=0
  # every file named in known_failures.txt must pass completely on clean upstream
  local files=()
  while IFS= read -r f; do files+=("$f"); done < <(grep -vE '^[[:space:]]*(#|$)' tool/lamaral/known_failures.txt | sed 's/::.*//' | sort -u)
  "$FLUTTER" test "${files[@]}" || rc=$?
  tool/lamaral/apply-identity.sh | tail -1
  "$FLUTTER" gen-l10n >/dev/null
  [ "$rc" = 0 ] || die "known failures do not all pass on clean upstream"
  echo "== verify-known OK"
}

mode_feature() {
  local f=$1
  need_flutter
  [ -d "test/lamaral/$f" ] || die "no tests for $f"
  "$FLUTTER" test "test/lamaral/$f/" || die "flutter test test/lamaral/$f"
  if [ -f "tool/lamaral/checks/$f.sh" ]; then bash "tool/lamaral/checks/$f.sh" || die "checks/$f.sh"; fi
  echo "== $f OK"
}

cmd=${1:-all}
case "$cmd" in
  all) mode_leak; mode_py; mode_verify_known; mode_apply; mode_analyze; mode_swift; mode_checks; mode_suite; mode_drift
       echo "== all OK" ;;
  py) mode_py ;;
  apply) mode_apply ;;
  analyze) mode_analyze ;;
  leak) mode_leak ;;
  drift) mode_drift ;;
  core) mode_core ;;
  swift) mode_swift "${2:-}" ;;
  checks) mode_checks ;;
  suite) mode_suite ;;
  verify-known) mode_verify_known ;;
  reminders|live_activity|widget|passkeys|app_lock|watch|gym_ui) mode_feature "$cmd" ;;
  *) echo "usage: $0 [all|py|apply|analyze|leak|drift|core|swift [<feature>]|checks|suite|verify-known|reminders|live_activity|widget|passkeys|app_lock|watch|gym_ui]" >&2; exit 2 ;;
esac
