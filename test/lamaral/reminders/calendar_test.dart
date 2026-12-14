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

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/lamaral/reminders/reminders.dart';
import 'package:wger/lamaral/shared/training_days.dart';

import 'helpers.dart';

final mon = DateTime.utc(2026, 12, 14);

WeekReport report({
  Set<int> days = const {},
  DateTime? since,
  DateTime? today,
  DateTime? weekStart,
  List<Routine>? routines,
  Map<DateTime, int> sessions = const {},
}) => buildWeekReport(
  weekStart: weekStart ?? mon,
  today: today ?? addDays(mon, 3),
  trainingDays: TrainingDays(weekdays: days, since: days.isEmpty ? null : (since ?? mon)),
  routines: routines ?? [routine(1, addDays(mon, -30), addDays(mon, 60))],
  sessionsPerDay: sessions,
);

void main() {
  test('W1 logic off', () {
    final r = report(sessions: {addDays(mon, 1): 1});
    expect(r.missedLogicOn, isFalse);
    expect(r.days[1].status, DayStatus.extra);
    expect(r.missed, 0);
    expect(r.expected, 0);
  });

  test('W2 mon wed fri', () {
    final r = report(days: {1, 3, 5}, sessions: {mon: 1});
    expect(r.days.map((d) => d.status).toList(), [
      DayStatus.trained,
      DayStatus.none,
      DayStatus.missed,
      DayStatus.none,
      DayStatus.planned,
      DayStatus.none,
      DayStatus.none,
    ]);
    expect((r.expected, r.trained, r.missed), (3, 1, 1));
  });

  test('W3 since boundary', () {
    final r = report(days: {1, 3, 5}, weekStart: addDays(mon, -7));
    expect(r.missedLogicOn, isFalse);
    expect(r.expected, 0);
    expect(r.missed, 0);
  });

  test('W10 since mid-week: earlier days never missed (F7)', () {
    // days set on Wednesday; today Friday; Monday had no session
    final wed = addDays(mon, 2);
    final r = report(days: {1, 3, 5}, since: wed, today: addDays(mon, 4));
    expect(r.missedLogicOn, isTrue);
    expect(r.days[0].expected, isFalse);
    expect(r.days[0].status, DayStatus.none);
    expect(r.days[2].status, DayStatus.missed);
    expect(r.days[4].status, DayStatus.today);
    expect((r.expected, r.missed), (2, 1));
    expect(
      r.expected,
      expectedTrainingDays(
        weekStart: mon,
        weekdays: {1, 3, 5},
        routines: [(start: addDays(mon, -30), end: addDays(mon, 60))],
        since: wed,
      ),
    );
    // the week that ended before since: off, but days are set
    final prev = report(days: {1, 3, 5}, since: wed, weekStart: addDays(mon, -7));
    expect((prev.missedLogicOn, prev.trainingDaysSet), (false, true));
    expect(report().trainingDaysSet, isFalse);
  });

  test('W4 routine coverage', () {
    final r = report(days: {1, 3, 5}, routines: [routine(1, addDays(mon, -30), addDays(mon, 1))]);
    expect(r.days[2].expected, isFalse);
    expect(r.days[4].expected, isFalse);
    expect(r.expected, 1);
  });

  test('W5 extra does not offset', () {
    final r = report(days: {1, 3, 5}, sessions: {mon: 1, addDays(mon, 1): 1});
    expect(r.days[1].status, DayStatus.extra);
    expect(r.days[2].status, DayStatus.missed);
  });

  test('W6 today pending', () {
    final r = report(days: {1, 3, 5}, today: addDays(mon, 2), sessions: {mon: 1});
    expect(r.days[2].status, DayStatus.today);
    expect(r.missed, 0);
  });

  test('W7 two sessions one day', () {
    final r = report(days: {1}, sessions: {mon: 2});
    expect(r.days[0].status, DayStatus.trained);
    expect(r.sessions, 2);
  });

  test('W8 active routine order', () {
    final routines = [
      routine(1, addDays(mon, -60), addDays(mon, 30)),
      routine(2, addDays(mon, -10), addDays(mon, 30), created: DateTime.utc(2026, 1)),
      routine(3, addDays(mon, -10), addDays(mon, 30), created: DateTime.utc(2026, 6)),
      routine(4, addDays(mon, -5), addDays(mon, 30), template: true),
      routine(5, addDays(mon, 7), addDays(mon, 30)),
    ];
    expect(activeRoutineOn(routines, mon)?.id, 3);
  });

  test('W9 week starts monday', () {
    for (var i = 0; i < 14; i++) {
      final d = addDays(DateTime.utc(2027, 3, 22), i);
      final ws = weekStartOf(d);
      expect(ws.weekday, DateTime.monday);
      expect(ws.isAfter(d), isFalse);
      expect(d.difference(ws).inDays, lessThan(7));
    }
    expect(freyaWeekStartsOn, DateTime.monday);
    expect(weekStartOf(DateTime.utc(2026, 12, 20)), mon);
  });
}
