"""80_watch: the Apple Watch link on the phone (health runbooks/freya-watch-complications-PLAN.md v5, §3.3, §5).

Applied only while watch=on (G skips an off file; no self-guards here, convention 10). The watch app itself is a
separate xcodegen project (tool/lamaral/watch/) archived by release.sh and injected into Runner.app/Watch/ (S1 path
(a)), so no pbxproj edit is needed here. This file appends the inbox writer and the WCSession bridge + channel
`org.lamaral.freya/watch` to Runner; hook H8 (20_hooks) activates the bridge in didFinishLaunching.
Runner already has the HealthKit entitlement (Apple Health sync), which HKHealthStore.startWatchApp needs.
Post-asserts run in tool/lamaral/checks/watch.sh on the written tree.
"""
from patchlib import append_file, insert_after, insert_before, replace

PLUGIN = 'ios/RestActivity/RestActivityPlugin.swift'

# WA1 — inbox writer (Foundation only; host-tested)
append_file(PLUGIN, 'swift/watch/freya_watch_inbox.swift', 'lamaral:watch:inbox', require_imports={'UIKit'})
# WA2 — WCSession bridge + Flutter channel
append_file(PLUGIN, 'swift/watch/freya_watch_plugin.swift', 'lamaral:watch:plugin', require_imports={'Flutter'})
# WA3 — the Shortcuts action for the arrival automation (stage 2, §4; W-F7: no parameters, fixed results)
append_file(PLUGIN, 'swift/watch/freya_watch_intent.swift', 'lamaral:watch:intent', require_imports={'Flutter'})

# WS — gym mode's stored rest (health review §4.2, rank 9; lib/lamaral/watch/stored_rest.dart). One rest apart from the
# page on screen: set when a set is logged (shared rest rule) or a countdown page is reached with no rest running,
# moved by +30 s, cleared by Pular, saved with the workout. The rest getters read it first (the notification and the
# Live Activity move to it in step 3b); one rest-end vibration for the whole of gym mode replaces the two page-level
# ones; no timer page inside a superset round.
GS = 'lib/features/routines/providers/gym_state.dart'
GN = 'lib/features/routines/providers/gym_state_notifier.dart'
TIMER = 'lib/features/routines/widgets/gym_mode/timer.dart'
GYMW = 'lib/features/routines/widgets/gym_mode/gym_mode.dart'
REST_IMPORT = "import 'package:wger/lamaral/watch/stored_rest.dart'; // lamaral:watch:rest-import-{}\n"

insert_after(GS, "import 'package:wger/features/routines/models/set_config_data.dart';\n",
             REST_IMPORT.format('state'), 'lamaral:watch:rest-import-state')
insert_after(GS, "  final List<AddedExercise> addedExercises;\n",
             "\n  // lamaral:watch:rest-field the stored rest, apart from the page on screen (null: none)\n"
             "  final FreyaStoredRest? freyaRest;\n",
             'lamaral:watch:rest-field')
insert_after(GS, "    this.addedExercises = const [],\n",
             "    this.freyaRest, // lamaral:watch:rest-ctor\n",
             'lamaral:watch:rest-ctor')
replace(GS,
        "    List<AddedExercise>? addedExercises,\n  }) {\n",
        "    List<AddedExercise>? addedExercises,\n"
        "    FreyaStoredRest? freyaRest, // lamaral:watch:rest-copy-param\n"
        "    bool clearFreyaRest = false,\n"
        "  }) {\n",
        'lamaral:watch:rest-copy-param')
insert_after(GS, "      addedExercises: addedExercises ?? this.addedExercises,\n",
             "      freyaRest: clearFreyaRest ? null : (freyaRest ?? this.freyaRest), // lamaral:watch:rest-copy\n",
             'lamaral:watch:rest-copy')
replace(GS,
        "  DateTime? get restStartedAt {\n",
        "  DateTime? get restStartedAt {\n"
        "    // lamaral:watch:rest-start the stored rest first, on any page\n"
        "    if (freyaRest case final r?) {\n"
        "      return r.startedAt;\n"
        "    }\n",
        'lamaral:watch:rest-start')
replace(GS,
        "  DateTime? get restEndsAt {\n",
        "  DateTime? get restEndsAt {\n"
        "    // lamaral:watch:rest-end the stored rest first, on any page\n"
        "    if (freyaRest case final r?) {\n"
        "      return r.endsAt;\n"
        "    }\n",
        'lamaral:watch:rest-end')

insert_after(GN, "import 'package:wger/features/routines/validators.dart';\n",
             REST_IMPORT.format('notifier'), 'lamaral:watch:rest-import-notifier')
replace(GN,
        "        if (state.showTimerPages) {\n",
        "        // lamaral:watch:rest-round no timer page between members of one superset round\n"
        "        if (state.showTimerPages && !freyaRoundContinues(slotData, config)) {\n",
        'lamaral:watch:rest-round')
insert_after(GN,
             "    if (isNewEntry && timerPage?.type == SlotPageType.timer) {\n"
             "      _updateProgress(timerPage!.key, (p) => p.copyWith(timerStartedAt: clock.now()));\n"
             "    }\n",
             "\n    // lamaral:watch:rest-on-log a new set (re)starts the stored rest under the shared rule; a correction keeps it\n"
             "    if (isNewEntry && isDone) {\n"
             "      state = freyaWithRest(state, freyaRestAfter(state, slotPage, clock.now()));\n"
             "      _saveProgress();\n"
             "    }\n",
             'lamaral:watch:rest-on-log')
