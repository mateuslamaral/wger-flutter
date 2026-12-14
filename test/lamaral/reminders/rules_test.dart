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

import 'helpers.dart';

final sp = zoneOf('America/Sao_Paulo');

/// Monday 2026-12-14 12:00 São Paulo (15:00Z).
final monNoon = DateTime.utc(2026, 12, 14, 15);

PlanInput input({
  DateTime? now,
  ReminderSettings settings = const ReminderSettings(),
  List<Routine> routines = const [],
  int pending = 0,
  R6Episode r6 = const R6Episode(),
}) => PlanInput(
  now: now ?? monNoon,
  zone: sp,
  settings: settings,
  routines: routines,
  pendingUploads: pending,
  r6: r6,
  texts: ReminderTexts.of(ReminderLang.ptBr),
);

PlannedReminder? r1({
  required DateTime now,
  required DateTime validUntil,
  ReminderSettings settings = const ReminderSettings(r1Enabled: true),
}) => planR1(
  now: now,
  hiddenAt: now,
  open: OpenWorkout(routineId: 7, validUntil: validUntil),
  settings: settings,
  zone: sp,
  texts: ReminderTexts.of(ReminderLang.ptBr),
);

const r5 = ReminderSettings(r5Enabled: true);
const r6 = ReminderSettings(r6Enabled: true);
const r8 = ReminderSettings(r8Enabled: true);

/// 10:00 São Paulo on [d] as UTC.
DateTime tenAm(DateTime d) => DateTime.utc(d.year, d.month, d.day, 13);

