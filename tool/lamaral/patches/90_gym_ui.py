"""90_gym_ui: Freya direction A "neon runic" gym UI (health runbooks/freya-direction-A-PLAN.md), gym build 2026-12-29.

Applied only while gym_ui=on (G skips an off file; no self-guards here, convention 10). The Dart side lives in
lib/lamaral/gym_ui: the theme (FreyaAppShell wraps the app when the feature is on) and the log, rest and end pages. Here:
U1 one hook in upstream gym_mode.dart that asks freyaGymPage() first (null = upstream page), and U2 VoiceOver names
and a 44 pt hit area on upstream's gym navigation (accessibility audit A-006/A-007).
Post-asserts run in tool/lamaral/checks/gym_ui.sh on the written tree.
"""
from patchlib import insert_after, insert_before, replace

GYM = 'lib/features/routines/widgets/gym_mode/gym_mode.dart'
MENU = 'lib/features/routines/widgets/gym_mode/workout_menu.dart'
NAV = 'lib/features/routines/widgets/gym_mode/navigation.dart'

# U1 — Freya's log and rest pages replace upstream's; every other page type stays upstream's
# Right after l10n (sorted ahead of 80_watch's lamaral/watch import, which sits before the relative imports)
insert_after(GYM, "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:import\n",
             'lamaral:gym_ui:import')
insert_before(GYM, "        if (slotPage.type == SlotPageType.exerciseOverview) {\n",
              "        // lamaral:gym_ui:pages Freya log/rest pages (lib/lamaral/gym_ui)\n"
              "        final freyaPage = freyaGymPage(_controller, slotPage);\n"
              "        if (freyaPage != null) {\n"
              "          out.add(freyaPage);\n"
              "          continue;\n"
              "        }\n\n",
              'lamaral:gym_ui:pages')

# U4 — the end of the workout is one page: Freya's end page is the last page, upstream's session form and summary are
# not built, and the menu's "end workout" opens it. Upstream's menu jumps to the summary, and the gym state clears the
# workout on the way there: nothing would be left to save.
insert_before(GYM, "    // End\n    out.add(SessionPage(_controller));\n",
              "    // lamaral:gym_ui:end one end page (lib/lamaral/gym_ui/freya_end_page.dart)\n"
              "    final freyaEnd = freyaGymEndPage();\n"
              "    if (freyaEnd != null) {\n"
              "      out.add(freyaEnd);\n"
              "      return out;\n"
              "    }\n\n",
              'lamaral:gym_ui:end')
insert_after(MENU, "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:menu-import\n",
             'lamaral:gym_ui:menu-import')
replace(MENU,
        "              // The summary is the last page\n"
        "              ref.read(gymStateProvider.notifier).goTo(gymState.totalPages - 1);\n",
        "              // lamaral:gym_ui:menu-end — the end page, with the workout still there to save\n"
        "              ref.read(gymStateProvider.notifier).goTo(freyaGymEndPageIndex(gymState));\n",
        'lamaral:gym_ui:menu-end')

# U2 — names for the icon buttons, and the progress bar as a named button with a 44 pt hit area
for anchor, label, mk in (
    ("          icon: const Icon(Icons.close),\n", 'Fechar', 'close'),
    ("          icon: const Icon(Icons.menu),\n", 'Menu do treino', 'menu'),
    ("            icon: const Icon(Icons.chevron_left),\n", 'Anterior', 'prev'),
    ("            icon: const Icon(Icons.chevron_right),\n", 'Próximo', 'next'),
):
    indent = anchor[:len(anchor) - len(anchor.lstrip())]
    insert_before(NAV, anchor, f"{indent}tooltip: '{label}', // lamaral:gym_ui:nav-{mk}\n", f'lamaral:gym_ui:nav-{mk}')

