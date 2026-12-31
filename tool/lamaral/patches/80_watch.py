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
# Step 5: the follower (gym mode while the phone follows the watch's own workout).
FOLLOW_IMPORT = "import 'package:wger/lamaral/watch/watch_follow_screen.dart';\n"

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
             "\n    // lamaral:watch:rest-on-log a new set (re)starts the stored rest under the shared rule; a correction keeps it,\n"
             "    // and so does a newer rest (a late watch log)\n"
             "    if (isNewEntry && isDone) {\n"
             "      state = freyaRestOnLog(state, slotPage, clock.now());\n"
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
LINK_IMPORT = "import 'package:wger/lamaral/watch/gym_link.dart'; // lamaral:watch:link-import-{}\n"
insert_before(GYMW, "import 'exercise_overview.dart';\n",
              REST_IMPORT.format('gym') + FOLLOW_IMPORT + "\n", 'lamaral:watch:rest-import-gym')
# (No link import in gym_mode.dart since the switch PR: the watch's status shows in the Freya top bar, not over it.)
replace(GYMW,
        "            child: PageView(\n"
        "              controller: _controller,\n"
        "              children: children,\n"
        "            ),\n",
        "            // lamaral:watch:rest-alarm one rest-end vibration for gym mode, on any page; while the phone\n"
        "            // follows a workout started on the watch (step 5), the follower in place of the pages\n"
        "            child: freyaWatchFollowOr(\n"
        "              freyaRestAlarm(\n"
        "                PageView(\n"
        "                  controller: _controller,\n"
        "                  children: children,\n"
        "                ),\n"
        "              ),\n"
        "            ),\n",
        'lamaral:watch:rest-alarm')

# WN — the notification follows the stored rest (health review §4.2, rank 9; step 3b). Off its countdown page (timer
# pages off, swiped away) a running stored rest gets the rest alarm and controls as on that page, with the set on
# screen next when it is still to do. The payload names the rest by its end (`restEndsAt`, whole ms, the link's name
# for it): +30 s and Pular act only on that rest, as on the watch, and the watch can tell the phone's copy of a rest it
# knows (§4.2 "Who signals").
NOTIF = 'lib/features/routines/notifications/workout_notification_content.dart'
NOTIF_CTRL = 'lib/features/routines/notifications/workout_notification_controller.dart'
insert_after(NOTIF, "  /// The timer page the \"skip rest\" action leaves\n  final String? restSlotKey;\n",
             "\n  // lamaral:watch:notif-field the rest's end in whole ms (PROTOCOL §8): +30 s and Pular act only on it\n"
             "  final int? restEndsAt;\n",
             'lamaral:watch:notif-field')
replace(NOTIF,
        "    this.restSlotKey,\n  });\n\n  /// Whether this belongs",
        "    this.restSlotKey,\n    this.restEndsAt, // lamaral:watch:notif-ctor\n  });\n\n  /// Whether this belongs",
        'lamaral:watch:notif-ctor')
replace(NOTIF,
        "    'restSlotKey': restSlotKey,\n  });\n",
        "    'restSlotKey': restSlotKey,\n    'restEndsAt': restEndsAt, // lamaral:watch:notif-encode\n  });\n",
        'lamaral:watch:notif-encode')
replace(NOTIF,
        "        restSlotKey: json['restSlotKey'] as String?,\n      );\n",
        "        restSlotKey: json['restSlotKey'] as String?,\n"
        "        restEndsAt: json['restEndsAt'] as int?, // lamaral:watch:notif-decode\n      );\n",
        'lamaral:watch:notif-decode')
replace(NOTIF,
        "  List<Object?> get props => [routineId, dayId, iteration, workoutStart, logSlotKey, restSlotKey];\n",
        "  List<Object?> get props => [\n    routineId,\n    dayId,\n    iteration,\n    workoutStart,\n    logSlotKey,\n"
        "    restSlotKey,\n    restEndsAt, // lamaral:watch:notif-props\n  ];\n",
        'lamaral:watch:notif-props')
replace(NOTIF,
        "  WorkoutNotificationPayload payload({String? logSlotKey, String? restSlotKey}) =>\n"
        "      WorkoutNotificationPayload(\n",
        "  WorkoutNotificationPayload payload({\n    String? logSlotKey,\n    String? restSlotKey,\n"
        "    int? restEndsAt, // lamaral:watch:notif-param\n  }) => WorkoutNotificationPayload(\n",
        'lamaral:watch:notif-param')
