#!/usr/bin/env bash
# Extra checks for the Freya gym UI (health runbooks/freya-direction-A-PLAN.md), run by `tool/lamaral/test.sh gym_ui`
# and `all`. Works on the patched (on) and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "gym_ui check FAILED: $*" >&2; exit 1; }
MENU=lib/features/routines/widgets/gym_mode/workout_menu.dart
GYM=lib/features/routines/widgets/gym_mode/gym_mode.dart
START=lib/features/routines/widgets/gym_mode/start_page.dart
NAV=lib/features/routines/widgets/gym_mode/navigation.dart

state=$(grep -E '^gym_ui=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    [ "$(grep -c 'freyaGymPage(_controller, slotPage)' "$GYM")" = 1 ] || fail "U1 hook missing or doubled in $GYM"
    [ "$(grep -c 'freyaGymEndPage()' "$GYM")" = 1 ] || fail "U4 end page hook missing or doubled in $GYM"
    grep -q 'goTo(freyaGymEndPageIndex(gymState))' "$MENU" || fail "U4 the menu does not open the end page"
    ! grep -q 'goTo(gymState.totalPages - 1)' "$MENU" || fail "U4 the menu still jumps to upstream's summary"
    [ "$(grep -c 'freyaGymStartPage()' "$START")" = 1 ] || fail "U7 start page hook missing or doubled in $START"
    grep -q '_showOptions = widget.open' "$START" || fail "U7 the settings sheet would open folded"
    [ "$(grep -c 'lamaral:gym_ui:nav-' "$NAV")" = 4 ] || fail "U2 expected 4 named gym navigation buttons"
    grep -q 'lamaral:gym_ui:progress' "$NAV" || fail "U2 progress button missing"
    ;;
  off)
    ! grep -rq 'lamaral:gym_ui' lib/features || fail "gym_ui=off but upstream files carry gym_ui edits"
    ;;
  *) fail "features.conf has no gym_ui=on|off" ;;
esac
echo "gym_ui checks OK ($state)"