replace(NAV,
        "          child: GestureDetector(\n"
        "            onTap: () => showDialog(\n"
        "              context: context,\n"
        "              builder: (ctx) => const WorkoutMenuDialog(initialIndex: 1),\n"
        "            ),\n"
        "            child: Padding(\n"
        "              padding: const EdgeInsets.symmetric(vertical: 15),\n"
        "              child: LinearProgressIndicator(\n"
        "                minHeight: 3,\n"
        "                value: gymState.ratioCompleted,\n"
        "              ),\n"
        "            ),\n"
        "          ),\n",
        "          // lamaral:gym_ui:progress — a named button with a 44 pt hit area (audit A-006/A-007).\n"
        "          child: Semantics(\n"
        "            button: true,\n"
        "            label: 'Progresso do treino. Abrir a lista de exercícios',\n"
        "            value: '${(gymState.ratioCompleted * 100).round()} %',\n"
        "            excludeSemantics: true,\n"
        "            child: GestureDetector(\n"
        "              behavior: HitTestBehavior.opaque,\n"
        "              onTap: () => showDialog(\n"
        "                context: context,\n"
        "                builder: (ctx) => const WorkoutMenuDialog(initialIndex: 1),\n"
        "              ),\n"
        "              child: Padding(\n"
        "                padding: const EdgeInsets.symmetric(vertical: 20.5),\n"
        "                child: LinearProgressIndicator(\n"
        "                  minHeight: 3,\n"
        "                  value: gymState.ratioCompleted,\n"
        "                ),\n"
        "              ),\n"
        "            ),\n"
        "          ),\n",
        'lamaral:gym_ui:progress')

# U3 — the exercise overview page (the first page of each exercise in gym mode) at 2x/3x text: the category and
# equipment chips wrap instead of overflowing, and the muscle legend's label may shrink (test/lamaral/gym_ui).
CHIPS = 'lib/features/exercises/widgets/detail/category_equipment_row.dart'
MUSCLES = 'lib/features/exercises/widgets/exercises.dart'
replace(CHIPS,
        "    return Row(\n      children: [\n        Padding(\n",
        "    // lamaral:gym_ui:chips-wrap — wraps at large text sizes\n"
        "    return Wrap(\n      runSpacing: 4,\n      children: [\n        Padding(\n",
        'lamaral:gym_ui:chips-wrap')
replace(MUSCLES,
        "        const SizedBox(width: 2),\n"
        "        Text(\n"
        "          main\n"
        "              ? AppLocalizations.of(context).muscles\n"
        "              : AppLocalizations.of(context).musclesSecondary,\n"
        "          style: const TextStyle(fontWeight: FontWeight.bold),\n"
        "        ),\n",
        "        const SizedBox(width: 2),\n"
        "        // lamaral:gym_ui:muscle-label — may shrink at large text sizes\n"
        "        Flexible(\n"
        "          child: Text(\n"
        "            main\n"
        "                ? AppLocalizations.of(context).muscles\n"
        "                : AppLocalizations.of(context).musclesSecondary,\n"
        "            style: const TextStyle(fontWeight: FontWeight.bold),\n"
        "          ),\n"
        "        ),\n",
        'lamaral:gym_ui:muscle-label')

# U5 — the end page's two upstream cards: the muscle names may wrap at 2x/3x text (they overflowed by up to 281 pt),
# the percentages stay inside their slices, and the best set keeps its decimals ("82,5", not "83").
LEGEND = 'lib/features/routines/widgets/logs/muscle_groups.dart'
SETS = 'lib/features/routines/widgets/logs/exercises_expansion_card.dart'
replace(LEGEND,
        "                    Text(muscle.name),\n",
        "                    Flexible(child: Text(muscle.name)), // lamaral:gym_ui:legend-wrap\n",
        'lamaral:gym_ui:legend-wrap')
replace(LEGEND,
        "              child: PieChart(\n",
        "              // lamaral:gym_ui:pie-labels — the slices don't grow with the text\n"
        "              child: MediaQuery.withClampedTextScaling(\n"
        "                maxScaleFactor: 1.2,\n"
        "                child: PieChart(\n",
        'lamaral:gym_ui:pie-labels')