replace(NOTIF,
        "        restSlotKey: restSlotKey,\n      );\n\n  if (current?.type == SlotPageType.timer) {\n",
        "        restSlotKey: restSlotKey,\n        restEndsAt: restEndsAt,\n      );\n\n"
        "  // lamaral:watch:notif-stored the stored rest off its countdown page, while it runs: alarm and controls as there\n"
        "  final freyaEnd = state.restEndsAt;\n"
        "  if (current != null &&\n"
        "      current.type != SlotPageType.timer &&\n"
        "      state.restStartedAt != null &&\n"
        "      freyaEnd != null &&\n"
        "      freyaEnd.isAfter(now)) {\n"
        "    final next = current.type == SlotPageType.log && !state.progressOf(current.key).done ? current : null;\n"
        "    final following = next ?? state.getNextLogPage(current.pageIndex);\n"
        "    final actionPayload = payload(logSlotKey: next?.key, restEndsAt: freyaEnd.millisecondsSinceEpoch);\n"
        "    final nextText = following == null ? '' : i18n.workoutNotificationNext(setText(following));\n"
        "    return WorkoutNotificationTarget(\n"
        "      alarm: state.alertOnCountdownEnd || withControls\n"
        "          ? RestAlarm(\n"
        "              at: freyaEnd,\n"
        "              title: next == null ? i18n.workoutNotificationRestOver : exerciseName(next),\n"
        "              body: next == null ? nextText : setOf(next),\n"
        "              subtitle: next == null ? null : i18n.workoutNotificationRestOver,\n"
        "              canLogSet: next != null && canLog(next),\n"
        "              canExtendRest: true,\n"
        "              payload: actionPayload,\n"
        "              quickLogs: next == null ? const [] : quickLogs(next),\n"
        "              image: image(following),\n"
        "              silent: !state.alertOnCountdownEnd,\n"
        "            )\n"
        "          : null,\n"
        "      controls: withControls\n"
        "          ? WorkoutControls(\n"
        "              title: i18n.pause,\n"
        "              body: nextText,\n"
        "              chronometerAt: freyaEnd,\n"
        "              chronometerCountsDown: true,\n"
        "              canSkipRest: true,\n"
        "              canExtendRest: true,\n"
        "              payload: actionPayload,\n"
        "              image: image(following),\n"
        "            )\n"
        "          : null,\n"
        "    );\n"
        "  }\n\n"
        "  if (current?.type == SlotPageType.timer) {\n",
        'lamaral:watch:notif-stored')
replace(NOTIF,
        "    final actionPayload = payload(logSlotKey: next?.key, restSlotKey: current.key);\n",
        "    final actionPayload = payload(\n      logSlotKey: next?.key,\n      restSlotKey: current.key,\n"
        "      restEndsAt: state.restEndsAt?.millisecondsSinceEpoch, // lamaral:watch:notif-timer\n    );\n",
        'lamaral:watch:notif-timer')
insert_after(NOTIF_CTRL, "import 'package:wger/lamaral/surfaces.dart'; // lamaral:hooks:h2-import\n",
             REST_IMPORT.format('ctrl'), 'lamaral:watch:rest-import-ctrl')
# Step 5: while the phone follows a workout started on the watch, no workout notification of the phone's own gym
# state (it isn't the workout; its log action would write a phone set). The H2 fan-out quiets the other surfaces.
replace(NOTIF_CTRL,
        "    final target = inForeground || !_ref.read(gymModeVisibleProvider)\n",
        "    // lamaral:watch:follow-quiet none while gym mode shows the watch's own workout (step 5)\n"
        "    final target = inForeground || !_ref.read(gymModeVisibleProvider) || _freya.quiet\n",
        'lamaral:watch:follow-quiet')
insert_after(NOTIF_CTRL, "  ref.listen(gymModeVisibleProvider, (_, _) => controller.update());\n",
             "  ref.listen(freyaGymQuietProvider, (_, _) => controller.update()); // lamaral:watch:follow-quiet-listen\n",
             'lamaral:watch:follow-quiet-listen')
replace(NOTIF_CTRL,
        "          case WORKOUT_NOTIFICATION_ACTION_SKIP_REST:\n"
        "            if (state.getSlotEntryPageByIndex()?.key == payload.restSlotKey) {\n",
        "          case WORKOUT_NOTIFICATION_ACTION_SKIP_REST:\n"
        "            if (freyaActsOnRest(state, payload)) { // lamaral:watch:notif-skip the rest it names, on any page\n",
        'lamaral:watch:notif-skip')
replace(NOTIF_CTRL,
        "          case WORKOUT_NOTIFICATION_ACTION_EXTEND_REST:\n"
        "            if (state.getSlotEntryPageByIndex()?.key == payload.restSlotKey) {\n",
        "          case WORKOUT_NOTIFICATION_ACTION_EXTEND_REST:\n"
        "            if (freyaActsOnRest(state, payload)) { // lamaral:watch:notif-extend the rest it names, on any page\n",
        'lamaral:watch:notif-extend')

