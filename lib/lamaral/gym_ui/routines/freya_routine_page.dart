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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md
// A routine: its days with their exercises. The day to train next has the big button, the others a small one.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/widgets/confirm_delete_dialog.dart';
import 'package:wger/core/widgets/object_gone_redirect.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_edit_screen.dart';
import 'package:wger/features/routines/screens/routine_logs_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_stored_workout.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/gym_ui/freya_start_page.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';

import 'freya_routines_page.dart';

enum _RoutineAction { logs, edit, delete }

class FreyaRoutinePage extends ConsumerWidget {
  const FreyaRoutinePage(this.routineId, {super.key});

  final int routineId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final state = ref.watch(routinesRiverpodProvider);
    final loaded = state.value;
    if (loaded == null) {
      return FreyaPage(
        title: t.routine,
        children: [
          if (state.hasError)
            FreyaRoutinesError(ref)
          else
            FreyaLoadingCard(title: t.routine, heights: const [24, 56]),
        ],
      );
    }
    final routine = loaded.findByIdOrNull(routineId);
    if (routine == null) {
      return objectGoneRedirect(context);
    }

    final online = ref.watch(networkStatusProvider);
    final today = ref.watch(freyaTodayProvider);
    // Loads its days once, as the Dashboard does for its routine
    final hydration = online && !routine.isHydrated
        ? ref.watch(routineHydrationProvider(routineId))
        : null;
    final days = _days(ref, routine, loaded.routines, today);
    void edit() => unawaited(
      Navigator.of(context).pushNamed(RoutineEditScreen.routeName, arguments: routineId),
    );
    return FreyaPage(
      title: routine.name,
      longTitle: true,
      actions: [
        freyaMenu<_RoutineAction>(
          label: t.more,
          items: [
            (_RoutineAction.logs, Icons.history_rounded, t.workoutLogs),
            if (online) (_RoutineAction.edit, Icons.edit_rounded, t.editRoutine),
            (_RoutineAction.delete, Icons.delete_outline_rounded, t.deleteRoutine),
          ],
          onSelected: (action) => switch (action) {
            _RoutineAction.logs => unawaited(
              Navigator.of(context).pushNamed(WorkoutLogsScreen.routeName, arguments: routineId),
            ),
            _RoutineAction.edit => edit(),
            _RoutineAction.delete => unawaited(
              showConfirmDeleteDialog(
                context,
                itemName: routine.name,
                onConfirm: () =>
                    ref.read(routinesRiverpodProvider.notifier).deleteRoutine(routineId),
                // While the question is open, objectGoneRedirect leaves this page alone
                onDeleted: () => Navigator.of(context).pop(),
              ),
            ),
          },
        ),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FreyaRoutineDates(routine),
        ),
        if (routine.description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(routine.description, style: Theme.of(context).textTheme.bodyLarge),
          ),
        if (!routine.isHydrated)
          if (!online)
            FreyaNoteCard(
              sign: Icons.cloud_off_rounded,
              title: t.routineNotDownloaded,
              button: t.tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: () => unawaited(ref.read(networkStatusProvider.notifier).check()),
            )
          else if (hydration?.hasError ?? false)
            FreyaNoteCard(
              sign: Icons.fitness_center_rounded,
              title: t.notLoaded,
              titleLabel: t.notLoadedNamed(t.routine),
              button: t.tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: () => ref.invalidate(routineHydrationProvider(routineId)),
            )
          else
            FreyaLoadingCard(title: t.routine, heights: const [24, 56])
        else if (days.isEmpty)
          FreyaNoteCard(
            sign: Icons.fitness_center_rounded,
            title: t.noDays,
            button: t.editRoutine,
            icon: Icons.edit_rounded,
            onPressed: online ? edit : null,
          ),
        for (final day in days)
          if (isTrainingDay(day.data))
            _DayCard(routine, day.data, today: today, isNext: day.isNext, done: day.done)
          else
            _RestCard(day.data, today: today),
      ],
    );
  }

  /// The routine's days as today has them, in their order: those of the iteration [today] is in, but the one to train
  /// next as it comes, which may be in the iteration after.
  ///
  /// Next is the one begun and not ended, today's, or the first after a workout of today, as the Dashboard has it. Only
  /// in the routine of today, and not before the workouts are known.
  List<({DayData data, bool isNext, bool done})> _days(
    WidgetRef ref,
    Routine routine,
    List<Routine> routines,
    DateTime today,
  ) {
    final zone = ref.watch(ownerTimeZoneProvider);
    final sessions = ref.watch(workoutSessionProvider).value;
    final ended = ref.watch(freyaEndedWorkoutsProvider).value;
    final now = clock.now();
    final iteration = routine.getIteration(date: today) ?? 1;
    // A fixed week repeats a day: its last one, as upstream has it
    final days = {
      for (final d in routine.dayData)
        if (d.iteration == iteration && d.day?.id != null) d.day!.id!: d,
    };
    final known = sessions != null && ended != null;
    final all = known ? sessions : const <WorkoutSession>[];
    bool isOpen(WorkoutSession s) => freyaIsOpen(s, now, ended!);
    final closed = all.whereNot(isOpen).toList();
    DayData? next;
    if (known && activeRoutineOn(routines, today)?.id == routineId) {
      final trained = closed.any((s) => dateOnly(s.localDayIn(zone)) == today);
      next =
          all
              .where((s) => s.routineId == routineId && isOpen(s))
              .map((s) => days[s.dayId])
              .nonNulls
              .firstOrNull ??
          routine.dayData
              .where(isTrainingDay)
              .where(
                (d) => dateOnly(d.date).isAfter(today) || !trained && dateOnly(d.date) == today,
              )
              .sortedBy((d) => dateOnly(d.date))
              .firstOrNull;
    }
    final done = {
      for (final s in closed)
        if (s.routineId == routineId && routine.getIteration(date: s.localDayIn(zone)) == iteration)
          s.dayId,
    };
    return [
      for (final d in days.values.sortedBy<num>((d) => d.day!.order))
        if (next != null && d.day!.id == next.day!.id)
          (data: next, isNext: true, done: next.iteration == iteration && done.contains(d.day!.id))
        else
          (data: d, isNext: false, done: done.contains(d.day!.id)),
    ];
  }
}