replace(LEGEND,
        "                  centerSpaceRadius: 40,\n"
        "                ),\n",
        "                  centerSpaceRadius: 40,\n"
        "                )), // lamaral:gym_ui:pie-labels-end\n",
        'lamaral:gym_ui:pie-labels-end')
insert_after(SETS, "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:sets-import\n",
             'lamaral:gym_ui:sets-import')
replace(SETS,
        "    final topSetWeight = topSet?.weight?.toStringAsFixed(0) ?? 'N/A';\n",
        "    // lamaral:gym_ui:best-set\n"
        "    final topSetWeight = topSet?.weight == null ? '–' : freyaNum(context, topSet!.weight!);\n",
        'lamaral:gym_ui:best-set')

# U6 — the time and date fields' clear button gets a VoiceOver name (the end page's end time uses it).
insert_after('lib/core/widgets/datetime_input.dart', "            ? IconButton(\n",
             "                tooltip: MaterialLocalizations.of(context).clearButtonTooltip, // lamaral:gym_ui:clear-name\n",
             'lamaral:gym_ui:clear-name', count=2)

# U7 — the page before the workout: Freya's start page inside upstream's StartPage (so every way there stays), and
# upstream's settings can be shown already open, for Freya's settings sheet.
START = 'lib/features/routines/widgets/gym_mode/start_page.dart'
insert_after(START, "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:start-import\n"
             "import 'package:wger/lamaral/gym_ui/freya_start_page.dart';\n",
             'lamaral:gym_ui:start-import')
replace(START,
        "  const GymModeOptions({super.key, this.maxHeight = double.infinity});\n",
        "  // lamaral:gym_ui:options-open — shown open, without the row that folds them\n"
        "  final bool open;\n\n"
        "  const GymModeOptions({super.key, this.maxHeight = double.infinity, this.open = false});\n",
        'lamaral:gym_ui:options-open')
replace(START, "  bool _showOptions = false;\n",
        "  late bool _showOptions = widget.open; // lamaral:gym_ui:options-init\n",
        'lamaral:gym_ui:options-init')
insert_before(START, "          ListTile(\n            key: const ValueKey('gym-mode-options-tile'),\n",
              "          if (!widget.open) // lamaral:gym_ui:options-tile\n",
              'lamaral:gym_ui:options-tile')
replace(START, "                  constraints: const BoxConstraints(maxHeight: 400),\n",
        "                  // lamaral:gym_ui:options-height — the sheet scrolls as a whole\n"
        "                  constraints: BoxConstraints(maxHeight: widget.open ? double.infinity : 400),\n",
        'lamaral:gym_ui:options-height')
insert_before(START, "    final dayDataDisplay = ref.watch(gymStateProvider).dayDataDisplay;\n",
              "    // lamaral:gym_ui:start Freya's page (lib/lamaral/gym_ui/freya_start_page.dart)\n"
              "    final freyaStart = freyaGymStartPage();\n"
              "    if (freyaStart != null) {\n"
              "      return freyaStart;\n"
              "    }\n\n",
              'lamaral:gym_ui:start')

# The two dropdowns go below their label in the sheet: beside it they took the whole row at 2x/3x text (a layout error).
replace(START,
        "                          ListTile(\n"
        "                            key: const ValueKey('gym-mode-timer-type'),\n",
        "                          // lamaral:gym_ui:timer-type\n"
        "                          FreyaOptionTile(\n"
        "                            below: widget.open,\n"
        "                            key: const ValueKey('gym-mode-timer-type'),\n",
        'lamaral:gym_ui:timer-type')
replace(START,
        "                          ListTile(\n"
        "                            key: const ValueKey('gym-mode-log-scope'),\n",
        "                          // lamaral:gym_ui:log-scope\n"
        "                          FreyaOptionTile(\n"
        "                            below: widget.open,\n"
        "                            key: const ValueKey('gym-mode-log-scope'),\n",
        'lamaral:gym_ui:log-scope')

