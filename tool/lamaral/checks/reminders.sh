#!/usr/bin/env bash
# Extra checks for the reminders feature (health runbooks/freya-reminders-PLAN.md §14.8), run by
# `tool/lamaral/test.sh reminders` after its Dart tests. Works on the patched (on) and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

DASH=lib/core/dashboard.dart
fail() { echo "reminders check FAILED: $*" >&2; exit 1; }

state=$(grep -E '^reminders=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    for m in dash-import dash-banner; do
      n=$(grep -c "lamaral:reminders:$m" "$DASH" || true)
      [ "$n" = 1 ] || fail "marker lamaral:reminders:$m found $n times in $DASH (expected 1)"
    done
    grep -qE "^import 'package:wger/lamaral/reminders/ui/missed_day_banner.dart'; // lamaral:reminders:dash-import$" "$DASH" \
      || fail "the banner import is not on its own line in $DASH"
    grep -q '        return const FreyaMissedDayBanner(child: DashboardRoutineWidget());' "$DASH" \
      || fail "the dashboard routines card is not wrapped"
    ;;
  off)
    git diff --quiet -- "$DASH" || fail "reminders=off but $DASH differs from HEAD"
    ;;
  *) fail "reminders= missing or not on/off in features.conf" ;;
esac

# P8: strings are top-level consts/functions (no type with only static members)
! grep -nwE 'class' lib/lamaral/reminders/strings.dart || fail "lib/lamaral/reminders/strings.dart declares a class"

# C10: no feature self-guards in the patch file
! grep -nE 'FreyaFeatures|features' tool/lamaral/patches/30_reminders.py || fail "30_reminders.py references the feature roster"

# Leak guard (contract): no reminders marker committed outside lib/lamaral
if git grep -n 'lamaral:reminders' HEAD -- lib ios ':!lib/lamaral'; then
  fail "a reminders marker is committed in HEAD (above)"
fi

echo "reminders checks OK ($state)"