/// "hoje", "sex": only for a day still to come.
Widget? _when(BuildContext context, DayData day, DateTime today) {
  final date = dateOnly(day.date);
  if (date.isBefore(today)) {
    return null;
  }
  final c = FreyaColors.of(context);
  final isToday = date == today;
  return Text(
    freyaDayFrom(context, date, today),
    semanticsLabel: freyaDayFrom(context, date, today, spoken: true),
    style: Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: isToday ? c.label : c.secondaryLabel,
      fontWeight: isToday ? FontWeight.w700 : null,
    ),
  );
}

class _DayCard extends StatelessWidget {
  const _DayCard(
    this.routine,
    this.day, {
    required this.today,
    required this.isNext,
    required this.done,
  });

  final Routine routine;
  final DayData day;
  final DateTime today;
  final bool isNext;

  /// Trained in this iteration.
  final bool done;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final info = day.day!;
    final sets = freyaDaySize(routine, day).sets;
    void begin() => unawaited(
      Navigator.of(context).pushNamed(
        GymModeScreen.routeName,
        arguments: FreyaBeginWorkout(routine.id!, info.id!, day.iteration),
      ),
    );
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      info.nameWithType,
                      style: text.headlineSmall,
                      textScaler: freyaTitleScaler(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 18,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FreyaFact('$sets', sets: true, label: t.sets(sets)),
                      ?_when(context, day, today),
                      if (done)
                        Semantics(
                          label: t.doneMark,
                          child: const FreyaDayMark(DayStatus.trained),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (!isNext) ...[
              const SizedBox(width: 12),
              FreyaSquareButton(
                icon: Icons.play_arrow_rounded,
                tooltip: t.startNamed(info.name),
                onPressed: begin,
              ),
            ],
          ],
        ),
        if (info.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(info.description, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
        ],
        if (isNext) ...[
          const SizedBox(height: 14),
          FreyaPrimaryButton(
            icon: Icons.play_arrow_rounded,
            iconOnly: true,
            label: t.startNamed(info.name),
            onPressed: begin,
          ),
        ],
        const SizedBox(height: 10),
        for (final slot in day.slots.where(
          (s) => s.setConfigs.isNotEmpty || s.comment.isNotEmpty,
        )) ...[
          Divider(height: 1, thickness: 1, color: c.separator),
          _Slot(slot),
        ],
      ],
    );
  }
}

/// One exercise, or the ones of a superset together.
class _Slot extends StatelessWidget {
  const _Slot(this.slot);

  final SlotData slot;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: FreyaColors.of(context).secondaryLabel,
    );
    // An exercise planned in several ways has a line for each
    final exercises = slot.setConfigs.groupListsBy((s) => s.exercise);
    final heading = [
      if (slot.isSuperset) FreyaTexts.of(context).superset,
      if (slot.comment.isNotEmpty) slot.comment,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (heading.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(heading, style: style),
          ),
        for (final MapEntry(key: exercise, value: configs) in exercises.entries)
          _ExerciseRow(exercise, configs),
      ],
    );
  }
}

class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow(this.exercise, this.configs);

  final Exercise exercise;
  final List<SetConfigData> configs;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    child: InkWell(
      onTap: () => unawaited(
        Navigator.of(context).pushNamed(ExerciseDetailScreen.routeName, arguments: exercise),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    exercise.getTranslation(Localizations.localeOf(context).languageCode).name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final s in configs)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: freyaPlanLine(context, s, freyaSetCount(s), whole: true),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FreyaIcon(
              Icons.chevron_right_rounded,
              color: FreyaColors.of(context).secondaryLabel,
              size: 22,
              max: 1.3,
            ),
          ],
        ),
      ),
    ),
  );
}

/// "4", "4–5" when the plan allows more.
String freyaSetCount(SetConfigData s) {
  final sets = (s.nrOfSets ?? 1).toInt();
  final most = (s.maxNrOfSets ?? 0).toInt();
  return most > sets ? '$sets–$most' : '$sets';
}

class _RestCard extends StatelessWidget {
  const _RestCard(this.day, {required this.today});

  final DayData day;
  final DateTime today;

  @override
  Widget build(BuildContext context) => FreyaDashCard(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    children: [
      MergeSemantics(
        child: Wrap(
          spacing: 18,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FreyaFact(
              FreyaTexts.of(context).restDay,
              icon: Icons.bedtime_outlined,
              size: 20,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ?_when(context, day, today),
          ],
        ),
      ),
    ],
  );
}
