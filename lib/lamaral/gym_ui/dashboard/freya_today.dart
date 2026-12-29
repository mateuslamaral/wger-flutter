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

// What the Dashboard's first card says: which workout today is, or how it stands. Plain data, no widgets.

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/lamaral/reminders/calendar.dart';

/// Today as the first card shows it.
@immutable
sealed class FreyaToday {
  const FreyaToday({this.next});

  /// The next planned workout after today.
  final DayData? next;
}

/// A workout is planned and not begun.
class FreyaTodayPlanned extends FreyaToday {
  const FreyaTodayPlanned(this.data, {required this.last, super.next});

  final DayData data;

  /// How long this day's last finished workout took.
  final Duration? last;
}

/// A workout is running, on whichever day of the routine it was begun.
class FreyaTodayOpen extends FreyaToday {
  const FreyaTodayOpen({
    required this.routineId,
    required this.day,
    required this.iteration,
    required this.done,
    required this.total,
    required this.start,
    super.next,
  });

  final int routineId;
  final Day day;
  final int iteration;
  final int done;
  final int total;
  final DateTime start;
}

/// Trained today; [name] is null for a workout outside the routine.
class FreyaTodayDone extends FreyaToday {
  const FreyaTodayDone({
    required this.name,
    required this.sets,
    required this.duration,
    super.next,
  });

  final String? name;
  final int sets;
  final Duration? duration;
}

/// Nothing to train today: a rest day of the routine ([planned]), or a day it doesn't cover.
class FreyaTodayRest extends FreyaToday {
  const FreyaTodayRest({required this.planned, super.next});

  final bool planned;
}

bool isTrainingDay(DayData d) => d.day?.id != null && !d.day!.isRest;

/// The exercises and sets gym mode has for [data] (dayDataGym lists every set on its own).
({int exercises, int sets}) freyaDaySize(Routine routine, DayData data) {
  final gym = routine.dayDataGym.firstWhereOrNull(
    (d) => d.iteration == data.iteration && d.day?.id == data.day?.id,
  );
  final configs = (gym ?? data).slots.expand((s) => s.setConfigs);
  return (exercises: configs.map((c) => c.exerciseId).toSet().length, sets: configs.length);
}

/// [today] is date-only UTC, in the owner's [zone] like the server's days and the calendar.
FreyaToday freyaTodayOf({
  required Routine routine,
  required List<WorkoutSession> sessions,
  required GymModeState gym,
  required DateTime now,
  required DateTime today,
  required String? zone,
}) {
  final days = routine.dayData.sortedBy((d) => dateOnly(d.date));
  final next = days.firstWhereOrNull((d) => dateOnly(d.date).isAfter(today) && isTrainingDay(d));

  // Running in this app.
  if (gym.isInitialized && gym.routine.id != null && !gym.validUntil.isBefore(now)) {
    final sets = gym.pages.expand((p) => p.slotPages).where((p) => p.type == SlotPageType.log);
    final done = sets.where((s) => gym.progressOf(s.key).done).length;
    final day = gym.routine.dayDataGym
        .firstWhereOrNull((d) => d.iteration == gym.iteration && d.day?.id == gym.dayId)
        ?.day;
    if (done > 0 && day != null) {
      return FreyaTodayOpen(
        routineId: gym.routine.id!,
        day: day,
        iteration: gym.iteration,
        done: done,
        total: sets.length,
        start: gym.workoutStart,
        next: next,
      );
    }
  }

  // The first set creates the session, only the end page gives it an end: one without is a workout iOS closed the app
  // on. Gym mode restores it, so it must not count as done.
  final newestFirst = sessions.sorted((a, b) => b.datetimeStart.compareTo(a.datetimeStart));
  bool isOpen(WorkoutSession s) =>
      s.datetimeEnd == null &&
      s.logs.isNotEmpty &&
      now.difference(s.datetimeStart) <= sessionMaxDuration;
  final open = newestFirst.firstWhereOrNull((s) => isOpen(s) && s.routineId == routine.id);
  if (open != null) {
    final iteration = routine.getIteration(date: open.localDayIn(zone)) ?? 1;
    final data = routine.dayDataGym.firstWhereOrNull(
      (d) => d.iteration == iteration && d.day?.id == open.dayId && isTrainingDay(d),
    );
    if (data != null) {
      final total = freyaDaySize(routine, data).sets;
      return FreyaTodayOpen(
        routineId: routine.id!,
        day: data.day!,
        iteration: iteration,
        done: open.logs.length,
        total: open.logs.length > total ? open.logs.length : total,
        start: open.datetimeStart,
        next: next,
      );
    }
  }

  final done = newestFirst.firstWhereOrNull((s) => dateOnly(s.localDayIn(zone)) == today);
  if (done != null) {
    return FreyaTodayDone(
      name: freyaSessionDayName(done, [routine]),
      sets: done.logs.length,
      duration: freyaDurationOf(done),
      next: next,
    );
  }

  final data = days.where((d) => dateOnly(d.date) == today).toList();
  final planned = data.firstWhereOrNull(isTrainingDay);
  if (planned == null) {
    return FreyaTodayRest(planned: data.any((d) => d.day != null), next: next);
  }
  return FreyaTodayPlanned(
    planned,
    last: newestFirst
        .where((s) => s.dayId == planned.day!.id)
        .map(freyaDurationOf)
        .nonNulls
        .firstOrNull,
    next: next,
  );
}

/// Null while the session is open, or when its times are the wrong way round.
Duration? freyaDurationOf(WorkoutSession s) {
  final d = s.duration;
  return d == null || d.isNegative ? null : d;
}

String? freyaSessionDayName(WorkoutSession s, Iterable<Routine> routines) => s.dayId == null
    ? null
    : routines
          .expand((r) => r.days.followedBy(r.dayData.map((d) => d.day).nonNulls))
          .firstWhereOrNull((d) => d.id == s.dayId)
          ?.name;