# U8 — "Começar treino" on the Dashboard goes to the first set, not to the start page with the same button again.
insert_before(GYM, "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:import\n",
             "import 'package:wger/lamaral/gym_ui/freya_begin.dart'; // lamaral:gym_ui:begin-import\n",
             'lamaral:gym_ui:begin-import')
replace(GYM,
        "    return initialPage;\n  }\n\n  /// Asked here rather than at app start",
        "    // lamaral:gym_ui:begin the first set when begun on the Dashboard (lib/lamaral/gym_ui/freya_begin.dart)\n"
        "    return freyaFirstGymPage(ref, widget._args, initialPage);\n  }\n\n  /// Asked here rather than at app start",
        'lamaral:gym_ui:begin')

# The five hours a workout stays open count from its start, not from when its page was first looked at.
replace('lib/features/routines/providers/gym_state_notifier.dart',
        "    state = state.copyWith(workoutStart: clock.now());\n    _saveProgress();\n",
        "    // lamaral:gym_ui:begin-valid\n"
        "    state = state.copyWith(\n"
        "      workoutStart: clock.now(),\n"
        "      validUntil: clock.now().add(DEFAULT_DURATION),\n"
        "    );\n    _saveProgress();\n",
        'lamaral:gym_ui:begin-valid')

# U9 — the Dashboard: Freya's page in place of upstream's grid. The cards' order and visibility stay upstream's settings;
# the calendar keeps upstream's state and entries and is only drawn by Freya.
DASH = 'lib/core/dashboard.dart'
CAL = 'lib/core/widgets/dashboard/calendar.dart'
BAR = 'lib/core/widgets/app_bar.dart'
TABS = 'lib/core/home_tabs_screen.dart'
L10N = "import 'package:wger/l10n/generated/app_localizations.dart';\n"
insert_after(DASH, L10N,
             "import 'package:wger/lamaral/gym_ui/dashboard/freya_dashboard.dart'; // lamaral:gym_ui:dash-import\n",
             'lamaral:gym_ui:dash-import')
insert_before(DASH, "    late final int crossAxisCount;\n",
              "    // lamaral:gym_ui:dash Freya's Dashboard (lib/lamaral/gym_ui/dashboard)\n"
              "    final freya = freyaDashboard(visibleWidgets);\n"
              "    if (freya != null) {\n"
              "      return freya;\n"
              "    }\n\n",
              'lamaral:gym_ui:dash')
insert_after(CAL, L10N,
             "import 'package:wger/lamaral/gym_ui/dashboard/freya_calendar_card.dart'; // lamaral:gym_ui:cal-import\n",
             'lamaral:gym_ui:cal-import')
insert_after(CAL, "  Widget _shell(BuildContext context, Widget body) {\n",
             "    // lamaral:gym_ui:cal-shell\n"
             "    final freya = freyaCalendarShell(body);\n"
             "    if (freya != null) {\n"
             "      return freya;\n"
             "    }\n",
             'lamaral:gym_ui:cal-shell')
insert_before(CAL, "    return _shell(\n      context,\n      Column(\n",
              "    // lamaral:gym_ui:cal-card the same state and entries, drawn by Freya\n"
              "    if (freyaDrawsCalendar) {\n"
              "      return FreyaCalendarCard(\n"
              "        eventsOf: (day) => _getEventsForDay(events, day),\n"
              "        selectedEvents: selectedEvents,\n"
              "        sessions: sessions,\n"
              "        zone: profile.timeZone,\n"
              "        focusedDay: _focusedDay,\n"
              "        selectedDay: _selectedDay,\n"
              "        rangeStart: _rangeStart,\n"
              "        rangeEnd: _rangeEnd,\n"
              "        rangeMode: _rangeSelectionMode,\n"
              "        onDaySelected: _onDaySelected,\n"
              "        onRangeSelected: _onRangeSelected,\n"
              "        onMonth: (day) => setState(() => _focusedDay = day),\n"
              "      );\n"
              "    }\n\n",
              'lamaral:gym_ui:cal-card')
