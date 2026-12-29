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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today.dart';

import '../../../features/routines/widgets/gym_mode/start_page_test.mocks.dart';
import '../../reminders/helpers.dart' hide routine;
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);

  FreyaToday at({
    List<WorkoutSession> sessions = const [],
    Routine? routine,
    List<Routine> others = const [],
    GymModeState? gym,
    WorkoutProgress? stored,
    Set<String> ended = const {},
    DateTime? now,
    DateTime? today,
  }) => freyaTodayOf(
    routine: routine ?? dashRoutine(),
    sessions: sessions,
    routines: others,
    gym: gym ?? GymModeState(),
    stored: stored,
    ended: ended,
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
    expect((t.name, t.done, t.total), ('Peito e tríceps', 7, 18));
    expect(t.open, (routineId: 1, dayId: peito.id, iteration: 1));
    // Gym mode has none of it: it must not promise to go on.
    expect(t.resumes, isFalse);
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
    expect((t as FreyaTodayOpen).open!.dayId, costas.id);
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

  test("open in another routine, or on a day that's gone: open, never done", () {
    final other = dashSession(0, peito, sets: 3, open: true).copyWith(routineId: 9);
    final t = at(sessions: [other]) as FreyaTodayOpen;
    expect((t.done, t.total, t.open), (3, null, null));
    final noDay = at(sessions: [dashSession(0, null, sets: 3, open: true)]) as FreyaTodayOpen;
    expect((noDay.name, noDay.total, noDay.open), (null, null, null));
  });

  test('open wins over one already done today', () {
    final t = at(
      sessions: [
        dashSession(0, costas, hourUtc: 9),
        dashSession(0, peito, sets: 2, open: true),
      ],
    );
    expect((t as FreyaTodayOpen).done, 2);
  });

  test('the iteration is of the day the workout began', () {
    // Begun on the 29th; its routine's second round starts the next day.
    final r = dashRoutine();
    r.dayData = [
      ...r.dayData.take(2),
      for (final d in r.dayData.skip(2))
        DayData(iteration: 2, date: d.date, label: '', day: d.day, slots: d.slots),
    ];
    final s = dashSession(0, peito, sets: 2, open: true).copyWith(
      datetimeStart: DateTime.utc(2026, 12, 30, 2, 30), // 23:30 on the 29th
    );
    final t = at(
      routine: r,
      sessions: [s],
      now: DateTime.utc(2026, 12, 30, 3, 30),
      today: dashDay(1),
    );
    expect((t as FreyaTodayOpen).open!.iteration, 1);
  });

  group("gym mode's own progress", () {
    GymModeState inMemory(Routine r, {int done = 2, DateTime? validUntil}) {
      final container = ProviderContainer.test(
        overrides: [
          workoutNotificationServiceProvider.overrideWithValue(MockWorkoutNotificationService()),
        ],
      );
      final gym = container.read(gymStateProvider.notifier)..initData(r, peito.id!, 1);
      final sets = container
          .read(gymStateProvider)
          .pages
          .expand((p) => p.slotPages)
          .where((p) => p.type == SlotPageType.log)
          .toList();
      for (final s in sets.take(done)) {
        gym.markSlotPageAsDone(s.key, isDone: true);
      }
      return container
          .read(gymStateProvider)
          .copyWith(
            validUntil: validUntil ?? dashNow.add(const Duration(hours: 1)),
            workoutStart: dashNow.subtract(const Duration(minutes: 9)),
          );
    }

    WorkoutProgress saved({int done = 3, int? dayId, DateTime? validUntil}) => WorkoutProgress(
      dayId: dayId ?? peito.id!,
      iteration: 1,
      currentPageKey: 'start',
      workoutStart: dashNow.subtract(const Duration(minutes: 5)),
      validUntil: validUntil ?? dashNow.add(const Duration(hours: 1)),
      pages: {
        for (var i = 0; i < done; i++) '$i': const StoredPageProgress(done: true),
        'timer': const StoredPageProgress(),
      },
    );

    setUp(freshPrefs);

    testWidgets('in memory: goes on, whatever the sessions say', (_) async {
      final t = at(gym: inMemory(dashRoutine()), sessions: [dashSession(0, costas)]);
      t as FreyaTodayOpen;
      expect((t.done, t.total, t.resumes), (2, 18, true));
      expect(t.open, (routineId: 1, dayId: peito.id, iteration: 1));
      expect(t.start, dashNow.subtract(const Duration(minutes: 9)));
    });

    testWidgets('sets already in the session it logs into count too', (_) async {
      final elsewhere = dashSession(0, peito, sets: 7, open: true);
      for (final t in [
        at(gym: inMemory(dashRoutine(), done: 1), sessions: [elsewhere]),
        at(stored: saved(done: 1), sessions: [elsewhere]),
      ]) {
        t as FreyaTodayOpen;
        expect((t.done, t.total, t.resumes), (7, 18, true));
        expect(t.start, elsewhere.datetimeStart);
      }
      // Not those of another day.
      final other = dashSession(0, costas, sets: 7, open: true);
      final t = at(gym: inMemory(dashRoutine(), done: 1), sessions: [other]);
      expect((t as FreyaTodayOpen).done, 1);
    });

    testWidgets('in memory but only looked at, too old, or its day deleted: not open', (_) async {
      expect(at(gym: inMemory(dashRoutine(), done: 0)), isA<FreyaTodayPlanned>());
      expect(
        at(gym: inMemory(dashRoutine(), validUntil: dashNow.subtract(const Duration(seconds: 1)))),
        isA<FreyaTodayPlanned>(),
      );
      expect(
        at(
          gym: inMemory(dashRoutine()),
          routine: dashRoutine(todayDay: descanso),
        ),
        isA<FreyaTodayRest>(),
      );
    });

    test('stored before a restart: goes on', () {
      final t = at(stored: saved(), sessions: [dashSession(0, peito, sets: 3, open: true)]);
      t as FreyaTodayOpen;
      expect((t.done, t.total, t.resumes), (3, 18, true));
    });

    test('stored but nothing done, too old, or for a day not there: not open', () {
      expect(at(stored: saved(done: 0)), isA<FreyaTodayPlanned>());
      expect(
        at(stored: saved(validUntil: dashNow.subtract(const Duration(seconds: 1)))),
        isA<FreyaTodayPlanned>(),
      );
      expect(at(stored: saved(dayId: 77)), isA<FreyaTodayPlanned>());
    });
  });

  test('the routine of today, not the next program', () {
    final now = dashRoutine();
    final later = Routine(id: 2, name: 'Depois', start: dashDay(61), end: dashDay(120));
    expect(freyaRoutineOf([later, now], dashToday)!.id, 1);
    expect(freyaRoutineOf([later], dashToday)!.id, 2);
    expect(freyaRoutineOf([], dashToday), isNull);
  });

  test('ended on the end page without an end time: done', () {
    final s = dashSession(0, peito, sets: 7, open: true);
    expect(at(sessions: [s]), isA<FreyaTodayOpen>());
    expect(at(sessions: [s], ended: {s.id!}), isA<FreyaTodayDone>());
  });
}
