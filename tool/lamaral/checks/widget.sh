#!/usr/bin/env bash
# Extra checks for the Home Screen widget (health runbooks/freya-widget-PLAN.md §9, §10.2), run by
# `tool/lamaral/test.sh widget` and `all`. Works on the patched (on) and the restored (off) tree. The Swift
# typechecks of the patched hosts (extension at iOS 16.2, Runner core at 15.0) and the T1–T21 host tests
# (test/lamaral/widget/swift/logic_test.swift) run in `test.sh swift`.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "widget check FAILED: $*" >&2; exit 1; }
ATTR=ios/RestActivity/RestAttributes.swift
PLUG=ios/RestActivity/RestActivityPlugin.swift
WIDG=ios/RestActivity/RestWidget.swift
RUNNER_ENT=ios/Runner/Runner.entitlements
EXT_ENT=tool/lamaral/ios/FreyaRestWidget.entitlements
PBX=ios/Runner.xcodeproj/project.pbxproj
GROUP=group.org.lamaral.wger
SW=tool/lamaral/swift/widget

has_group() { /usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups' "$1" 2>/dev/null | grep -qx "[[:space:]]*$GROUP"; }

# The extension's entitlements file is committed (not patched output): always valid, always the group.
plutil -lint "$EXT_ENT" >/dev/null || fail "$EXT_ENT is not a valid plist"
has_group "$EXT_ENT" || fail "$EXT_ENT lacks $GROUP"

state=$(grep -E '^widget=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    # Markers: each append / insert exactly as often as applied (convention 7; W2 = 3 build configurations)
    for pair in "$ATTR:shared" "$PLUG:store" "$PLUG:plugin" "$WIDG:logic" "$WIDG:ext"; do
      f=${pair%%:*}; m=${pair##*:}
      n=$(grep -c "lamaral:widget:$m begin" "$f" || true)
      [ "$n" = 1 ] || fail "marker lamaral:widget:$m found $n times in $f (expected 1)"
      n=$(grep -c "lamaral-end:widget:$m\$" "$f" || true)
      [ "$n" = 1 ] || fail "end marker lamaral-end:widget:$m found $n times in $f (expected 1)"
    done
    n=$(grep -c 'lamaral:widget:group-runner' "$RUNNER_ENT" || true)
    [ "$n" = 1 ] || fail "group-runner marker found $n times in $RUNNER_ENT"
    plutil -lint "$RUNNER_ENT" >/dev/null || fail "$RUNNER_ENT is not a valid plist after W1"
    has_group "$RUNNER_ENT" || fail "$RUNNER_ENT lacks $GROUP"
    n=$(grep -c 'CODE_SIGN_ENTITLEMENTS = ' "$PBX" || true)
    [ "$n" = 6 ] || fail "pbxproj has $n CODE_SIGN_ENTITLEMENTS lines (expected 3 Runner + 3 extension)"
    n=$(grep -c "CODE_SIGN_ENTITLEMENTS = ../$EXT_ENT; /\* lamaral:widget:ext-entitlements \*/" "$PBX" || true)
    [ "$n" = 3 ] || fail "pbxproj has $n extension entitlement lines (expected 3)"
    # The two tagged registration lines survived the tag filter
    grep -q 'if #available(iOS 16.2, \*), let r = registry.registrar(forPlugin: "FreyaWidgetPlugin") { FreyaWidgetPlugin.register(with: r) }' "$PLUG" \
      || fail "FreyaWidgetPlugin registration line (behind #available(iOS 16.2, *), contract conv. 6) missing in $PLUG"
    grep -qE '^    FreyaTodayWidgets\.all' "$WIDG" || fail "FreyaTodayWidgets.all missing from FreyaWidgets.all in $WIDG"
    ;;
  off)
    n=$(cat "$ATTR" "$PLUG" "$WIDG" ios/Runner/*.swift | grep -cE 'FreyaToday|FreyaWidget(Plugin|Store|Snapshot|Shared)' || true)
    [ "$n" = 0 ] || fail "widget=off but widget Swift appears $n times in the Swift sources"
    ! grep -q 'lamaral:widget' "$ATTR" "$PLUG" "$WIDG" "$RUNNER_ENT" "$PBX" || fail "widget=off but a marker is present"
    ! grep -q 'application-groups' "$RUNNER_ENT" || fail "widget=off but Runner has an App Group"
    n=$(grep -c 'CODE_SIGN_ENTITLEMENTS = ' "$PBX" || true)
    [ "$n" = 3 ] || fail "widget=off but pbxproj has $n CODE_SIGN_ENTITLEMENTS lines (expected 3)"
    ;;
  *) fail "widget= missing or not on/off in features.conf" ;;
esac

# Convention 6: snippets carry no marker; Dart never mentions one
! grep -rnE 'lamaral(-end)?:' "$SW" || fail "a widget snippet contains a marker"
! grep -rn 'lamaral:widget:' lib/lamaral || fail "lib/lamaral mentions a widget marker"
# Contract: patch files never guard themselves on the feature flag (apply-identity skips disabled features)
! grep -nE 'features\.conf|FEATURES|\.enabled\(' tool/lamaral/patches/50_widget.py || fail "50_widget.py self-guards"
# Convention 5: strings are top-level functions
! grep -nw 'class' lib/lamaral/widget/strings.dart || fail "widget strings.dart declares a class"
# Swift and Dart agree on the wire constants
grep -q "freyaWidgetChannelName = 'org.lamaral.freya/widget'" lib/lamaral/widget/widget_channel.dart \
  && grep -q '"org.lamaral.freya/widget"' "$SW/freya_widget_plugin.swift" || fail "channel names differ"
grep -q "freyaWidgetKind = 'FreyaToday'" lib/lamaral/widget/widget_channel.dart \
  && grep -q 'static let kind = "FreyaToday"' "$SW/freya_widget_shared.swift" || fail "widget kinds differ"
grep -q 'kFreyaWidgetMaxBytes = 16384;' lib/lamaral/widget/snapshot.dart \
  && grep -q 'static let maxBytes = 16_384' "$SW/freya_widget_shared.swift" || fail "size limits differ"
grep -q 'kFreyaWidgetSnapshotVersion = 1;' lib/lamaral/widget/snapshot.dart \
  && grep -q 'static let version = 1$' "$SW/freya_widget_shared.swift" || fail "schema versions differ"
grep -q "static let appGroup = \"$GROUP\"" "$SW/freya_widget_shared.swift" || fail "Swift App Group id differs"
# Privacy (plan §8): names, exercises and weight are .privacySensitive() — per named view (review N2), not a total
# count: <struct> <minimum count of .privacySensitive() in its body>
TW="$SW/freya_today_widget.swift"
struct_body() { awk -v s="struct $1:" 'index($0, s) == 1 { on = 1 } on && /^}/ { print; exit } on' "$TW"; }
for pair in FreyaTodayDayName:1 FreyaTodayMediumView:1 FreyaTodayBody:1 FreyaWeightBlock:2; do
  v=${pair%%:*}; want=${pair##*:}
  body=$(struct_body "$v")
  [ -n "$body" ] || fail "view $v not found in $TW"
  n=$(printf '%s\n' "$body" | grep -c '\.privacySensitive()' || true)
  [ "$n" -ge "$want" ] || fail "$v has $n .privacySensitive() (expected >= $want: day name / exercises / weight)"
done
# StandBy (review C1 = security F1): both views gate day name, exercises and weight on FreyaTodayLogic.visibility
for v in FreyaTodaySmallView FreyaTodayMediumView; do
  body=$(struct_body "$v")
  printf '%s\n' "$body" | grep -q 'FreyaTodayLogic.visibility(model, showsBackground: showsBackground)' \
    || fail "$v does not compute FreyaTodayLogic.visibility"
  for k in dayName exercises weight; do
    printf '%s\n' "$body" | grep -q "vis\.$k" || fail "$v does not gate on vis.$k"
  done
  ! printf '%s\n' "$body" | grep -q 'showDetails: showsBackground' || fail "$v bypasses visibility"
done
# Review C3: read refuses while protected data is unavailable; security F3: the file sits in a backup-excluded folder
grep -A2 'static func read() throws -> String?' "$SW/freya_widget_store.swift" | grep -q 'isProtectedDataAvailable' \
  || fail "FreyaWidgetStore.read does not check isProtectedDataAvailable"
grep -q 'FreyaWidgetShared.prepareFolder(in: container)' "$SW/freya_widget_store.swift" \
  || fail "FreyaWidgetStore.write does not prepare the backup-excluded folder"
grep -q '@Parameter(title: "Mostrar peso", default: false)' "$SW/freya_widget_shared.swift" || fail "Mostrar peso default"
# Contract delta 2026-12-14: the logic snippet compiles standalone
grep -qx 'import Foundation' "$SW/freya_widget_logic.swift" || fail "freya_widget_logic.swift lacks import Foundation"
echo "widget checks OK ($state)"
