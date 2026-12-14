#!/usr/bin/env bash
# Freya test harness (health repo runbooks/freya-groundwork-PLAN.md §G3, contract v3 convention 8).
# usage: tool/lamaral/test.sh [all|py|apply|analyze|leak|core|swift [<feature>]|suite|verify-known|reminders|live_activity|widget]
#        (default: all = py → apply → analyze → leak → suite)
set -euo pipefail
cd "$(dirname "$0")/../.."

FLUTTER=${FLUTTER:-$HOME/sdk/flutter-3.47.9/bin/flutter}
DART=${DART:-$(dirname "$FLUTTER")/dart}
# Pass floor. Plan §G3 said 2592 (build 05's 2580 + 12 hidden passes). As built: 2615 upstream passes
# - 4 golden tests (--exclude-tags golden; build 05 ran them) - 26 by-design failures = 2585. The 3 extra known
# failures (en ARB identity port) passed in build 05 only because its l10n was stale (R8). Update with the reason
# when upstream adds/removes tests (rebase runbook §6.1).
MIN_PASSED=2585
FEATURES=(reminders live_activity widget)

die() { echo "FAILED: $*" >&2; exit 1; }
need_flutter() {
  "$FLUTTER" --version 2>/dev/null | head -1 | grep -q 'Flutter 3\.47\.9' || die "$FLUTTER is not Flutter 3.47.9"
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

mode_leak() {
  # No patched output in the COMMITTED tree (contract: leak guard).
  if git grep -n -E 'lamaral(-end)?:(identity|l10n|hooks|reminders|live_activity|widget):' HEAD -- lib ios ':!lib/lamaral'; then
    die "patched output committed in HEAD (above)"
  fi
  echo "== leak OK"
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

mode_suite() {
  need_flutter
  mkdir -p build/lamaral
  rm -f build/lamaral/test-results.json
  "$FLUTTER" test --exclude-tags golden --reporter compact \
    --file-reporter json:build/lamaral/test-results.json >build/lamaral/test-suite.log 2>&1 || true
  tail -1 build/lamaral/test-suite.log
  python3 tool/lamaral/check_results.py build/lamaral/test-results.json tool/lamaral/known_failures.txt \
    --root . --min-passed "$MIN_PASSED" || die "suite results differ from known_failures.txt (log: build/lamaral/test-suite.log)"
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
  all) mode_py; mode_apply; mode_analyze; mode_leak; mode_suite; echo "== all OK" ;;
  py) mode_py ;;
  apply) mode_apply ;;
  analyze) mode_analyze ;;
  leak) mode_leak ;;
  core) mode_core ;;
  swift) mode_swift "${2:-}" ;;
  suite) mode_suite ;;
  verify-known) mode_verify_known ;;
  reminders|live_activity|widget) mode_feature "$cmd" ;;
  *) echo "usage: $0 [all|py|apply|analyze|leak|core|swift [<feature>]|suite|verify-known|reminders|live_activity|widget]" >&2; exit 2 ;;
esac
