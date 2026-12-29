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

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today.dart';

import '../../reminders/helpers.dart' hide routine;
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);

  FreyaToday at({
    List<WorkoutSession> sessions = const [],
    Routine? routine,
    DateTime? now,
    DateTime? today,
  }) => freyaTodayOf(
    routine: routine ?? dashRoutine(),
    sessions: sessions,
    gym: GymModeState(),
    now: now ?? dashNow,
    today: today ?? dashToday,
    zone: zone,
  );

  test("today's planned workout, with how long it took last time", () {
    final t = at(sessions: dashSessions) as FreyaTodayPlanned;
    expect(t.data.day!.id, peito.id);
    // The newest one of this day, not of the routine.
    expect(t.last, const Duration(minutes: 52));
    expect(t.next!.day!.id, pernas.id);
  });

  test('a time that runs backwards is not shown', () {
    final s = dashSession(-7, peito, minutes: -5);
    expect((at(sessions: [s]) as FreyaTodayPlanned).last, isNull);
  });

  test('exercises and sets are what gym mode has', () {
    final r = dashRoutine();
    expect(freyaDaySize(r, r.dayData[1]), (exercises: 4, sets: 18));
  });

  test('done once the workout has an end', () {
    final t = at(sessions: [dashSession(0, peito), ...dashSessions]) as FreyaTodayDone;
    expect((t.name, t.sets, t.duration), ('Peito e tríceps', 18, const Duration(minutes: 52)));
    expect(t.next!.day!.id, pernas.id);
  });

  test('done with another workout than the planned one', () {
    expect((at(sessions: [dashSession(0, pernas)]) as FreyaTodayDone).name, 'Pernas');
  });

  test('done outside the routine: no name', () {
    expect((at(sessions: [dashSession(0, null)]) as FreyaTodayDone).name, isNull);
  });

  test('a workout without an end is open, not done', () {
    final t = at(sessions: [dashSession(0, peito, sets: 7, open: true)]) as FreyaTodayOpen;
    expect((t.day.id, t.iteration, t.done, t.total), (peito.id, 1, 7, 18));
  });

  test('more sets than planned never read "20 de 18"', () {
    final t = at(sessions: [dashSession(0, peito, sets: 20, open: true)]) as FreyaTodayOpen;
    expect((t.done, t.total), (20, 20));
  });

  test('open for up to five hours, then it counts as done', () {
    final s = dashSession(0, peito, sets: 7, open: true);
    final limit = s.datetimeStart.add(const Duration(hours: 5));
    expect(at(sessions: [s], now: limit), isA<FreyaTodayOpen>());
    final late = at(sessions: [s], now: limit.add(const Duration(seconds: 1)));
    expect((late as FreyaTodayDone).duration, isNull);
  });

  test('an open workout begun before midnight is still open', () {
    // 23:30 in São Paulo, now 00:30.
    final s = dashSession(-1, costas, sets: 3, open: true).copyWith(
      datetimeStart: DateTime.utc(2026, 12, 29, 2, 30),
    );
    final t = at(sessions: [s], now: DateTime.utc(2026, 12, 29, 3, 30));
    expect((t as FreyaTodayOpen).day.id, costas.id);
  });

  test('a session without a set is not an open workout', () {
    expect(at(sessions: [dashSession(0, peito, sets: 0, open: true)]), isA<FreyaTodayDone>());
  });

  test("the day is the owner's, not UTC's", () {
    // 22:00 on the 28th in São Paulo is the 29th in UTC.
    final s = dashSession(0, costas).copyWith(
      datetimeStart: DateTime.utc(2026, 12, 29, 1),
      datetimeEnd: DateTime.utc(2026, 12, 29, 2),
    );
    expect(at(sessions: [s]), isA<FreyaTodayPlanned>());
  });

  test('a rest day, and a day the routine leaves out', () {
    final rest = at(routine: dashRoutine(todayDay: descanso)) as FreyaTodayRest;
    expect((rest.planned, rest.next!.day!.id), (true, pernas.id));
    expect((at(routine: dashRoutine(today: false)) as FreyaTodayRest).planned, isFalse);
  });

  test('after the last planned day there is no next one', () {
    final t = at(today: dashDay(20)) as FreyaTodayRest;
    expect((t.planned, t.next), (false, null));
  });
}