void main() {
  setUpAll(initTz);
  final today = DateTime.utc(2026, 12, 14);

  group('R1', () {
    test('R1j test delay ignored outside test mode (F5)', () {
      final until = monNoon.add(const Duration(hours: 4));
      const on = ReminderSettings(r1Enabled: true, r1Delay: R1Delay.test2, testMode: true);
      expect(
        r1(now: monNoon, validUntil: until, settings: on)!.at.toUtc(),
        monNoon.add(const Duration(minutes: 2)),
      );
      expect(
        r1(now: monNoon, validUntil: until, settings: on.copyWith(testMode: false))!.at.toUtc(),
        monNoon.add(const Duration(hours: 1)),
      );
    });

    test('R1f expired', () {
      expect(r1(now: monNoon, validUntil: monNoon.subtract(const Duration(minutes: 1))), isNull);
    });

    test('R1g clamp to validUntil', () {
      final vu = monNoon.add(const Duration(minutes: 40));
      expect(r1(now: monNoon, validUntil: vu)!.at.toUtc(), vu.subtract(const Duration(minutes: 5)));
    });

    test('R1h too late', () {
      expect(r1(now: monNoon, validUntil: monNoon.add(const Duration(minutes: 8))), isNull);
    });

    test('R1i switch off', () {
      expect(
        r1(
          now: monNoon,
          validUntil: monNoon.add(const Duration(hours: 4)),
          settings: const ReminderSettings(),
        ),
        isNull,
      );
    });
  });

  group('R5', () {
    test('R5a two dates', () {
      final end = addDays(today, 10);
      final p = planR5(input(settings: r5, routines: [routine(1, addDays(today, -30), end)]));
      expect(
        {for (final r in p) r.id: r.at.toUtc()},
        {
          kReminderIdR5Week: tenAm(addDays(end, -7)),
          kReminderIdR5Day: tenAm(addDays(end, -1)),
        },
      );
      expect(p.every((r) => r.passive && r.payload == 'freya:v1:routine/1'), isTrue);
    });

    test('R5b only last day', () {
      final p = planR5(
        input(settings: r5, routines: [routine(1, addDays(today, -30), addDays(today, 3))]),
      );
      expect(p.map((r) => r.id), [kReminderIdR5Day]);
    });

    test('R5c ends today', () {
      expect(
        planR5(input(settings: r5, routines: [routine(1, addDays(today, -30), today)])),
        isEmpty,
      );
    });

    test('R5d later routine cancels', () {
      final p = planR5(
        input(
          settings: r5,
          routines: [
            routine(1, addDays(today, -30), addDays(today, 10)),
            routine(2, addDays(today, 11), addDays(today, 60)),
          ],
        ),
      );
      expect(p, isEmpty);
    });

    test('R5e future routine is not active', () {
      expect(
        planR5(input(settings: r5, routines: [routine(1, addDays(today, 7), addDays(today, 40))])),
        isEmpty,
      );
    });

    test('R5f template ignored', () {
      expect(
        planR5(
          input(
            settings: r5,
            routines: [routine(1, addDays(today, -30), addDays(today, 10), template: true)],
          ),
        ),
        isEmpty,
      );
    });

    test('R5g short program', () {
      final end = addDays(today, 2);
      final p = planR5(input(settings: r5, routines: [routine(1, addDays(end, -3), end)]));
      expect(p.map((r) => r.id), [kReminderIdR5Day]);
    });
  });

  group('R6', () {
    test('R6a new episode', () {
      final t0 = monNoon.subtract(const Duration(hours: 1));
      final p = planR6(
        input(
          settings: r6,
          pending: 2,
          r6: R6Episode(pendingSince: t0),
        ),
      ).single;
      expect(p.id, kReminderIdR6);
      expect(p.at.toUtc(), t0.add(const Duration(hours: 24)));
      expect(p.payload, 'freya:v1:sync');
      expect(p.passive, isFalse);
    });

    test('R6b overdue new episode', () {
      final p = planR6(
        input(
          settings: r6,
          pending: 2,
          r6: R6Episode(pendingSince: monNoon.subtract(const Duration(hours: 30))),
        ),
      );
      expect(p.single.at.toUtc(), monNoon.add(const Duration(minutes: 15)));
    });

    test('R6c empty queue', () {
      expect(
        planR6(
          input(
            settings: r6,
            r6: R6Episode(pendingSince: monNoon),
          ),
        ),
        isEmpty,
      );
    });

    test('R6d test mode', () {
      final p = planR6(
        input(
          settings: r6.copyWith(testMode: true),
          pending: 1,
          r6: R6Episode(pendingSince: monNoon),
        ),
      );
      expect(p.single.at.toUtc(), monNoon.add(const Duration(minutes: 5)));
    });

    test('R6e same episode re-added', () {
      final firesAt = monNoon.add(const Duration(hours: 3));
      final t0 = monNoon.subtract(const Duration(hours: 21));
      final p = planR6(
        input(
          settings: r6,
          pending: 1,
          r6: R6Episode(pendingSince: t0, lastFiredFor: t0, firesAt: firesAt),
        ),
      );
      expect(p.single.at.toUtc(), firesAt);
    });

    test('R6f same episode already fired', () {
      final t0 = monNoon.subtract(const Duration(hours: 25));
      final p = planR6(
        input(
          settings: r6,
          pending: 1,
          r6: R6Episode(
            pendingSince: t0,
            lastFiredFor: t0,
            firesAt: monNoon.subtract(const Duration(minutes: 1)),
          ),
        ),
      );
      expect(p, isEmpty);
    });

    test('R6g next episode', () {
      final old = monNoon.subtract(const Duration(days: 3));
      final t1 = monNoon.subtract(const Duration(hours: 2));
      final p = planR6(
        input(
          settings: r6,
          pending: 1,
          r6: R6Episode(
            pendingSince: t1,
            lastFiredFor: old,
            firesAt: old.add(const Duration(days: 1)),
          ),
        ),
      );
      expect(p.single.at.toUtc(), t1.add(const Duration(hours: 24)));
    });
  });

  group('R8', () {
    test('R8a days without routine', () {
      final p = planR8(
        input(
          settings: r8.copyWith(trainingDays: const TrainingDays(weekdays: {1, 3})),
        ),
      );
      expect(p.single.id, kReminderIdR8);
      expect(p.single.payload, 'freya:v1:week');
      expect(p.single.passive, isTrue);
    });

    test('R8b nothing to summarise', () {
      expect(planR8(input(settings: r8)), isEmpty);
    });

    test('R8c same-day boundary', () {
      final s = r8.copyWith(trainingDays: const TrainingDays(weekdays: {1}));
      // Sunday 2026-12-20 18:58 / 19:00:30 São Paulo = 21:58Z / 22:00:30Z
      final before = planR8(input(now: DateTime.utc(2026, 12, 20, 21, 58), settings: s)).single;
      expect(before.at.toUtc(), DateTime.utc(2026, 12, 20, 22));
      final after = planR8(input(now: DateTime.utc(2026, 12, 20, 22, 0, 30), settings: s)).single;
      expect(after.at.toUtc(), DateTime.utc(2026, 12, 27, 22));
    });

    test('R8d custom weekday', () {
      final s = r8.copyWith(
        r8Weekday: DateTime.monday,
        r8MinuteOfDay: 7 * 60 + 30,
        trainingDays: const TrainingDays(weekdays: {2}),
      );
      // Monday noon: today 07:30 has passed → next Monday 07:30 −03 = 10:30Z
      expect(planR8(input(settings: s)).single.at.toUtc(), DateTime.utc(2026, 12, 21, 10, 30));
    });
  });

  test('ALLa budget', () {
    final p = planForeground(
      input(
        settings: const ReminderSettings(
          r1Enabled: true,
          r5Enabled: true,
          r6Enabled: true,
          r8Enabled: true,
        ),
        routines: [routine(1, addDays(today, -30), addDays(today, 10))],
        pending: 3,
        r6: R6Episode(pendingSince: monNoon),
      ),
    );
    expect(p, hasLength(4));
    expect(p.map((r) => r.id).toSet(), hasLength(4));
    expect(p.length, lessThanOrEqualTo(kReminderBudget));
    expect(p.map((r) => r.id), isNot(contains(kReminderIdR1)));
  });
}