insert_after(BAR, L10N,
             "import 'package:wger/lamaral/gym_ui/dashboard/freya_dashboard.dart'; // lamaral:gym_ui:bar-import\n",
             'lamaral:gym_ui:bar-import')
insert_before(BAR, "          icon: Icon(status.icon),\n",
              "          tooltip: freyaSyncName(context, status.label), // lamaral:gym_ui:sync-name\n", 'lamaral:gym_ui:sync-name')
insert_before(BAR, "          icon: const Icon(Icons.settings),\n",
              "          tooltip: AppLocalizations.of(context).settingsTitle, // lamaral:gym_ui:settings-name\n",
              'lamaral:gym_ui:settings-name')
# The first tab is named like its page, and every tab shows its name.
insert_after(TABS, L10N,
             "import 'package:wger/lamaral/gym_ui/dashboard/freya_dashboard.dart'; // lamaral:gym_ui:tabs-import\n",
             'lamaral:gym_ui:tabs-import')
replace(TABS,
        "      NavigationDestination(\n"
        "        icon: const Icon(Icons.home),\n"
        "        label: AppLocalizations.of(context).labelDashboard,\n"
        "      ),\n",
        "      // lamaral:gym_ui:tab-today\n"
        "      const NavigationDestination(icon: Icon(Icons.home), label: freyaDashboardTitle),\n",
        'lamaral:gym_ui:tab-today')
replace(TABS, "        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,\n",
        "        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow, // lamaral:gym_ui:tab-names\n",
        'lamaral:gym_ui:tab-names')

# U10 — a running workout follows the plan's targets ("daqui pra frente", a change made elsewhere, a fresh load), keeping
# what was already typed (lib/lamaral/gym_ui/progression/gym_targets.dart).
STATE = 'lib/features/routines/providers/gym_state_notifier.dart'
insert_after(GYM, "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:import\n",
             "import 'package:wger/lamaral/gym_ui/progression/gym_targets.dart'; // lamaral:gym_ui:targets-import\n",
             'lamaral:gym_ui:targets-import')
insert_before(GYM, "    ref.listen(gymStateProvider.select((s) => s.currentPage), (_, page) {\n",
              "    freyaFollowPlan(ref); // lamaral:gym_ui:targets\n",
              'lamaral:gym_ui:targets')
insert_after(STATE, "import 'package:wger/features/routines/validators.dart';\n",
             "import 'package:wger/lamaral/gym_ui/progression/gym_targets.dart'; // lamaral:gym_ui:targets-state-import\n",
             'lamaral:gym_ui:targets-state-import')
insert_before(STATE, "  void clear() {\n    _logger.fine('Clearing state');\n",
              "  // lamaral:gym_ui:targets-state the targets of [plan], also in the open form\n"
              "  void freyaTakeTargets(Routine plan) {\n"
              "    if (!state.isInitialized || state.routine.id != plan.id) {\n"
              "      return;\n"
              "    }\n"
              "    final open = state.getSlotEntryPageByIndex()?.setConfigData;\n"
              "    final oldUnitId = open?.weightUnitId ?? open?.weightUnit?.id;\n"
              "    freyaCopyTargets(plan, state);\n"
              "    state = state.copyWith(pages: [...state.pages]);\n"
              "    final draft = freyaDraftWithTarget(\n"
              "      state.getSlotEntryPageByIndex(),\n"
              "      ref.read(gymLogProvider),\n"
              "      oldUnitId: oldUnitId,\n"
              "    );\n"
              "    if (draft != null) {\n"
              "      ref.read(gymLogProvider.notifier).editLog(draft);\n"
              "    }\n"
              "  }\n\n",
              'lamaral:gym_ui:targets-state')
