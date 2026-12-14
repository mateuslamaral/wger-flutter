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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/shared/training_days.dart';

// Pure date math (freya-reminders-PLAN.md §7.1, §8.4). All dates are date-only DateTime.utc(y, m, d).

DateTime dateOnly(DateTime d) => DateTime.utc(d.year, d.month, d.day);

DateTime addDays(DateTime day, int n) => DateTime.utc(day.year, day.month, day.day + n);

/// The freyaWeekStartsOn (Monday) on or before day.
DateTime weekStartOf(DateTime day) {
  final d = dateOnly(day);
  return addDays(d, -((d.weekday - freyaWeekStartsOn) % DateTime.daysPerWeek));
}

int _byStartThenCreatedDesc(Routine a, Routine b) {
  final s = dateOnly(b.start).compareTo(dateOnly(a.start));
  return s != 0 ? s : b.created.compareTo(a.created);
}

/// Non-template routine covering day; the latest start (then the latest created) wins, as upstream orders them.
Routine? activeRoutineOn(Iterable<Routine> routines, DateTime day) {
  final d = dateOnly(day);
  final candidates =
      routines
          .where(
            (r) => !r.isTemplate && !dateOnly(r.start).isAfter(d) && !d.isAfter(dateOnly(r.end)),
          )
          .toList()
        ..sort(_byStartThenCreatedDesc);
  return candidates.firstOrNull;
}

/// Another non-template routine that starts after the active one (the next program already exists).
bool hasLaterRoutine(Iterable<Routine> routines, Routine active) => routines.any(
  (r) => !r.isTemplate && r.id != active.id && dateOnly(r.start).isAfter(dateOnly(active.start)),
);

/// Non-template routines as date-only spans (the shape expectedTrainingDays takes).
List<({DateTime start, DateTime end})> routineSpans(Iterable<Routine> routines) => [
  for (final r in routines)
    if (!r.isTemplate) (start: dateOnly(r.start), end: dateOnly(r.end)),
];

bool isExpectedTrainingDay(
  DateTime day,
  Set<int> weekdays,
  List<({DateTime start, DateTime end})> spans,
) {
  final d = dateOnly(day);
  return weekdays.contains(d.weekday) &&
      spans.any((s) => !dateOnly(s.start).isAfter(d) && !d.isAfter(dateOnly(s.end)));
}

/// Sessions per day, cut in the owner's zone like the dashboard calendar and the server's local_day (a session
/// over midnight counts for its start day; null zone → device zone).
Map<DateTime, int> sessionsPerDayOf(Iterable<WorkoutSession> sessions, String? ownerZone) {
  final out = <DateTime, int>{};
  for (final s in sessions) {
    final d = dateOnly(s.localDayIn(ownerZone));
    out[d] = (out[d] ?? 0) + 1;
  }
  return out;
}

enum DayStatus { trained, extra, missed, today, planned, none }

@immutable
class DayReport {
  const DayReport({
    required this.day,
    required this.status,
    required this.expected,
    required this.sessions,
  });

  final DateTime day;
  final DayStatus status;
  final bool expected;
  final int sessions;
}

@immutable
class WeekReport {
  const WeekReport({
    required this.weekStart,
    required this.days,
    required this.missedLogicOn,
    required this.anyProgram,
    required this.expected,
    required this.trainingDaysSet,
  });

  final DateTime weekStart;

  /// 7 days, Monday first.
  final List<DayReport> days;
  final bool missedLogicOn;
  final bool anyProgram;

  /// expectedTrainingDays(...) when missedLogicOn, else 0.
  final int expected;

  /// The user has chosen training days (missedLogicOn can still be false: a week that ended before `since`).
  final bool trainingDaysSet;

  int get trained => days.where((d) => d.status == DayStatus.trained).length;

  int get missed => days.where((d) => d.status == DayStatus.missed).length;

  int get sessions => days.fold(0, (sum, d) => sum + d.sessions);
}

/// Missed days are judged against the training weekdays only from the day `since` on (the day of the last change):
/// earlier days of that week never count as expected or missed.
WeekReport buildWeekReport({
  required DateTime weekStart,
  required DateTime today,
  required TrainingDays trainingDays,
  required Iterable<Routine> routines,
  required Map<DateTime, int> sessionsPerDay,
}) {
  final ws = dateOnly(weekStart);
  if (ws.weekday != freyaWeekStartsOn) {
    throw ArgumentError.value(weekStart, 'weekStart', 'must be a Monday (freyaWeekStartsOn)');
  }
  final t = dateOnly(today);
  final spans = routineSpans(routines);
  final since = trainingDays.since;
  final from = since == null ? null : dateOnly(since);
  final logicOn = !trainingDays.isEmpty && from != null && !addDays(ws, 6).isBefore(from);
  final days = <DayReport>[];
  for (var i = 0; i < DateTime.daysPerWeek; i++) {
    final d = addDays(ws, i);
    final n = sessionsPerDay[d] ?? 0;
    final expected =
        logicOn && !d.isBefore(from) && isExpectedTrainingDay(d, trainingDays.weekdays, spans);
    final DayStatus status;
    if (n > 0) {
      status = expected ? DayStatus.trained : DayStatus.extra;
    } else if (d.isAfter(t)) {
      status = expected ? DayStatus.planned : DayStatus.none;
    } else if (d == t) {
      status = expected ? DayStatus.today : DayStatus.none;
    } else {
      status = expected ? DayStatus.missed : DayStatus.none;
    }
    days.add(DayReport(day: d, status: status, expected: expected, sessions: n));
  }
  final expectedCount = logicOn
      ? expectedTrainingDays(
          weekStart: ws,
          weekdays: trainingDays.weekdays,
          routines: spans,
          since: from,
        )
      : 0;
  assert(
    expectedCount == days.where((d) => d.expected).length,
    'summary and expectedTrainingDays disagree',
  );
  return WeekReport(
    weekStart: ws,
    days: days,
    missedLogicOn: logicOn,
    anyProgram: days.any((d) => spans.any((s) => !s.start.isAfter(d.day) && !d.day.isAfter(s.end))),
    expected: expectedCount,
    trainingDaysSet: !trainingDays.isEmpty,
  );
}
