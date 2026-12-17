#!/usr/bin/env bash
# Checks for the Freya Apple Watch app, stage 1 (health runbooks/freya-watch-complications-PLAN.md v5 §7.1, §12).
# 1. FreyaWatchCore host tests (test/lamaral/watch/swift/*_test.swift, same convention as test.sh mode_swift)
# 2. static rules: Core is Foundation-only, logging rule, HealthKit scopes only via HealthScopes, plist/entitlements
# 3. xcodegen: FreyaWatch.xcodeproj is in sync with project.yml
# 4. xcodebuild Debug + Release for generic/platform=watchOS Simulator (no signing), built-product checks
# Skips (exit 0) when features.conf has watch=off. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "watch check FAILED: $*" >&2; exit 1; }
W=tool/lamaral/watch
APP=$W/FreyaWatch
CORE=$W/FreyaWatchCore
PB=/usr/libexec/PlistBuddy

state=$(grep -E '^watch=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on) ;;
  off) echo "watch=off in features.conf: watch checks skipped"; echo "== watch checks OK"; exit 0 ;;
  *) fail "watch= missing or not on/off in features.conf" ;;
esac

work=$(mktemp -d -t freya-watch)
trap 'rm -rf "$work"' EXIT

# 1. Host tests -------------------------------------------------------------------------------------------------
n=0
for t in test/lamaral/watch/swift/*_test.swift; do
  [ -f "$t" ] || continue
  srcs=$(head -1 "$t" | sed -n 's#^// sources:##p')
  [ -n "$srcs" ] || fail "$t has no '// sources:' first line"
  # shellcheck disable=SC2086
  xcrun swiftc -parse-as-library -o "$work/$(basename "$t" .swift)" "$t" $srcs || fail "swiftc $t"
  "$work/$(basename "$t" .swift)" || fail "host test $t"
  n=$((n + 1))
done
[ "$n" -ge 4 ] || fail "expected at least 4 watch host test files, ran $n"
echo "watch host test files run: $n"

# 2. Static rules -----------------------------------------------------------------------------------------------
bad=$(grep -lE '^import (SwiftUI|HealthKit|WatchConnectivity|WatchKit|UIKit|WidgetKit)' "$CORE"/*.swift || true)
[ -z "$bad" ] || fail "FreyaWatchCore must be Foundation-only: $bad"
# Logging rule (PROTOCOL §7): no print/NSLog/dump; os_log only through Log (fixed StaticString codes)
! grep -nE '\b(print|NSLog|debugPrint|dump)\(' "$APP"/*.swift "$CORE"/*.swift || fail "print/NSLog in watch sources"
! grep -nE 'Log\.(code|count|error)\("[^"]*\\\(' "$APP"/*.swift || fail "interpolated value in a log code"
# HealthKit types only from FreyaWatchCore.HealthScopes (§7.1); no history queries; no workout metadata
other=$(grep -ohE 'forIdentifier: \.[A-Za-z]+|HKQuantityTypeIdentifier\.[A-Za-z]+|HKCategoryType|HKCorrelationType|HKCharacteristicType|HKClinicalType' \
  "$APP"/*.swift | grep -vx 'forIdentifier: \.heartRate' || true)
[ -z "$other" ] || fail "HealthKit type outside HealthScopes: $other"
! grep -nE 'HKSampleQuery|HKStatisticsQuery|HKAnchoredObjectQuery|HKObserverQuery|enableBackgroundDelivery|addMetadata' \
  "$APP"/*.swift || fail "HealthKit history query, background delivery or workout metadata in the watch app"
grep -q 'HealthScopes.share' "$APP/Workout.swift" && grep -q 'HealthScopes.read' "$APP/Workout.swift" \
  || fail "Workout.swift does not build its scopes from HealthScopes"

# Info.plist
plutil -lint "$APP/Info.plist" >/dev/null || fail "Info.plist invalid"
p() { $PB -c "Print :$1" "$APP/Info.plist" 2>/dev/null; }
[ "$(p WKCompanionAppBundleIdentifier)" = org.lamaral.wger ] || fail "WKCompanionAppBundleIdentifier"
[ "$(p WKApplication)" = true ] || fail "WKApplication"
p WKBackgroundModes | grep -qx '[[:space:]]*workout-processing' || fail "WKBackgroundModes lacks workout-processing"
[ "$(p WKBackgroundModes | grep -c '^[[:space:]]*[a-z]')" = 1 ] || fail "WKBackgroundModes has more than workout-processing"
[ -n "$(p NSHealthShareUsageDescription)" ] && [ -n "$(p NSHealthUpdateUsageDescription)" ] || fail "HealthKit purpose strings"
[ "$(p CFBundleDevelopmentRegion)" = pt-BR ] || fail "development region is not pt-BR"
[ "$(p CFBundleShortVersionString)" = '$(MARKETING_VERSION)' ] && [ "$(p CFBundleVersion)" = '$(CURRENT_PROJECT_VERSION)' ] \
  || fail "versions must come from MARKETING_VERSION / CURRENT_PROJECT_VERSION"

# Entitlements: HealthKit without extras, watch-only App Group
E="$APP/FreyaWatch.entitlements"
plutil -lint "$E" >/dev/null || fail "entitlements invalid"
[ "$($PB -c 'Print :com.apple.developer.healthkit' "$E")" = true ] || fail "HealthKit entitlement missing"
! grep -q 'com.apple.developer.healthkit.background-delivery' "$E" || fail "HealthKit background-delivery present"
access=$($PB -c 'Print :com.apple.developer.healthkit.access' "$E" 2>/dev/null | grep -cvE '^(Array \{|\})$' || true)
[ "$access" = 0 ] || fail "HealthKit access list must be empty (no clinical records)"
groups=$($PB -c 'Print :com.apple.security.application-groups' "$E" | sed -n 's/^[[:space:]]*\(group\..*\)$/\1/p')
[ "$groups" = group.org.lamaral.wger.watch ] || fail "App Group must be exactly group.org.lamaral.wger.watch (got: $groups)"
n=$(grep -c '^[[:space:]]*<key>' "$E")
[ "$n" = 3 ] || fail "entitlements have $n keys (expected healthkit, healthkit.access, application-groups)"

python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["sourceLanguage"]=="pt-BR"' "$APP/Localizable.xcstrings" \
  || fail "Localizable.xcstrings invalid or not pt-BR"
for g in 'xcuserdata/' '*.xcresult' '*.xcarchive' '*.ipa' 'build/'; do
  grep -qxF "$g" "$W/.gitignore" || fail "$W/.gitignore lacks $g"
done

# 3. xcodegen in sync -------------------------------------------------------------------------------------------
command -v xcodegen >/dev/null || fail "xcodegen not installed (brew install xcodegen)"
cp -R "$W/FreyaWatch.xcodeproj" "$work/before.xcodeproj"
(cd "$W" && xcodegen generate --quiet) || fail "xcodegen generate"
if ! diff -r -x xcuserdata "$work/before.xcodeproj" "$W/FreyaWatch.xcodeproj" >/dev/null; then
  diff -r -x xcuserdata "$work/before.xcodeproj" "$W/FreyaWatch.xcodeproj" | head -20 >&2 || true
  rm -rf "$W/FreyaWatch.xcodeproj" && cp -R "$work/before.xcodeproj" "$W/FreyaWatch.xcodeproj"
  fail "FreyaWatch.xcodeproj is out of sync with project.yml (run: cd $W && xcodegen generate)"
fi
echo "xcodegen: project in sync"

# 4. Simulator builds (no signing) -------------------------------------------------------------------------------
for cfg in Debug Release; do
  xcodebuild -project "$W/FreyaWatch.xcodeproj" -scheme FreyaWatch -configuration "$cfg" \
    -destination 'generic/platform=watchOS Simulator' -derivedDataPath "$work/dd" \
    CODE_SIGNING_ALLOWED=NO MARKETING_VERSION=9.9.9 CURRENT_PROJECT_VERSION=99 build >"$work/build-$cfg.log" 2>&1 \
    || { grep -E 'error:' "$work/build-$cfg.log" | head -20 >&2; fail "xcodebuild $cfg"; }
  built="$work/dd/Build/Products/$cfg-watchsimulator/FreyaWatch.app"
  [ -d "$built" ] || fail "$cfg: FreyaWatch.app not built"
  bp() { $PB -c "Print :$1" "$built/Info.plist" 2>/dev/null; }
  [ "$(bp CFBundleIdentifier)" = org.lamaral.wger.watchkitapp ] || fail "$cfg: bundle id"
  [ "$(bp CFBundleShortVersionString)" = 9.9.9 ] && [ "$(bp CFBundleVersion)" = 99 ] || fail "$cfg: versions not from the command line"
  [ "$(bp MinimumOSVersion)" = 26.0 ] || fail "$cfg: deployment target is not watchOS 26.0"
  [ -d "$built/pt-BR.lproj" ] && [ -d "$built/en.lproj" ] || fail "$cfg: pt-BR/en localizations missing"
  if [ "$cfg" = Release ]; then
    [ ! -e "$built/copy_basic.json" ] || fail "Release bundles the DEBUG fixture"
    ! strings "$built/FreyaWatch" | grep -q 'FreyaFixture' || fail "Release contains the DEBUG fixture launch code"
  fi
  echo "xcodebuild $cfg: OK"
done

echo "== watch checks OK"
