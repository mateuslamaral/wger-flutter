#!/usr/bin/env bash
# Extra checks for the Freya gym UI (health runbooks/freya-direction-A-PLAN.md), run by `tool/lamaral/test.sh gym_ui`
# and `all`. Works on the patched (on) and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "gym_ui check FAILED: $*" >&2; exit 1; }
MENU=lib/features/routines/widgets/gym_mode/workout_menu.dart
GYM=lib/features/routines/widgets/gym_mode/gym_mode.dart
STATE=lib/features/routines/providers/gym_state_notifier.dart
START=lib/features/routines/widgets/gym_mode/start_page.dart
NAV=lib/features/routines/widgets/gym_mode/navigation.dart

DASH=lib/core/dashboard.dart
CAL=lib/core/widgets/dashboard/calendar.dart
BAR=lib/core/widgets/app_bar.dart
TABS=lib/core/home_tabs_screen.dart
ERRORS=lib/core/error_dialogs.dart

state=$(grep -E '^gym_ui=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    [ "$(grep -c 'freyaGymPage(_controller, slotPage)' "$GYM")" = 1 ] || fail "U1 hook missing or doubled in $GYM"
    [ "$(grep -c 'freyaGymEndPage()' "$GYM")" = 1 ] || fail "U4 end page hook missing or doubled in $GYM"
    [ "$(grep -c 'return FreyaWorkoutMenu(canEnd: showEndWorkoutButton)' "$MENU")" = 1 ] || fail "U4 the workout menu is not Freya's in $MENU"
    ! grep -q 'goTo(gymState.totalPages - 1)' "$MENU" || fail "U4 the menu still jumps to upstream's summary"
    [ "$(grep -c 'freyaGymStartPage()' "$START")" = 1 ] || fail "U7 start page hook missing or doubled in $START"
    grep -q '_showOptions = widget.open' "$START" || fail "U7 the settings sheet would open folded"
    [ "$(grep -c 'tooltip: .*lamaral:gym_ui:nav-' "$NAV")" = 4 ] || fail "U2 expected 4 named gym navigation buttons"
    grep -q 'lamaral:gym_ui:progress' "$NAV" || fail "U2 progress button missing"
    [ "$(grep -c 'freyaFirstGymPage(ref, widget._args, initialPage)' "$GYM")" = 1 ] || fail "U8 begin hook missing or doubled in $GYM"
    [ "$(grep -c 'freyaFollowPlan(ref);' "$GYM")" = 1 ] || fail "U10 plan hook missing or doubled in $GYM"
    [ "$(grep -c 'void freyaTakeTargets(Routine plan)' "$STATE")" = 1 ] || fail "U10 targets hook missing or doubled in $STATE"
    [ "$(grep -c 'freyaDashboard(visibleWidgets)' "$DASH")" = 1 ] || fail "U9 Dashboard hook missing or doubled in $DASH"
    [ "$(grep -c 'freyaCalendarShell(body)\|return FreyaCalendarCard(' "$CAL")" = 2 ] || fail "U9 calendar hooks missing or doubled in $CAL"
    [ "$(grep -c 'tooltip: .*lamaral:gym_ui' "$BAR")" = 2 ] || fail "U9 expected 2 named buttons in $BAR"
    grep -q 'freyaSyncName(context, status.label)' "$BAR" || fail "U9 the cloud button has no Freya name in $BAR"
    [ "$(grep -c 'freyaDashboardTitle\|alwaysShow' "$TABS")" = 2 ] || fail "U9 tab names missing in $TABS"
    [ "$(grep -c 'freyaToastContent(message, worked: false)' "$ERRORS")" = 2 ] || fail "the app's two failure toasts have no icon in $ERRORS"
    for hook in nutritional_plans:freyaPlansPage nutritional_plan:freyaPlanPage nutritional_diary:freyaDiaryPage \
      log_meals:freyaChooseMealPage log_meal:freyaLogMealPage; do
      screen=lib/features/nutrition/screens/${hook%%:*}_screen.dart
      [ "$(grep -c "final freya = ${hook##*:}(" "$screen")" = 1 ] || fail "U11 ${hook##*:} missing or doubled in $screen"
    done
    for hook in measurement_categories:freyaBodyPage weight:freyaWeightPage measurement_entries:freyaEntriesPage; do
      screen=lib/features/measurements/screens/${hook%%:*}_screen.dart
      [ "$(grep -c "final freya = ${hook##*:}(" "$screen")" = 1 ] || fail "U12 ${hook##*:} missing or doubled in $screen"
    done
    for hook in routines/screens/routine_list:freyaRoutinesPage routines/screens/routine:freyaRoutinePage \
      exercises/screens/exercise:freyaExercisePage; do
      screen=lib/features/${hook%%:*}_screen.dart
      [ "$(grep -c "final freya = ${hook##*:}(" "$screen")" = 1 ] || fail "U13 ${hook##*:} missing or doubled in $screen"
    done
    [ "$(grep -c 'freyaFormGaps(children)' lib/features/routines/widgets/forms/routine.dart)" = 2 ] || fail "U13 the routine form's gaps are missing"
    for hook in auth/screens/auth_screen:freyaLoginPage account/widgets/settings:freyaSettingsPage \
      gallery/screens/gallery_screen:freyaPhotosPage trophies/screens/trophy_screen:freyaTrophiesPage; do
      screen=lib/features/${hook%%:*}.dart
      [ "$(grep -c "final freya = ${hook##*:}(" "$screen")" = 1 ] || fail "U14 ${hook##*:} missing or doubled in $screen"
    done
    # A setting upstream adds must not go missing on Freya's page
    for tile in $(grep -oE '(Settings|HealthSync)[A-Za-z]+\(\)' lib/features/account/widgets/settings.dart | grep -v '^SettingsPage' | sort -u); do
      grep -qF "$tile" lib/lamaral/gym_ui/more/freya_settings_page.dart || fail "U14 upstream's setting $tile is not on Freya's settings page"
    done
    [ "$(grep -c 'freyaFormBody(args)' lib/core/form_screen.dart)" = 1 ] || fail "U14 the form page hook is missing"
    [ "$(grep -c 'FreyaChoiceTile(' lib/features/account/widgets/settings/language.dart lib/features/account/widgets/settings/theme.dart | grep -c ':1$')" = 2 ] || fail "U14 the two choices of the settings are not Freya's"
    ;;
  off)
    ! grep -rq 'lamaral:gym_ui' lib/features lib/core || fail "gym_ui=off but upstream files carry gym_ui edits"
    ;;
  *) fail "features.conf has no gym_ui=on|off" ;;
esac
echo "gym_ui checks OK ($state)"
