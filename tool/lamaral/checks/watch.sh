#!/usr/bin/env bash
# Checks for the Freya Apple Watch app + complications, stages 1–2 (health runbooks/freya-watch-complications-PLAN.md
# v5 §2.2, §6, §7.1, §12; security review W-F6, W-F7).
# 1. FreyaWatchCore host tests (test/lamaral/watch/swift/*_test.swift, same convention as test.sh mode_swift)
# 2. static rules: Core is Foundation-only, logging rule, HealthKit scopes only via HealthScopes, plist/entitlements
# 3. xcodegen: FreyaWatch.xcodeproj is in sync with project.yml
# 4. xcodebuild Debug + Release for generic/platform=watchOS Simulator (no signing): app + embedded widget extension
# 5. xcodebuild Release for real watches, generic/platform=watchOS (no signing): compiles arm64_32 (32-bit Int, Series
#    4–8 and SE) like the release archive does; the simulator builds are 64-bit only (build 2026122901 failed on it)
# Skips (exit 0) when features.conf has watch=off. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "watch check FAILED: $*" >&2; exit 1; }
W=tool/lamaral/watch
APP=$W/FreyaWatch
CORE=$W/FreyaWatchCore
WID=$W/FreyaWatchWidgets
PB=/usr/libexec/PlistBuddy

state=$(grep -E '^watch=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    # phone side of the patched tree (80_watch + H8); skipped on a restored (unpatched) tree
    if grep -q 'lamaral:hooks:h8-early' ios/Runner/AppDelegate.swift 2>/dev/null; then
      P=ios/RestActivity/RestActivityPlugin.swift
      grep -q 'final class FreyaWatchBridge' "$P" || fail "watch bridge not appended"
      grep -q 'FreyaWatchPlugin.register' "$P" || fail "watch plugin never registered"
      grep -q 'FreyaWatchBridge.shared.activate()' "$P" || fail "H8 FreyaEarlyLaunch does not activate the bridge"
      grep -q 'struct IniciarTreinoNoRelogioIntent' "$P" || fail "arrival-automation intent not appended"
    fi
    ;;
  off)
    # plan §12: watch=off → no watch marker, no bridge, H8 a no-op (FreyaEarlyLaunch.run() with no feature line)
    ! grep -rq 'lamaral:watch:\|FreyaWatchBridge\|FreyaWatchPlugin\|IniciarTreinoNoRelogioIntent' ios \
        --include=*.swift --include=*.plist || fail "watch=off but watch native code is present in ios/"
    echo "watch=off in features.conf: watch app checks skipped (off-state asserts passed)"; echo "== watch checks OK"; exit 0 ;;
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
[ "$n" -ge 5 ] || fail "expected at least 5 watch host test files, ran $n"
echo "watch host test files run: $n"

