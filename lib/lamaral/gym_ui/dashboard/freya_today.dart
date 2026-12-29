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

import 'dart:math';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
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

/// A workout is running, on whichever day of whichever routine it was begun.
class FreyaTodayOpen extends FreyaToday {
  const FreyaTodayOpen({
    required this.name,
    required this.done,
    required this.start,
    this.total,
    this.open,
    this.resumes = false,
    super.next,
  });

  final String? name;
  final int done;

  /// Null when the workout's plan isn't known here.
  final int? total;
  final DateTime start;

  /// Where gym mode opens it; null when its routine or day is gone or not loaded.
  final ({int routineId, int dayId, int iteration})? open;

  /// Gym mode has its progress and goes on where it was left. False for one begun elsewhere (the Watch, the web) or
  /// left without an end: gym mode would show its sets as not done.
  final bool resumes;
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

/// The routine of [today], as the reminders pick it: the newest one starts later when the next program already exists.
Routine? freyaRoutineOf(List<Routine> routines, DateTime today) =>
    activeRoutineOn(routines, today) ?? routines.firstOrNull;

/// A session the first set created and nothing has ended yet, the end page ([ended]) included. After
/// [sessionMaxDuration] it is just one without an end.
bool freyaIsOpen(WorkoutSession s, DateTime now, Set<String> ended) =>
    s.datetimeEnd == null &&
    !ended.contains(s.id) &&
    s.logs.isNotEmpty &&
    now.difference(s.datetimeStart) <= sessionMaxDuration;

/// [routine] is today's, one of [routines]; [stored] is gym mode's progress from before a restart. [today] is date-only
/// UTC, in the owner's [zone] like the server's days and the calendar.
FreyaToday freyaTodayOf({
  required Routine routine,
  required List<Routine> routines,
  required List<WorkoutSession> sessions,
  required GymModeState gym,
  required WorkoutProgress? stored,
  required Set<String> ended,
  required DateTime now,
  required DateTime today,
  required String? zone,
}) {
  final days = routine.dayData.sortedBy((d) => dateOnly(d.date));
  final next = days.firstWhereOrNull((d) => dateOnly(d.date).isAfter(today) && isTrainingDay(d));
  final all = {routine, ...routines};
  // Only in a routine that is still there and still has the day.
  (Routine, DayData)? plan(int? dayId, int? iteration, {int? routineId}) {
    for (final r in all.where((r) => routineId == null || r.id == routineId)) {
      final data = r.dayDataGym.firstWhereOrNull(
        (d) => d.iteration == iteration && d.day?.id == dayId && isTrainingDay(d),
      );
      if (r.id != null && data != null) {
        return (r, data);
      }
    }
    return null;
  }

  final newestFirst = sessions.sorted((a, b) => b.datetimeStart.compareTo(a.datetimeStart));
  // Gym mode logs into the workout already open for that day: sets from the Watch or the web count too.
  FreyaTodayOpen going(Routine r, DayData data, int done, int total, DateTime start) {
    final into = newestFirst.firstWhereOrNull(
      (s) => s.routineId == r.id && s.dayId == data.day!.id && freyaIsOpen(s, now, ended),
    );
    final all = max(done, into?.logs.length ?? 0);
    return FreyaTodayOpen(
      name: data.day!.nameWithType,
      done: all,
      total: max(all, total),
      start: into != null && into.datetimeStart.isBefore(start) ? into.datetimeStart : start,
      open: (routineId: r.id!, dayId: data.day!.id!, iteration: data.iteration),
      resumes: true,
      next: next,
    );
  }

  // Gym mode has it, in memory or stored: it goes on where it was left.
  if (gym.isInitialized && !gym.validUntil.isBefore(now)) {
    final sets = gym.pages.expand((p) => p.slotPages).where((p) => p.type == SlotPageType.log);
    final done = sets.where((s) => gym.progressOf(s.key).done).length;
    final found = plan(gym.dayId, gym.iteration, routineId: gym.routine.id);
    if (done > 0 && found != null) {
      return going(found.$1, found.$2, done, sets.length, gym.workoutStart);
    }
  }
  if (stored != null && !stored.validUntil.isBefore(now)) {
    final done = stored.pages.values.where((p) => p.done).length;
    final found = plan(stored.dayId, stored.iteration);
    if (done > 0 && found != null) {
      final total = freyaDaySize(found.$1, found.$2).sets;
      return going(found.$1, found.$2, done, total, stored.workoutStart);
    }
  }

  final open = newestFirst.firstWhereOrNull((s) => freyaIsOpen(s, now, ended));
  if (open != null) {
    final own = all.firstWhereOrNull((r) => r.id != null && r.id == open.routineId);
    final iteration = own?.getIteration(date: open.localDayIn(zone)) ?? 1;
    final found = own == null ? null : plan(open.dayId, iteration, routineId: own.id);
    return FreyaTodayOpen(
      name: freyaSessionDayName(open, all),
      done: open.logs.length,
      total: found == null ? null : max(open.logs.length, freyaDaySize(own!, found.$2).sets),
      start: open.datetimeStart,
      open: found == null ? null : (routineId: own!.id!, dayId: open.dayId!, iteration: iteration),
      next: next,
    );
  }

  final done = newestFirst.firstWhereOrNull((s) => dateOnly(s.localDayIn(zone)) == today);
  if (done != null) {
    return FreyaTodayDone(
      name: freyaSessionDayName(done, all),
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
