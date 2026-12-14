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

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';
import 'package:wger/lamaral/shared/training_days.dart';

import 'helpers.dart';

final mon = DateTime.utc(2026, 12, 14);

/// Keeps a provider alive that called RemindersModule.start with its Ref.
final _host = Provider<int>((ref) {
  const RemindersModule().start(ref);
  return 0;
});

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  test('TD1 provider follows settings', () async {
    final c = ProviderContainer.test(
      overrides: [
        reminderSchedulerProvider.overrideWithValue(FakeReminderScheduler()),
        ownerTimeZoneProvider.overrideWithValue(null),
        remindersEngineProvider.overrideWith(
          (ref) =>
              RemindersEngine(ref, scheduler: FakeReminderScheduler(), platformSupported: false),
        ),
      ],
    );
    c.listen(_host, (_, _) {});
    await c.read(reminderSettingsProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
    await c.read(reminderSettingsProvider.notifier).setTrainingWeekdays({1, 3, 5});
    expect(c.read(freyaTrainingWeekdaysProvider), {1, 3, 5});
    await c.read(reminderSettingsProvider.notifier).setTrainingWeekdays({});
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
  });

  test('TD1b provider filled from stored days at start', () async {
    await seedSettings(
      ReminderSettings(
        trainingDays: TrainingDays(weekdays: const {2, 4}, since: mon),
      ),
    );
    final c = ProviderContainer.test(
      overrides: [
        ownerTimeZoneProvider.overrideWithValue(null),
        remindersEngineProvider.overrideWith(
          (ref) =>
              RemindersEngine(ref, scheduler: FakeReminderScheduler(), platformSupported: false),
        ),
      ],
    );
    c.listen(_host, (_, _) {});
    await c.read(reminderSettingsProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(freyaTrainingWeekdaysProvider), {2, 4});
  });

  test('TD2 provider null when off', () async {
    await seedSettings(
      ReminderSettings(
        trainingDays: TrainingDays(weekdays: const {1}, since: mon),
      ),
    );
    final c = ProviderContainer.test();
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
  });

  test('TD3 expected basic', () {
    expect(
      expectedTrainingDays(
        weekStart: mon,
        weekdays: {1, 3, 5},
        routines: [(start: addDays(mon, -7), end: addDays(mon, 30))],
      ),
      3,
    );
  });

  test('TD4 agrees with report', () {
    final rnd = Random(4);
    for (var i = 0; i < 200; i++) {
      final ws = addDays(mon, 7 * (rnd.nextInt(20) - 10));
      final weekdays = {
        for (var d = 1; d <= 7; d++)
          if (rnd.nextBool()) d,
      };
      final routines = [
        for (var r = 0; r < rnd.nextInt(3); r++)
          () {
            final s = addDays(ws, rnd.nextInt(20) - 10);
            return routine(r + 1, s, addDays(s, rnd.nextInt(15)));
          }(),
      ];
      final since = addDays(ws, rnd.nextInt(21) - 14); // any day, mid-week included (F7)
      final report = buildWeekReport(
        weekStart: ws,
        today: addDays(ws, rnd.nextInt(10)),
        trainingDays: TrainingDays(weekdays: weekdays, since: weekdays.isEmpty ? null : since),
        routines: routines,
        sessionsPerDay: const {},
      );
      final expected = weekdays.isEmpty
          ? 0
          : expectedTrainingDays(
              weekStart: ws,
              weekdays: weekdays,
              routines: routineSpans(routines),
              since: since,
            );
      expect(report.expected, expected);
      expect(report.days.where((d) => d.expected).length, expected);
    }
  });

  test('TD5 routine edges', () {
    // ends Wednesday / starts Thursday, training Mon–Sun
    final all = {1, 2, 3, 4, 5, 6, 7};
    expect(
      expectedTrainingDays(
        weekStart: mon,
        weekdays: all,
        routines: [(start: addDays(mon, -30), end: addDays(mon, 2))],
      ),
      3,
    );
    expect(
      expectedTrainingDays(
        weekStart: mon,
        weekdays: all,
        routines: [(start: addDays(mon, 3), end: addDays(mon, 30))],
      ),
      4,
    );
  });

  test('TD6 monday only', () {
    // as built by G: an ArgumentError (also in release), not a debug assert
    expect(
      () => expectedTrainingDays(weekStart: addDays(mon, 1), weekdays: {1}, routines: const []),
      throwsArgumentError,
    );
  });
}
