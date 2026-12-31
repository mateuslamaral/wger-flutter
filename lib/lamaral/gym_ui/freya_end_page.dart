/*
 * This file is part of wger Workout Manager <https://github.com/wger-project>.
 * Copyright (c) 2026 wger Team
 *
 * wger Workout Manager is free software: you can redistribute it and/or modify
 * it under the terms of the GNU Affero General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Affero General Public License for more details.
 *
 * You should have received a copy of the GNU Affero General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

// Freya's end of the workout: ONE page (Mateus, 2026-12-29) in place of upstream's session form and summary
// (session_page.dart, summary.dart). It does everything those two do: saves feeling, comment, start and end time to
// the right session, asks for the records, shows duration, volume, muscles and exercises, then clears the workout and
// closes gym mode. The gym state still lists upstream's summary page; the PageView ends here, so it is never reached.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/widgets/async_value_widget.dart';
import 'package:wger/core/widgets/datetime_input.dart';
import 'package:wger/core/widgets/error.dart';
import 'package:wger/core/widgets/progress_indicator.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/features/routines/validators.dart';
import 'package:wger/features/routines/widgets/logs/exercises_expansion_card.dart';
import 'package:wger/features/routines/widgets/logs/muscle_groups.dart';
import 'package:wger/features/trophies/models/user_trophy.dart';
import 'package:wger/features/trophies/models/user_trophy_context_data.dart';
import 'package:wger/features/trophies/providers/trophy_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

import 'dashboard/freya_stored_workout.dart';
import 'freya_gym.dart';
import 'freya_rest_page.dart';

/// The server works a record out when the last set reaches it, which can be after this page opened: ask again once.
const _recordsRetry = Duration(seconds: 4);

/// Records of more exercises than this are counted, not listed (the exercises below mark every one).
const _maxRecords = 3;

/// The sessions (ids) this workout's sets are logged in.
Set<String> _loggedIn(GymModeState gym) =>
    gym.progress.values.where((p) => p.done).map((p) => p.loggedEntry?.sessionId).nonNulls.toSet();

/// The session this workout saves to: the one its sets are logged in, else one still running (a workout can cross
/// midnight), else, with sets done, one that ended during this workout, else a new one from the start of the workout.
/// Unlike upstream's SessionPage never one that was over before: that is the morning's, not this workout.
WorkoutSession freyaSessionToSave(List<WorkoutSession> sessions, GymModeState gym, DateTime now) {
  final ours = sessions.where((s) => s.routineId == gym.routine.id);
  final loggedIn = _loggedIn(gym);
  return ours.where((s) => loggedIn.contains(s.id)).sortedBy((s) => s.datetimeStart).lastOrNull ??
      ours.firstWhereOrNull(
        (s) => s.datetimeEnd == null && now.difference(s.datetimeStart) <= sessionMaxDuration,
      ) ??
      (gym.progress.values.any((p) => p.done)
          ? ours.firstWhereOrNull((s) => s.datetimeEnd?.isAfter(gym.workoutStart) ?? false)
          : null) ??
      WorkoutSession(dayId: gym.dayId, datetimeStart: gym.workoutStart, routineId: gym.routine.id);
}

/// What was changed on the page, apart from the session itself: the session can arrive or change while the page is
/// open. Null = untouched.
@immutable
class FreyaEndEdits {
  const FreyaEndEdits({
    this.impression,
    this.notes,
    this.start,
    this.end,
    this.endCleared = false,
    this.timesFor,
    this.setsDone = 0,
  });

  final WorkoutImpression? impression;
  final String? notes;

  /// As picked; [applyTo] puts them on the session's day.
  final TimeOfDay? start;
  final TimeOfDay? end;
  final bool endCleared;

  /// The session (id) the times were picked for, null when it wasn't stored yet, and the sets done by then.
  final String? timesFor;
  final int setsDone;

  FreyaEndEdits withImpression(WorkoutImpression v) => _with(impression: v);

  FreyaEndEdits withNotes(String v) => _with(notes: v);

  FreyaEndEdits _with({WorkoutImpression? impression, String? notes}) => FreyaEndEdits(
    impression: impression ?? this.impression,
    notes: notes ?? this.notes,
    start: start,
    end: end,
    endCleared: endCleared,
    timesFor: timesFor,
    setsDone: setsDone,
  );

  FreyaEndEdits withTimes({
    required TimeOfDay? start,
    required TimeOfDay? end,
    required bool endCleared,
    String? timesFor,
    int setsDone = 0,
  }) => FreyaEndEdits(
    impression: impression,
    notes: notes,
    start: start,
    end: end,
    endCleared: endCleared,
    timesFor: timesFor,
    setsDone: setsDone,
  );

  /// What still holds for [session] with [done] sets done: times picked for another workout's session are not this
  /// one's, and an end time from before the last sets is not the end. The feeling and the comment always hold.
  FreyaEndEdits validFor(WorkoutSession session, int done) {
    if (timesFor != null && timesFor != session.id) {
      return withTimes(start: null, end: null, endCleared: false);
    }
    if (done > setsDone && (end != null || endCleared)) {
      return withTimes(start: start, end: null, endCleared: false, timesFor: timesFor);
    }
    return this;
  }

  /// [session] with the edits; without an end time of its own or a picked one it ends at [now]. [lastSet]: the latest
  /// of this workout's sets logged in [session] ([freyaLastSetIn]); after its stored end (the watch's, imported
  /// first: step 5 §2.4, both devices joined one session out of reach) the workout went on here, so it ends at [now].
  WorkoutSession applyTo(WorkoutSession session, DateTime now, {DateTime? lastSet}) {
    // In the device zone the pickers show (as SessionForm).
    final day = session.datetimeStart.toLocal();
    DateTime at(TimeOfDay t, {int plus = 0}) =>
        DateTime(day.year, day.month, day.day + plus, t.hour, t.minute);

    final begin = start == null ? session.datetimeStart : at(start!);
    final stored = session.datetimeEnd;
    var finish = stored ?? now;
    if (stored != null && lastSet != null && lastSet.isAfter(stored)) {
      finish = now.isAfter(lastSet) ? now : lastSet;
    }
    if (end != null) {
      finish = at(end!);
      if (finish.isBefore(begin)) {
        // The picker has no seconds: the start's own minute is the start. Earlier than that is past midnight.
        finish = begin.difference(finish) < const Duration(minutes: 1) ? begin : at(end!, plus: 1);
      }
    }
    return session.copyWith(
      impression: impression ?? session.impression,
      notes: notes ?? session.notes,
      datetimeStart: begin,
      datetimeEnd: endCleared ? null : finish,
    );
  }
}

/// The latest of [gym]'s sets logged in [sessionId], or null.
DateTime? freyaLastSetIn(GymModeState gym, String? sessionId) => sessionId == null
    ? null
    : gym.progress.values
          .where((p) => p.done && p.loggedEntry?.sessionId == sessionId)
          .map((p) => p.loggedEntry!.date)
          .maxOrNull;

/// The edits of the running workout. They outlive the page, so going back to the sets or closing gym mode loses
/// nothing; they belong to one workout (by its start) and go when it ends.
final freyaEndEditsProvider =
    NotifierProvider<FreyaEndEditsNotifier, ({DateTime workout, FreyaEndEdits edits})?>(
      FreyaEndEditsNotifier.new,
    );

class FreyaEndEditsNotifier extends Notifier<({DateTime workout, FreyaEndEdits edits})?> {
  @override
  ({DateTime workout, FreyaEndEdits edits})? build() => null;

  FreyaEndEdits of(DateTime workout) =>
      state != null && state!.workout == workout ? state!.edits : const FreyaEndEdits();

  void set(DateTime workout, FreyaEndEdits edits) => state = (workout: workout, edits: edits);

  void clear() => state = null;
}

class FreyaEndPage extends ConsumerStatefulWidget {
  const FreyaEndPage({super.key});

  @override
  ConsumerState<FreyaEndPage> createState() => _FreyaEndPageState();
}

class _FreyaEndPageState extends ConsumerState<FreyaEndPage> {
  final _logger = Logger('FreyaEndPage');

  /// The session the page saves to, as stored (no id: none yet), and the same with the edits.
  WorkoutSession? _session;
  late WorkoutSession _draft;

  /// The end time offered: when the page was last arrived at.
  late DateTime _arrived = clock.now();
  bool _shown = true;

  /// The workout the edits on screen belong to (by its start).
  DateTime? _workout;

  int _notesSeed = 0;
  bool _detailsOpen = false;
  bool _saving = false;

  /// Sets done / planned and the first open one. Kept once the workout is cleared, while the page slides away.
  ({int done, int total, int? firstOpen}) _sets = (done: 0, total: 0, firstOpen: null);

  Timer? _retry;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // As upstream's summary: records are REST-only extras, not asked for offline.
    if (!_asked && ref.read(networkStatusProvider)) {
      // Not during the build: the fetch changes a provider.
      scheduleMicrotask(_fetchRecords);
      _retry = Timer(_recordsRetry, _fetchRecords);
    }
    _asked = true;
  }

  void _fetchRecords() {
    if (mounted) {
      unawaited(
        ref
            .read(trophyStateProvider.notifier)
            .fetchUserTrophies(language: Localizations.localeOf(context).languageCode),
      );
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  FreyaEndEdits _editsFor(WorkoutSession session) => ref
      .read(freyaEndEditsProvider.notifier)
      .of(ref.read(gymStateProvider).workoutStart)
      .validFor(session, _sets.done);

  void _edit(FreyaEndEdits Function(FreyaEndEdits e) change) => ref
      .read(freyaEndEditsProvider.notifier)
      .set(ref.read(gymStateProvider).workoutStart, change(_editsFor(_session!)));

  void _editStart(TimeOfDay t) => _edit(
    (e) => e.withTimes(
      start: t,
      end: e.end,
      endCleared: e.endCleared,
      timesFor: _session!.id,
      setsDone: e.setsDone,
    ),
  );

  /// Null clears it.
  void _editEnd(TimeOfDay? t) => _edit(
    (e) => e.withTimes(
      start: e.start,
      end: t,
      endCleared: t == null,
      timesFor: _session!.id,
      setsDone: _sets.done,
    ),
  );

  /// Which of [sessions] the page saves to. One it has is kept, with its latest stored values, unless it was an
  /// earlier one and this workout's own turns up: a running one, or the one its sets are logged in.
  void _pickSession(List<WorkoutSession> sessions, GymModeState gym) {
    final old = _session;
    final found = freyaSessionToSave(sessions, gym, clock.now());
    final same = old?.id == null ? null : sessions.firstWhereOrNull((s) => s.id == old!.id);
    final running = found.id != null && found.datetimeEnd == null;
    final next =
        same == null || (same.datetimeEnd != null && running) || _loggedIn(gym).contains(found.id)
        ? found
        : same;
    final edits = _editsFor(next);
    // The comment field owns its text: a new one when what it would save changed under it.
    if (old != null &&
        (_workout != gym.workoutStart || (next.notes != old.notes && edits.notes == null))) {
      _notesSeed++;
    }
    _workout = gym.workoutStart;
    _session = next;
    _draft = edits.applyTo(next, _arrived, lastSet: freyaLastSetIn(gym, next.id));
  }

  void _readSets(GymModeState gym) {
    if (!gym.isInitialized) {
      return;
    }
    final sets = gym.pages.expand((p) => p.slotPages).where((p) => p.type == SlotPageType.log);
    _sets = (
      done: sets.where((s) => gym.progressOf(s.key).done).length,
      total: sets.length,
      firstOpen: sets.firstWhereOrNull((s) => !gym.progressOf(s.key).done)?.pageIndex,
    );
  }

  Future<void> _save() async {
    final session = _session;
    // A second tap before the rebuild that disables the button must not save twice.
    if (_saving || session == null) {
      return;
    }
    // Not the last build's copy: an edit can be newer.
    final draft = _editsFor(
      session,
    ).applyTo(session, _arrived, lastSet: freyaLastSetIn(ref.read(gymStateProvider), session.id));
    final error = validateWorkoutSessionTimes(
      datetimeStart: draft.datetimeStart,
      datetimeEnd: draft.datetimeEnd,
      i18n: AppLocalizations.of(context),
    );
    if (error != null) {
      // Own words: upstream's Portuguese says it the wrong way round, and the second one has none.
      final before = draft.datetimeEnd!.isBefore(draft.datetimeStart);
      setState(() => _detailsOpen = true);
      showFreyaToast(
        context,
        before
            ? FreyaTexts.of(context).endBeforeStart
            : FreyaTexts.of(context).tooLong(sessionMaxDuration.inHours),
        worked: false,
      );
      return;
    }

    if ((draft.notes?.length ?? 0) > WorkoutSession.maxNotesChars) {
      setState(() => _detailsOpen = true);
      showFreyaToast(context, FreyaTexts.of(context).commentTooLong, worked: false);
      return;
    }

    setState(() => _saving = true);
    try {
      final sessions = ref.read(workoutSessionProvider.notifier);
      if (draft.id == null) {
        await sessions.addEntry(draft);
      } else {
        await sessions.updateEntry(draft);
      }
    } catch (e, s) {
      _logger.warning('Could not save the session', e, s);
      if (mounted) {
        setState(() => _saving = false);
        showFreyaToast(
          context,
          FreyaTexts.of(context).notSaved,
          worked: false,
        );
      }
      return;
    }
    HapticFeedback.mediumImpact();
    if (mounted) {
      showFreyaToast(
        context,
        FreyaTexts.of(context).workoutSaved,
        worked: true,
        center: true,
        duration: const Duration(seconds: 2),
      );
    }
    _finish();
  }

  /// Ends the workout, as upstream's summary does.
  void _finish({bool saved = true}) {
    if (!mounted) {
      return;
    }
    if (!saved) {
      // Left, not finished: cleared while gym mode shows, the Live Activity would say "Treino concluído".
      ref.read(gymModeVisibleProvider.notifier).set(false);
    }
    // The page keeps what it shows while it slides away.
    setState(() => _saving = true);
    unawaited(
      ref.read(freyaEndedWorkoutsProvider.notifier).add({
        ..._loggedIn(ref.read(gymStateProvider)),
        if (saved) ?_draft.id,
      }),
    );
    ref.read(gymStateProvider.notifier).clear();
    ref.read(freyaEndEditsProvider.notifier).clear();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final gym = ref.watch(gymStateProvider);
    _readSets(gym);

    final header = FreyaGymHeader(
      title:
          gym.routine.dayData.firstWhereOrNull((d) => d.day?.id == gym.dayId)?.day?.name ??
          gym.routine.name,
    );
    ref.watch(freyaEndEditsProvider);
    if (gym.isInitialized) {
      // A page with the focus in it stays alive behind the others: back on it, the workout ends now.
      final shown = gym.currentPage == freyaGymEndPageIndex(gym);
      if (shown && !_shown) {
        _arrived = clock.now();
      }
      _shown = shown;
    }

    return ColoredBox(
      color: c.groupedBackground,
      child: AsyncValueWidget<List<WorkoutSession>>(
        value: ref.watch(workoutSessionProvider),
        loggerName: 'FreyaEndPage',
        loading: Column(
          children: [
            header,
            const Expanded(child: BoxedProgressIndicator()),
          ],
        ),
        errorBuilder: (e, st) => SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    StreamErrorIndicator(e, stacktrace: st),
                    const SizedBox(height: 12),
                    FreyaPrimaryButton(
                      onPressed: () => ref.invalidate(workoutSessionProvider),
                      icon: Icons.refresh_rounded,
                      iconOnly: true,
                      label: FreyaTexts.of(context).tryAgain,
                    ),
                    TextButton(
                      onPressed: _saving ? null : () => _finish(saved: false),
                      child: Text(
                        FreyaTexts.of(context).dontSave,
                        semanticsLabel: FreyaTexts.of(context).dontSaveSpoken,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        data: (sessions) {
          if (!_saving || _session == null) {
            _pickSession(sessions, gym);
          }
          return _content(context, _draft, header);
        },
      ),
    );
  }

  Widget _content(BuildContext context, WorkoutSession draft, Widget header) {
    final theme = Theme.of(context);
    // The routine's copy of the session: its logs carry their exercises, the session provider's don't.
    final routineId = ref.read(gymStateProvider).routine.id;
    final logs =
        ref
            .watch(routinesRiverpodProvider)
            .value
            ?.routines
            .firstWhereOrNull((r) => r.id == routineId)
            ?.sessions
            .firstWhereOrNull((s) => s.id != null && s.id == draft.id)
            ?.logs ??
        const <Log>[];
    final session = draft.copyWith(logs: logs);
    // Upstream's cards need the exercise, which can still be missing right after an install.
    final known = logs.where((l) => l.exerciseObjOrNull != null).toList();
    final records = ref
        .watch(trophyStateProvider)
        .prTrophies
        .where((t) => draft.id != null && t.contextData?.sessionId == draft.id)
        .toList();
    final nothingDone = _sets.done == 0 && logs.isEmpty;

    final content = Padding(
      key: const ValueKey('freya-end-content'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_sets.firstOpen case final open?) ...[
            Center(
              child: TextButton(
                style: TextButton.styleFrom(
                  backgroundColor: FreyaColors.of(context).fill,
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: FreyaColors.of(context).label.withValues(alpha: 0.08)),
                  ),
                ),
                onPressed: _saving ? null : () => ref.read(gymStateProvider.notifier).goTo(open),
                child: Semantics(
                  label: FreyaTexts.of(context).backToWorkout(_sets.total - _sets.done),
                  excludeSemantics: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FreyaSetIcon(size: 13, open: true, color: FreyaColors.of(context).label),
                      const SizedBox(width: 8),
                      Text(
                        '${_sets.total - _sets.done}',
                        style: freyaNumberStyle(20, color: FreyaColors.of(context).label),
                      ),
                      const SizedBox(width: 4),
                      FreyaIcon(
                        Icons.play_arrow_rounded,
                        size: 26,
                        color: FreyaColors.of(context).accentBright,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
          _Numbers(session: session),
          if (records.isNotEmpty) ...[
            const SizedBox(height: 12),
            _Records(records: records, logs: logs),
          ],
          // What still needs him; without rest screens also the last set's target
          const FreyaTargetCard('session', padding: EdgeInsets.only(top: 12)),
          const SizedBox(height: 12),
          _Feeling(
            value: draft.impression,
            onChanged: (v) => _edit((e) => e.withImpression(v)),
            details: _details(context, draft),
          ),
          if (known.isNotEmpty) ...[
            const SizedBox(height: 24),
            Theme(
              // As wide as the page's own cards.
              data: theme.copyWith(
                cardTheme: theme.cardTheme.copyWith(margin: EdgeInsets.zero),
              ),
              child: Column(
                children: [
                  MuscleGroupsCard(known),
                  const SizedBox(height: 12),
                  ExercisesCard(draft.copyWith(logs: known), records),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    final buttons = Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FreyaPrimaryButton(
            key: const ValueKey('save-button'),
            onPressed: _saving ? null : _save,
            icon: Icons.check_rounded,
            iconOnly: true,
            label: FreyaTexts.of(context).saveWorkout,
          ),
          // With sets logged the session exists already and has to get its end time.
          if (nothingDone)
            TextButton(
              onPressed: _saving ? null : () => _finish(saved: false),
              child: Text(
                FreyaTexts.of(context).dontSave,
                semanticsLabel: FreyaTexts.of(context).dontSaveSpoken,
              ),
            ),
        ],
      ),
    );

    return FreyaGymFrame(
      scrollKey: const ValueKey('freya-end-scroll'),
      header: header,
      buttons: buttons,
      children: [
        LayoutBuilder(
          builder: (context, box) =>
              _Hero(done: _sets.done, total: _sets.total, width: box.maxWidth),
        ),
        content,
      ],
    );
  }

  /// "Horário e comentário 18:02–18:54": prefilled and folded; one tap opens the fields in place.
  Widget _details(BuildContext context, WorkoutSession draft) {
    final c = FreyaColors.of(context);
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final loc = MaterialLocalizations.of(context);
    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    String hm(DateTime t) =>
        loc.formatTimeOfDay(TimeOfDay.fromDateTime(t.toLocal()), alwaysUse24HourFormat: use24);
    final end = draft.datetimeEnd;
    final times = '${hm(draft.datetimeStart)}–${end == null ? '?' : hm(end)}';
    final notes = draft.notes?.trim() ?? '';
    final stacked = freyaBigText(context);

    final start = TimeInputWidget(
      key: const ValueKey('time-start'),
      value: TimeOfDay.fromDateTime(draft.datetimeStart.toLocal()),
      labelText: FreyaTexts.of(context).timeStart,
      onChanged: _editStart,
    );
    final finish = TimeInputWidget(
      key: const ValueKey('time-end'),
      value: end == null ? null : TimeOfDay.fromDateTime(end.toLocal()),
      labelText: FreyaTexts.of(context).timeEnd,
      onCleared: () => _editEnd(null),
      onChanged: _editEnd,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            button: true,
            expanded: _detailsOpen,
            child: InkWell(
              onTap: () => setState(() => _detailsOpen = !_detailsOpen),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 2,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: FreyaFact(
                                times,
                                icon: Icons.schedule_rounded,
                                size: 22,
                                label: FreyaTexts.of(context).timeAndComment(times),
                                style: freyaNumberStyle(
                                  17,
                                  color: c.label,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (!_detailsOpen && notes.isEmpty)
                              FreyaIcon(
                                Icons.add_comment_outlined,
                                size: 22,
                                color: c.secondaryLabel,
                              ),
                            if (notes.isNotEmpty && !_detailsOpen)
                              SizedBox(
                                width: double.infinity,
                                child: Text(
                                  notes,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FreyaIcon(
                        _detailsOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        color: c.secondaryLabel,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_detailsOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            // On the card the theme's card-coloured fields would have no visible edge.
            child: Theme(
              data: theme.copyWith(
                inputDecorationTheme: theme.inputDecorationTheme.copyWith(fillColor: c.fill),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (stacked) ...[
                    start,
                    const SizedBox(height: 12),
                    finish,
                  ] else
                    Row(
                      children: [
                        Expanded(child: start),
                        const SizedBox(width: 12),
                        Expanded(child: finish),
                      ],
                    ),
                  const SizedBox(height: 12),
                  KeyedSubtree(
                    key: ValueKey(_notesSeed),
                    child: TextFormField(
                      key: const ValueKey('end-notes'),
                      initialValue: draft.notes,
                      decoration: InputDecoration(
                        labelText: FreyaTexts.of(context).comment,
                      ),
                      minLines: 2,
                      maxLines: 5,
                      // Counts what is seen, so one emoji is 1; _save checks the length the server counts.
                      maxLength: WorkoutSession.maxNotesChars,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (v) => _edit((e) => e.withNotes(v)),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The page's one glow: a green ring filled by the sets done, "18/18" inside. The runes stay beside it.
class _Hero extends StatelessWidget {
  const _Hero({required this.done, required this.total, required this.width});

  final int done;
  final int total;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4);
    final size = (176 * scale).clamp(0, width - 120).toDouble();
    const top = 12.0;
    final complete = total > 0 && done >= total;
    return SizedBox(
      height: top + size + 16,
      child: Stack(
        children: [
          Positioned.fill(
            child: FreyaRunePattern(focus: Offset(width / 2, top + size / 2), radius: size / 2),
          ),
          Positioned(
            top: top,
            left: (width - size) / 2,
            child: Semantics(
              label: [
                FreyaTexts.of(context).setsDone(done, total),
                if (complete) FreyaTexts.of(context).workoutDone,
              ].join('. '),
              excludeSemantics: true,
              child: SizedBox.square(
                dimension: size,
                child: CustomPaint(
                  painter: FreyaRingPainter(
                    // The painter draws what is left of a rest (1 = over, full ring): none done = the bare track.
                    progress: complete || done == 0 ? 1 : 1 - done / total,
                    color: done == 0 ? Colors.transparent : c.success,
                    track: c.separator.withValues(alpha: 0.8),
                    glow: freyaGlowEnabled(context) && done > 0 ? c.success : null,
                    stroke: 12,
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(size * 0.16),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (complete)
                            FreyaIcon(Icons.check_rounded, size: 34, color: c.success)
                          else
                            FreyaDumbbellIcon(size: 24, color: c.secondaryLabel),
                          const SizedBox(height: 4),
                          Text('$done/$total', style: freyaNumberStyle(44, color: c.label)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Duration (follows the edited times) and volume.
class _Numbers extends StatelessWidget {
  const _Numbers({required this.session});

  final WorkoutSession session;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final c = FreyaColors.of(context);

    final d = session.duration;
    final valid = d != null && !d.isNegative;
    final h = valid ? d.inHours : 0;
    final m = valid ? d.inMinutes.remainder(60) : 0;
    final duration = !valid
        ? '–'
        : (h == 0 ? FreyaTexts.minutes(m) : FreyaTexts.hoursMinutes(h, m));
    // Mostly one system per user: the higher one, as upstream's summary.
    final imperial = session.volume['imperial']! > session.volume['metric']!;
    final volume = session.volume[imperial ? 'imperial' : 'metric']!.round();
    final volumeText = '${freyaNum(context, volume)} ${imperial ? i18n.lb : i18n.kg}';

    Widget number(Widget icon, String label, String value, String spoken) => Semantics(
      container: true,
      label: '$label, $spoken',
      excludeSemantics: true,
      child: Column(
        children: [
          icon,
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              style: freyaNumberStyle(28, color: c.label),
            ),
          ),
        ],
      ),
    );
    final a = number(
      FreyaIcon(
        Icons.schedule_rounded,
        size: 24,
        color: c.secondaryLabel,
      ),
      i18n.duration,
      duration,
      !valid ? t.noEndTime : t.spokenDuration(d),
    );
    final b = number(
      SizedBox(
        height: freyaIconSize(context, 24),
        child: Center(
          child: FreyaDumbbellIcon(size: freyaIconSize(context, 20), color: c.secondaryLabel),
        ),
      ),
      i18n.volume,
      volumeText,
      '${freyaNum(context, volume)} ${imperial ? t.pounds : t.kilos}',
    );
    return FreyaChamferCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      child: IntrinsicHeight(
        child: Row(
          children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Container(width: 1, color: c.edge),
            const SizedBox(width: 12),
            Expanded(child: b),
          ],
        ),
      ),
    );
  }
}

/// This session's personal records: all of them counted, one line per exercise with its best first.
class _Records extends StatelessWidget {
  const _Records({required this.records, required this.logs});

  final List<UserTrophy> records;
  final List<Log> logs;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final groups = [
      for (final group in records.groupListsBy((r) => r.contextData!.exerciseId).values)
        group.sortedBy((r) => -r.contextData!.oneRepMaxEstimate),
    ];
    final more = groups.skip(_maxRecords).expand((g) => g).length;

    String? setText(ContextData data) {
      final log =
          logs.firstWhereOrNull((l) => l.id == data.logId) ??
          logs.firstWhereOrNull((l) => l.weightUnitId == data.weightUnitId);
      return freyaSetText(
        context,
        data.repetitions,
        data.weight,
        log?.weightUnitObj?.name ?? (data.weightUnitId == WEIGHT_UNIT_LB ? FreyaTexts.lb : null),
        repUnit: freyaRepUnit(
          logs
              .firstWhereOrNull((l) => l.repetitionsUnitId == data.repetitionsUnitId)
              ?.repetitionsUnitObj,
        ),
      );
    }

    Widget row(List<UserTrophy> group) {
      final exercise = logs
          .firstWhereOrNull((l) => l.exerciseId == group.first.contextData!.exerciseId)
          ?.exerciseObjOrNull;
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Wrap(
          spacing: 10,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (exercise != null)
              Text(
                exercise.getTranslation(Localizations.localeOf(context).languageCode).name,
                style: text.titleMedium,
              ),
            Text(
              group.map((r) => setText(r.contextData!)).nonNulls.join(' · '),
              style: freyaNumberStyle(17, color: c.label),
            ),
          ],
        ),
      );
    }

    return MergeSemantics(
      child: FreyaChamferCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Row(
          children: [
            FreyaIcon(
              Icons.emoji_events_outlined,
              semanticLabel: FreyaTexts.of(context).records(records.length),
              color: c.success,
              size: 30,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...groups.take(_maxRecords).map(row),
                  if (more > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('+$more', style: text.bodyMedium),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How it was: three faces, one tap; [details] is the folded row below them, in the same card.
class _Feeling extends StatelessWidget {
  const _Feeling({required this.value, required this.onChanged, required this.details});

  final WorkoutImpression value;
  final ValueChanged<WorkoutImpression> onChanged;
  final Widget details;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);

    Widget choice(WorkoutImpression v) {
      final selected = v == value;
      final word = switch (v) {
        WorkoutImpression.bad => t.bad,
        WorkoutImpression.neutral => t.neutral,
        WorkoutImpression.good => t.good,
      };
      return Semantics(
        inMutuallyExclusiveGroup: true,
        selected: selected,
        button: true,
        child: Material(
          color: c.fill,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(12)),
            side: selected
                ? BorderSide(color: c.accentBright, width: 2)
                : BorderSide(color: c.label.withValues(alpha: 0.08)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => onChanged(v),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    // On a narrow phone the largest faces are wider than their third
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: FreyaIcon(
                          switch (v) {
                            WorkoutImpression.bad => Icons.sentiment_dissatisfied_rounded,
                            WorkoutImpression.neutral => Icons.sentiment_neutral_rounded,
                            WorkoutImpression.good => Icons.sentiment_satisfied_alt_rounded,
                          },
                          size: 32,
                          semanticLabel: word,
                          color: selected ? c.label : c.secondaryLabel,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    const values = WorkoutImpression.values;
    return FreyaChamferCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (final v in values) ...[
                      if (v != values.first) const SizedBox(width: 8),
                      Expanded(child: choice(v)),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.separator),
          details,
        ],
      ),
    );
  }
}
