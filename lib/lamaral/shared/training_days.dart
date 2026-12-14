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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

final _logger = Logger('Freya.trainingDays');

/// Weeks start on Monday for every Freya surface (weekly summary, widget "N/M").
const int freyaWeekStartsOn = DateTime.monday;

/// ISO weekdays (DateTime.monday … DateTime.sunday) the user trains on; null = not set, or reminders off.
/// Set only by the reminders module's start (via ref.listen) through `set`. Anyone may read it.
class FreyaTrainingWeekdays extends Notifier<Set<int>?> {
  @override
  Set<int>? build() => null;

  /// Null clears. Values outside 1..7 throw ArgumentError (state unchanged). Stored unmodifiable.
  void set(Set<int>? weekdays) {
    if (weekdays == null) {
      state = null;
      return;
    }
    _checkWeekdays(weekdays);
    state = Set<int>.unmodifiable(weekdays);
  }
}

final freyaTrainingWeekdaysProvider = NotifierProvider<FreyaTrainingWeekdays, Set<int>?>(
  FreyaTrainingWeekdays.new,
);

/// The day (date-only) the training weekdays last changed — reminders' TrainingDays.since; null = unset or reminders
/// off. Published together with freyaTrainingWeekdaysProvider by the reminders module's start. Every surface that
/// shows "N/M" passes it to expectedTrainingDays as `since` (weekly summary, widget), so they agree.
class FreyaTrainingDaysSince extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  /// Stored as a date-only UTC midnight.
  // ignore: use_setters_to_change_properties
  void set(DateTime? since) =>
      state = since == null ? null : DateTime.utc(since.year, since.month, since.day);
}

final freyaTrainingDaysSinceProvider = NotifierProvider<FreyaTrainingDaysSince, DateTime?>(
  FreyaTrainingDaysSince.new,
);

void _checkWeekdays(Set<int> weekdays) {
  for (final w in weekdays) {
    if (w < DateTime.monday || w > DateTime.sunday) {
      throw ArgumentError.value(w, 'weekdays', 'must be 1..7 (DateTime.monday … DateTime.sunday)');
    }
  }
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// How many training days the week starting at weekStart should hold: the dates d in
/// [weekStart, weekStart + 7 days) with d.weekday in weekdays that lie inside at least one routine's
/// start..end (dates only, both ends inclusive; a date covered by two routines counts once).
/// Dates before since (if given) don't count, e.g. the week in which the user first set training days.
int expectedTrainingDays({
  required DateTime weekStart,
  required Set<int> weekdays,
  required List<({DateTime start, DateTime end})> routines,
  DateTime? since,
}) {
  if (weekStart.weekday != freyaWeekStartsOn) {
    throw ArgumentError.value(weekStart, 'weekStart', 'must be a Monday (freyaWeekStartsOn)');
  }
  _checkWeekdays(weekdays);
  if (weekdays.isEmpty || routines.isEmpty) {
    return 0;
  }
  final spans = <({DateTime start, DateTime end})>[];
  for (final r in routines) {
    final start = _dateOnly(r.start);
    final end = _dateOnly(r.end);
    if (end.isBefore(start)) {
      _logger.fine('routine span ignored: end before start');
      continue;
    }
    spans.add((start: start, end: end));
  }
  final from = since == null ? null : _dateOnly(since);
  var count = 0;
  for (var i = 0; i < DateTime.daysPerWeek; i++) {
    // Calendar stepping (not Duration(days: i)), so DST changes can't shift the date.
    final day = DateTime(weekStart.year, weekStart.month, weekStart.day + i);
    if (!weekdays.contains(day.weekday)) {
      continue;
    }
    if (from != null && day.isBefore(from)) {
      continue;
    }
    if (spans.any((s) => !day.isBefore(s.start) && !day.isAfter(s.end))) {
      count++;
    }
  }
  return count;
}