# 2. Static rules -----------------------------------------------------------------------------------------------
bad=$(grep -lE '^import (SwiftUI|HealthKit|WatchConnectivity|WatchKit|UIKit|WidgetKit)' "$CORE"/*.swift || true)
[ -z "$bad" ] || fail "FreyaWatchCore must be Foundation-only: $bad"
# Logging rule (PROTOCOL §7): no print/NSLog/dump; os_log only through Log (fixed StaticString codes)
! grep -nE '\b(print|NSLog|debugPrint|dump|os_log)\(' "$APP"/*.swift "$CORE"/*.swift "$WID"/*.swift || fail "print/NSLog in watch sources"
# W-F9 phone side: the WC bridge, inbox and intent never log
! grep -nE '\b(print|NSLog|debugPrint|dump|os_log)\(|Logger\(' tool/lamaral/swift/watch/*.swift || fail "logging in the phone watch bridge"
! grep -nE 'Log\.(code|count|error)\("[^"]*\\\(' "$APP"/*.swift "$WID"/*.swift || fail "interpolated value in a log code"
# Complications (W-F6): the widget reads only the weight-free snapshot; the App Group holds nothing else
! grep -nE '^import (HealthKit|WatchConnectivity|WatchKit)' "$WID"/*.swift || fail "widget imports HealthKit/WC/WatchKit"
! grep -nE 'WatchCopy|EventQueue|QueueStore|SessionState|copy\.json|session\.json|Inbound' "$WID"/*.swift \
  || fail "widget touches the routine copy, the queue or the session"
[ "$(grep -l 'containerURL(forSecurityApplicationGroupIdentifier' "$APP"/*.swift)" = "$APP/AppModel.swift" ] \
  && [ "$(grep -c 'containerURL(forSecurityApplicationGroupIdentifier' "$APP/AppModel.swift")" = 1 ] \
  && grep -A12 'containerURL(forSecurityApplicationGroupIdentifier' "$APP/AppModel.swift" | grep -q 'ComplicationSnapshot.fileName' \
  || fail "the app may use the App Group only for the complication snapshot (writeSnapshot)"
grep -q 'reloadTimelines(ofKind: ComplicationTimeline.kind)' "$APP/AppModel.swift" || fail "complication reload missing"
[ "$(grep -c 'reloadComplications()' "$APP/AppModel.swift")" -le 7 ] || fail "complication reloads beyond foreground/start/end/wipe"
# Action button intent (W-F7): one static style, no entities
grep -q 'StartWorkoutIntent' "$APP/StartWorkoutIntent.swift" || fail "StartWorkoutIntent missing"
! grep -nE 'AppEntity|EntityQuery|ReturnsValue|DynamicOptionsProvider' "$APP"/*.swift || fail "intent exposes entities/values"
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
# Exactly these two lists, nothing more (Mateus allowed these two modes, 2026-12-28): PlistBuddy's whole output
# must match, so another type, an extra or a duplicate entry fails.
# WKBackgroundModes: the workout session.
[ "$(p WKBackgroundModes)" = "$(printf 'Array {\n    workout-processing\n}')" ] \
  || fail "WKBackgroundModes must be exactly [workout-processing]"
# UIBackgroundModes audio: Apple requires the Audio background mode for haptics during a workout session (HealthKit,
# "Running workout sessions": "If your app … provides haptic feedback during the workout session, you must also add
# the Audio background mode"). The app plays no audio; it is the rest-end tap with the wrist down. On watchOS it goes
# in UIBackgroundModes: App Store Connect refuses `audio` inside WKBackgroundModes (build 2026122803, "Invalid
# Info.plist value"); an archive with this layout passed `xcodebuild -exportArchive` method validation.
[ "$(p UIBackgroundModes)" = "$(printf 'Array {\n    audio\n}')" ] \
  || fail "UIBackgroundModes must be exactly [audio]"
[ -n "$(p NSHealthShareUsageDescription)" ] && [ -n "$(p NSHealthUpdateUsageDescription)" ] || fail "HealthKit purpose strings"
[ "$(p CFBundleDevelopmentRegion)" = pt-BR ] || fail "development region is not pt-BR"
p WKSupportsLiveActivityLaunchAttributeTypes >/dev/null || fail "WKSupportsLiveActivityLaunchAttributeTypes missing (§3.4)"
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

# Widget extension: Info.plist + entitlements = the watch App Group only (no HealthKit, no keychain groups)
plutil -lint "$WID/Info.plist" >/dev/null || fail "widget Info.plist invalid"
wp() { $PB -c "Print :$1" "$WID/Info.plist" 2>/dev/null; }
[ "$(wp NSExtension:NSExtensionPointIdentifier)" = com.apple.widgetkit-extension ] || fail "widget extension point"
[ "$(wp CFBundleShortVersionString)" = '$(MARKETING_VERSION)' ] && [ "$(wp CFBundleVersion)" = '$(CURRENT_PROJECT_VERSION)' ] \
  || fail "widget versions must come from MARKETING_VERSION / CURRENT_PROJECT_VERSION"
WE="$WID/FreyaWatchWidgets.entitlements"
plutil -lint "$WE" >/dev/null || fail "widget entitlements invalid"
[ "$(grep -c '^[[:space:]]*<key>' "$WE")" = 1 ] || fail "widget entitlements must hold only application-groups"
wg=$($PB -c 'Print :com.apple.security.application-groups' "$WE" | sed -n 's/^[[:space:]]*\(group\..*\)$/\1/p')
[ "$wg" = group.org.lamaral.wger.watch ] || fail "widget App Group must be exactly group.org.lamaral.wger.watch (got: $wg)"
! grep -q 'keychain-access-groups' "$E" "$WE" || fail "keychain-access-groups on a watch target"

python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["sourceLanguage"]=="pt-BR"' "$APP/Localizable.xcstrings" \
  || fail "Localizable.xcstrings invalid or not pt-BR"
for g in 'xcuserdata/' '*.xcresult' '*.xcarchive' '*.ipa' 'build/'; do
  grep -qxF "$g" "$W/.gitignore" || fail "$W/.gitignore lacks $g"
done

# 3. xcodegen in sync -------------------------------------------------------------------------------------------
command -v xcodegen >/dev/null || fail "xcodegen not installed (brew install xcodegen)"
cp -R "$W/FreyaWatch.xcodeproj" "$work/before.xcodeproj"
(cd "$W" && xcodegen generate --quiet) || fail "xcodegen generate"
# xcshareddata: xcodegen writes an empty folder (no shared schemes); git cannot track an empty folder, so a fresh
# checkout lacks it. Excluded from the diff (a shared scheme added later would need tracking + removing this -x).
if ! diff -r -x xcuserdata -x xcshareddata "$work/before.xcodeproj" "$W/FreyaWatch.xcodeproj" >/dev/null; then
  diff -r -x xcuserdata -x xcshareddata "$work/before.xcodeproj" "$W/FreyaWatch.xcodeproj" | head -20 >&2 || true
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
  ext="$built/PlugIns/FreyaWatchWidgets.appex"
  [ -d "$ext" ] || fail "$cfg: FreyaWatchWidgets.appex not embedded in FreyaWatch.app/PlugIns"
  [ "$(ls "$built/PlugIns")" = FreyaWatchWidgets.appex ] || fail "$cfg: unexpected PlugIns: $(ls "$built/PlugIns" | tr '\n' ' ')"
  ep() { $PB -c "Print :$1" "$ext/Info.plist" 2>/dev/null; }
  [ "$(ep CFBundleIdentifier)" = org.lamaral.wger.watchkitapp.widgets ] || fail "$cfg: widget bundle id"
  [ "$(ep CFBundleShortVersionString)" = 9.9.9 ] && [ "$(ep CFBundleVersion)" = 99 ] || fail "$cfg: widget versions"
  [ "$(ep MinimumOSVersion)" = 26.0 ] || fail "$cfg: widget deployment target"
  [ -d "$ext/pt-BR.lproj" ] || fail "$cfg: widget pt-BR strings missing"
  python3 - "$built/Metadata.appintents/extract.actionsdata" <<'PY' || fail "$cfg: App Intents metadata"
import json, sys
d = json.load(open(sys.argv[1]))
assert list(d["actions"]) == ["FreyaStartWorkoutIntent"], list(d["actions"])
a = d["actions"]["FreyaStartWorkoutIntent"]
assert "com.apple.link.systemProtocol.StartWorkout" in a["systemProtocols"], a["systemProtocols"]
assert [p["name"] for p in a["parameters"]] == ["workoutStyle"], a["parameters"]
enums = {e["identifier"]: [c["identifier"] for c in e["cases"]] for e in d.get("enums", [])}
assert enums == {"FreyaWorkoutStyle": ["hoje"]}, enums
assert not d.get("entities"), "AppEntity exposed"
PY
  if [ "$cfg" = Release ]; then
    [ ! -e "$built/copy_basic.json" ] || fail "Release bundles the DEBUG fixture"
    ! strings "$built/FreyaWatch" | grep -qE 'FreyaFixture|FreyaComplications' || fail "Release contains DEBUG launch code"
    [ ! -e "$ext/copy_basic.json" ] || fail "Release widget bundles the DEBUG fixture"
  fi
  echo "xcodebuild $cfg: OK"
done

# 5. Device build (no signing): arm64_32 + arm64, as in the release archive -----------------------------------------
xcodebuild -project "$W/FreyaWatch.xcodeproj" -scheme FreyaWatch -configuration Release \
  -destination 'generic/platform=watchOS' -derivedDataPath "$work/dd" \
  CODE_SIGNING_ALLOWED=NO MARKETING_VERSION=9.9.9 CURRENT_PROJECT_VERSION=99 build >"$work/build-device.log" 2>&1 \
  || { grep -E 'error:' "$work/build-device.log" | sort -u | head -20 >&2; fail "xcodebuild Release for watchOS devices (arm64_32)"; }
dev="$work/dd/Build/Products/Release-watchos/FreyaWatch.app"
[ -d "$dev" ] || fail "device: FreyaWatch.app not built"
for bin in "$dev/FreyaWatch" "$dev/PlugIns/FreyaWatchWidgets.appex/FreyaWatchWidgets"; do
  archs=$(lipo -archs "$bin" 2>/dev/null) || fail "device: cannot read the architectures of $(basename "$bin")"
  case " $archs " in *" arm64_32 "*) ;; *) fail "device: $(basename "$bin") has no arm64_32 slice ($archs)" ;; esac
done
echo "xcodebuild Release (watchOS devices, $(lipo -archs "$dev/FreyaWatch")): OK"

echo "== watch checks OK"