replace(GN,
        "  void extendRest(Duration extra) {\n",
        "  void extendRest(Duration extra) {\n"
        "    // lamaral:watch:rest-extend +30 s moves the stored rest on any page (its own timer page shows the new end)\n"
        "    if (state.freyaRest case final r?) {\n"
        "      final next = r.extendedBy(extra, clock.now());\n"
        "      state = state.copyWith(freyaRest: next);\n"
        "      final page = state.getSlotPageByKey('timer:${r.setKey}');\n"
        "      final duration = page == null ? null : state.restDurationFor(page);\n"
        "      if (page != null && duration != null) {\n"
        "        _updateProgress(page.key, (p) => p.copyWith(timerStartedAt: next.endsAt.subtract(duration)));\n"
        "      }\n"
        "      _saveProgress();\n"
        "      return;\n"
        "    }\n",
        'lamaral:watch:rest-extend')
replace(GN,
        "  void skipRest() {\n",
        "  void skipRest() {\n"
        "    // lamaral:watch:rest-skip Pular ends the stored rest, on any page, and its page's countdown (swiping back\n"
        "    // shows it over, and nothing brings the rest back)\n"
        "    final freyaEnded = freyaSkippedTimers(state, clock.now());\n"
        "    for (final MapEntry(:key, :value) in freyaEnded.entries) {\n"
        "      _updateProgress(key, (p) => p.copyWith(timerStartedAt: value));\n"
        "    }\n"
        "    if (state.freyaRest != null) {\n"
        "      state = state.copyWith(clearFreyaRest: true);\n"
        "      _saveProgress();\n"
        "    }\n",
        'lamaral:watch:rest-skip')
replace(GN,
        "    if (state.progressOf(key).timerStartedAt != null) {\n      return;\n    }\n",
        "    // lamaral:watch:rest-page a countdown reached with no rest running becomes the stored rest (alarm, +30 s)\n"
        "    final freyaNow = clock.now();\n"
        "    final freyaStart = state.progressOf(key).timerStartedAt ?? freyaNow;\n"
        "    if (freyaRestOfPage(state, slotPage, freyaStart, freyaNow) case final rest?) {\n"
        "      state = state.copyWith(freyaRest: rest);\n"
        "      _saveProgress();\n"
        "    }\n"
        "    if (state.progressOf(key).timerStartedAt != null) {\n      return;\n    }\n",
        'lamaral:watch:rest-page')
# Both writes are issued before the first await, as upstream's single write was: a clear() right after (finishing
# the workout) then removes them, instead of a late save writing the old progress back.
replace(GN,
        "    final progress = WorkoutProgress(\n      dayId: state.dayId,\n",
        "    final freyaRestSaved = freyaSaveRest(state); // lamaral:watch:rest-save\n\n"
        "    final progress = WorkoutProgress(\n      dayId: state.dayId,\n",
        'lamaral:watch:rest-save')
insert_after(GN, "    _logger.finer('Saved $progress');\n",
             "    await freyaRestSaved; // lamaral:watch:rest-save-wait\n",
             'lamaral:watch:rest-save-wait')
insert_after(GN, "    await PreferenceHelper.asyncPref.remove(PREFS_WORKOUT_PROGRESS);\n",
             "    await PreferenceHelper.asyncPref.remove(freyaStoredRestKey); // lamaral:watch:rest-clear-saved\n",
             'lamaral:watch:rest-clear-saved')
# A finished (clear) or fresh (initData reset) workout has no rest: nothing buzzes after it.
replace(GN,
        "      progress: const {},\n      addedExercises: const [],\n",
        "      progress: const {},\n      addedExercises: const [],\n"
        "      clearFreyaRest: true, // lamaral:watch:rest-clear\n",
        'lamaral:watch:rest-clear')
replace(GN,
        "      addedExercises: shouldReset ? const [] : null,\n",
        "      addedExercises: shouldReset ? const [] : null,\n"
        "      clearFreyaRest: shouldReset, // lamaral:watch:rest-reset\n",
        'lamaral:watch:rest-reset')
replace(GN,
        "      progress: progress,\n    );\n\n    _logger.fine('Restored workout progress",
        "      progress: progress,\n    );\n"
        "    // lamaral:watch:rest-restore the stored rest of this workout, if it was saved\n"
        "    final freyaRest = await freyaLoadRest(saved.workoutStart);\n"
        "    state = freyaWithRest(state, freyaRest);\n\n"
        "    _logger.fine('Restored workout progress",
        'lamaral:watch:rest-restore')

insert_after(TIMER, "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             REST_IMPORT.format('timer'), 'lamaral:watch:rest-import-timer')
replace(TIMER,
        "      if (gymState.alertOnCountdownEnd) {\n        // Strongest built-in haptic",
        "      // lamaral:watch:rest-alert gym mode's one alarm (FreyaRestAlarm) vibrates instead: the stored rest on any\n"
        "      // page, else this countdown (also when reached by swiping, without a logged set)\n"
        "      if (gymState.alertOnCountdownEnd && !freyaRestAlertsElsewhere) {\n"
        "        // Strongest built-in haptic",
        'lamaral:watch:rest-alert')

# Before the relative imports: 90_gym_ui puts its own lamaral import right after l10n, so both stay sorted.
insert_before(GYMW, "import 'exercise_overview.dart';\n",
              REST_IMPORT.format('gym') + "\n", 'lamaral:watch:rest-import-gym')
replace(GYMW,
        "            child: PageView(\n"
        "              controller: _controller,\n"
        "              children: children,\n"
        "            ),\n",
        "            // lamaral:watch:rest-alarm one rest-end vibration for gym mode, on any page\n"
        "            child: freyaRestAlarm(\n"
        "              PageView(\n"
        "                controller: _controller,\n"
        "                children: children,\n"
        "              ),\n"
        "            ),\n",
        'lamaral:watch:rest-alarm')
