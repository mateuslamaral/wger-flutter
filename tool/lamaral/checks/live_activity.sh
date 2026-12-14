#!/usr/bin/env bash
# Extra checks for the whole-workout Live Activity (health runbooks/freya-live-activity-PLAN.md §12.4: S-4, S-5
# markers, S-8, S-9), run by `tool/lamaral/test.sh live_activity` after its Dart tests. Works on the patched (on)
# and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "live_activity check FAILED: $*" >&2; exit 1; }
ATTR=ios/RestActivity/RestAttributes.swift
PLUG=ios/RestActivity/RestActivityPlugin.swift
WIDG=ios/RestActivity/RestWidget.swift

state=$(grep -E '^live_activity=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    # Markers: each append exactly once (convention 7)
    for pair in "$ATTR:model" "$ATTR:attributes" "$PLUG:plugin" "$WIDG:widget"; do
      f=${pair%%:*}; m=${pair##*:}
      n=$(grep -c "lamaral:live_activity:$m begin" "$f" || true)
      [ "$n" = 1 ] || fail "marker lamaral:live_activity:$m found $n times in $f (expected 1)"
      n=$(grep -c "lamaral-end:live_activity:$m\$" "$f" || true)
      [ "$n" = 1 ] || fail "end marker lamaral-end:live_activity:$m found $n times in $f (expected 1)"
    done
    # The two tagged registration lines survived the tag filter
    grep -q 'registrar(forPlugin: "FreyaWorkoutActivityPlugin") { FreyaWorkoutActivityPlugin.register(with: r) }' "$PLUG" \
      || fail "plugin registration line missing in $PLUG"
    grep -qE '^    FreyaWorkoutWidget\(\)' "$WIDG" || fail "FreyaWorkoutWidget() missing from FreyaWidgets.all in $WIDG"
    # S-4: weight fields are read only inside struct FreyaExpandedBottom (decision E2)
    bad=$(awk '
      /^(@MainActor )?(struct|enum|extension|final class|class|func) / {
        name = $0; sub(/^(@MainActor )?(struct|enum|extension|final class|class|func) /, "", name); sub(/[^A-Za-z0-9_].*/, "", name)
      }
      /\.(detail|nextDetail)([^A-Za-z0-9_]|$)/ { if (name != "FreyaExpandedBottom") print FILENAME ":" FNR ": " name ": " $0 }
    ' "$WIDG")
    [ -z "$bad" ] || fail "weight field read outside FreyaExpandedBottom:
$bad"
    grep -q 'struct FreyaExpandedBottom' "$WIDG" || fail "FreyaExpandedBottom missing"
    # S-10 (review fix 7): every Text showing the weight inside FreyaExpandedBottom is .privacySensitive()
    nw=$(awk '/^struct FreyaExpandedBottom/{f=1} f&&/^}/{f=0} f&&/Text\(w\)/' "$WIDG" | grep -c . || true)
    np=$(awk '/^struct FreyaExpandedBottom/{f=1} f&&/^}/{f=0} f&&/Text\(w\)/&&/\.privacySensitive\(\)/' "$WIDG" | grep -c . || true)
    [ "$nw" -ge 1 ] && [ "$nw" = "$np" ] || fail "weight Text in FreyaExpandedBottom without .privacySensitive() ($np of $nw)"
    # S-11 (review fix 6): every ActivityContent of the Freya plugin section carries relevanceScore 100
    sect=$(awk '/lamaral:live_activity:plugin begin/{f=1} f; /lamaral-end:live_activity:plugin$/{f=0}' "$PLUG")
    nc=$(echo "$sect" | grep -c 'ActivityContent(' || true)
    nr=$(echo "$sect" | grep -c 'ActivityContent(state: .*relevanceScore: Self.relevanceScore)' || true)
    echo "$sect" | grep -q 'static let relevanceScore: Double = 100' && [ "$nc" -ge 2 ] && [ "$nc" = "$nr" ] \
      || fail "a Freya ActivityContent without relevanceScore 100 ($nr of $nc)"
    ;;
  off)
    # S-9: nothing of the Live Activity reaches the Swift (tagged lines dropped, no append)
    n=$(cat "$ATTR" "$PLUG" "$WIDG" ios/Runner/*.swift | grep -c 'FreyaWorkout' || true)
    [ "$n" = 0 ] || fail "live_activity=off but FreyaWorkout appears $n times in the Swift sources"
    ! grep -q 'lamaral:live_activity' "$ATTR" "$PLUG" "$WIDG" || fail "live_activity=off but a marker is present"
    ;;
  *) fail "live_activity= missing or not on/off in features.conf" ;;
esac

# S-8: lock-safe lines never come from upstream's setOf (which appends the weight)
if grep -rnE "workout_notification_content\.dart|\bsetOf\(" lib/lamaral/live_activity/; then
  fail "lib/lamaral/live_activity uses upstream's notification content (above)"
fi
# One dismissTtl only (FreyaLaRules): the plugin's dead copy was removed (implementation review fix 9)
! grep -n 'dismissTtl' tool/lamaral/swift/live_activity/plugin.swift || fail "plugin.swift declares a dismissTtl again"
grep -q 'static let dismissTtl: TimeInterval = 5 \* 3600' tool/lamaral/swift/live_activity/model.swift \
  || fail "rules dismissTtl != 5 h"
grep -q 'const DEFAULT_DURATION = Duration(hours: 5);' lib/features/routines/providers/gym_state.dart \
  || fail "DEFAULT_DURATION is no longer 5 h (update the Swift dismissTtl)"
grep -q 'const kDismissTtl = DEFAULT_DURATION;' lib/lamaral/live_activity/content.dart || fail "kDismissTtl"
grep -q 'static let maxEncodedBytes = 3500' tool/lamaral/swift/live_activity/model.swift \
  && grep -q 'const kLaMaxEncodedBytes = 3500;' lib/lamaral/live_activity/protocol.dart \
  || fail "Swift and Dart size limits differ"
grep -q "kLaChannel = 'org.lamaral.freya/workout_activity'" lib/lamaral/live_activity/protocol.dart \
  && grep -q 'channelName = "org.lamaral.freya/workout_activity"' tool/lamaral/swift/live_activity/plugin.swift \
  || fail "channel names differ"

# Convention 5: strings are top-level functions; protocol is top-level consts
! grep -nwE 'class' lib/lamaral/live_activity/strings.dart lib/lamaral/live_activity/protocol.dart \
  || fail "LA strings/protocol declare a class"
# Convention 6: snippets never carry a marker
! grep -nE 'lamaral(-end)?:' tool/lamaral/swift/live_activity/*.swift || fail "a snippet contains a marker"
# Convention 10: no feature self-guards in the patch file
! grep -nE 'FreyaFeatures|features|enabled\(' tool/lamaral/patches/40_live_activity.py \
  || fail "40_live_activity.py references the feature roster"
# Leak guard (contract): no live_activity marker committed outside lib/lamaral
if git grep -n 'lamaral:live_activity' HEAD -- lib ios ':!lib/lamaral'; then
  fail "a live_activity marker is committed in HEAD (above)"
fi

echo "live_activity checks OK ($state)"