# WL — gym mode drives the watch (health review §4.2, rank 9; step 3b; lib/lamaral/watch/gym_link.dart, off until the
# watch's follow mode). Gym mode's own write of a set goes through the link's queue while a Together session runs, so
# a set logged on both devices stays one row ("No duplicate sets").
replace(GN,
        "      final logs = ref.read(workoutLogProvider);\n"
        "      if (log.id == null) {\n"
        "        await logs.addEntry(log, dayId: state.dayId);\n"
        "      } else {\n"
        "        await logs.updateEntry(log);\n"
        "      }\n",
        "      final logs = ref.read(workoutLogProvider);\n"
        "      // lamaral:watch:link-write on the watch link's queue while it runs (one row per set)\n"
        "      await freyaLinkWrite(\n"
        "        ref,\n"
        "        slotPage.key,\n"
        "        log,\n"
        "        wasDone: wasDone,\n"
        "        add: () => logs.addEntry(log, dayId: state.dayId),\n"
        "        update: () => logs.updateEntry(log),\n"
        "      );\n",
        'lamaral:watch:link-write')
insert_before(GN, REST_IMPORT.format('notifier'), LINK_IMPORT.format('notifier'), 'lamaral:watch:link-import-notifier')

# WP — same set, same values (part 2; tool/lamaral/watch/FOLLOW-PLAN.md "Same set, same values"). The link sends the
# form's values once it has loaded them (`freyaLinkFormProvider`: which log page the form holds, and whether its last
# values are in), never the plan's numbers meanwhile. Exercises added during the workout are saved with its progress
# and come back with it (lib/lamaral/watch/added_exercises.dart), so their sets keep their link keys (`x<id>:<n>`)
# across an app restart.
insert_before(GN, LINK_IMPORT.format('notifier'),
              "import 'package:wger/lamaral/watch/added_exercises.dart'; // lamaral:watch:added-import\n",
              'lamaral:watch:added-import')
replace(GN,
        "      ref.read(gymLogProvider.notifier).editLog(loggedEntry);\n",
        "      freyaLinkFormLoading(ref, slotPage!.key); // lamaral:watch:form-edit a logged set's form is loaded as is\n"
        "      ref.read(gymLogProvider.notifier).editLog(loggedEntry);\n"
        "      freyaLinkFormLoaded(ref, slotPage.key);\n",
        'lamaral:watch:form-edit')
replace(GN,
        "    final logNotifier = ref.read(gymLogProvider.notifier)..setLog(_draftFor(slotEntryPage));\n"
        "    if (!state.stickySetValues) {\n"
        "      return;\n"
        "    }\n",
        "    // lamaral:watch:form-new the form is loaded once its last values are in (or none are kept)\n"
        "    freyaLinkFormLoading(ref, slotEntryPage.key);\n"
        "    final logNotifier = ref.read(gymLogProvider.notifier)..setLog(_draftFor(slotEntryPage));\n"
        "    if (!state.stickySetValues) {\n"
        "      freyaLinkFormLoaded(ref, slotEntryPage.key);\n"
        "      return;\n"
        "    }\n",
        'lamaral:watch:form-new')
replace(GN,
        "      logNotifier.copyValuesFrom(lastValues);\n    }\n",
        "      logNotifier.copyValuesFrom(lastValues);\n    }\n"
        "    if (ref.mounted) {\n"
        "      freyaLinkFormLoaded(ref, slotEntryPage.key); // lamaral:watch:form-loaded\n"
        "    }\n",
        'lamaral:watch:form-loaded')
insert_after(GN, "    final freyaRestSaved = freyaSaveRest(state); // lamaral:watch:rest-save\n",
             "    final freyaAddedSaved = freyaSaveAdded(state); // lamaral:watch:added-save\n",
             'lamaral:watch:added-save')
insert_after(GN, "    await freyaRestSaved; // lamaral:watch:rest-save-wait\n",
             "    await freyaAddedSaved; // lamaral:watch:added-save-wait\n",
             'lamaral:watch:added-save-wait')
insert_after(GN, "    await PreferenceHelper.asyncPref.remove(freyaStoredRestKey); // lamaral:watch:rest-clear-saved\n",
             "    await PreferenceHelper.asyncPref.remove(freyaAddedExercisesKey); // lamaral:watch:added-clear\n",
             'lamaral:watch:added-clear')
insert_before(GN, "    // Without the logs the done sets and timers still come back, a correction\n",
              "    // lamaral:watch:added-restore the exercises added during this workout come back first, so their pages\n"
              "    // (and their sets' progress) do\n"
              "    final freyaAdded = await freyaLoadAdded(ref, saved.workoutStart);\n"
              "    if (freyaAdded.isNotEmpty && state.addedExercises.isEmpty) {\n"
              "      state = state.copyWith(addedExercises: freyaAdded);\n"
              "      calculatePages();\n"
              "    }\n\n",
              'lamaral:watch:added-restore')
