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
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import 'helpers.dart';

PlanInput input(
  DateTime now,
  ResolvedZone zone, {
  ReminderSettings settings = const ReminderSettings(),
  List<Routine> routines = const [],
  ReminderLang lang = ReminderLang.ptBr,
}) => PlanInput(
  now: now,
  zone: zone,
  settings: settings,
  routines: routines,
  pendingUploads: 0,
  r6: const R6Episode(),
  texts: ReminderTexts.of(lang),
);

const r8On = ReminderSettings(r8Enabled: true, trainingDays: TrainingDays(weekdays: {1}));

void main() {
  setUpAll(initTz);

  test('Z1 sao paulo weekly sunday 19h', () {
    final z = zoneOf('America/Sao_Paulo');
    final p = planR8(input(DateTime.utc(2026, 12, 16, 15), z, settings: r8On)).single;
    expect(p.at.toUtc(), DateTime.utc(2026, 12, 20, 22));
    expect(p.repeat, ReminderRepeat.weekly);
    expect(p.at.location.name, 'America/Sao_Paulo');
  });

  test('Z2 lisbon spring forward', () {
    final p = planR8(input(DateTime.utc(2027, 3, 26, 12), zoneOf('Europe/Lisbon'), settings: r8On));
    expect(p.single.at.toUtc(), DateTime.utc(2027, 3, 28, 18));
  });

  test('Z3 lisbon fall back', () {
    final p = planR8(
      input(DateTime.utc(2027, 10, 29, 12), zoneOf('Europe/Lisbon'), settings: r8On),
    );
    expect(p.single.at.toUtc(), DateTime.utc(2027, 10, 31, 19));
  });

  test('Z4 new york r5 across dst', () {
    final p = planR5(
      input(
        DateTime.utc(2027, 3, 1, 17),
        zoneOf('America/New_York'),
        settings: const ReminderSettings(r5Enabled: true),
        routines: [routine(1, DateTime(2027), DateTime(2027, 3, 20))],
      ),
    );
    expect(
      {for (final r in p) r.id: r.at.toUtc()},
      {
        kReminderIdR5Week: DateTime.utc(2027, 3, 13, 15),
        kReminderIdR5Day: DateTime.utc(2027, 3, 19, 14),
      },
    );
  });

  test('Z5 gap time pushed after gap', () {
    final p = planR8(
      input(
        DateTime.utc(2027, 3, 12, 17),
        zoneOf('America/New_York'),
        settings: r8On.copyWith(r8MinuteOfDay: 150),
      ),
    );
    expect(p.single.at.toUtc(), DateTime.utc(2027, 3, 14, 7, 30));
  });

  test('Z6 ambiguous time first offset', () {
    final p = planR8(
      input(
        DateTime.utc(2027, 11, 5, 17),
        zoneOf('America/New_York'),
        settings: r8On.copyWith(r8MinuteOfDay: 90),
      ),
    );
    expect(p.single.at.toUtc(), DateTime.utc(2027, 11, 7, 5, 30));
  });

  test('Z7 unknown device zone falls back to owner', () {
    final z = resolveZone('Mars/Olympus', 'Europe/Lisbon');
    expect(z.location.name, 'Europe/Lisbon');
    expect(z.fallback, isFalse);
  });

  test('Z8 unknown zones fall back to utc one-shot', () {
    final z = resolveZone('Mars/Olympus', null);
    expect(z.fallback, isTrue);
    final now = DateTime(2026, 12, 16, 12); // local Wednesday noon
    final p = planR8(input(now, z, settings: r8On)).single;
    expect(p.repeat, ReminderRepeat.none);
    expect(p.at.toUtc(), DateTime(2026, 12, 20, 19).toUtc());
  });

  test('Z10 day cut owner zone', () {
    final s = WorkoutSession(routineId: 1, datetimeStart: DateTime.utc(2026, 12, 15, 2, 30));
    expect(sessionsPerDayOf([s], 'America/Sao_Paulo').keys.single, DateTime.utc(2026, 12, 14));
    expect(sessionsPerDayOf([s], 'Europe/Lisbon').keys.single, DateTime.utc(2026, 12, 15));
  });

  test('Z11 week math across dst', () {
    for (final ws in [DateTime.utc(2027, 3, 22), DateTime.utc(2027, 3, 29)]) {
      final r = buildWeekReport(
        weekStart: ws,
        today: DateTime.utc(2027, 3, 30),
        trainingDays: const TrainingDays(),
        routines: const [],
        sessionsPerDay: const {},
      );
      expect(r.days.map((d) => d.day).toSet(), hasLength(7));
      expect(r.days.map((d) => d.day.weekday).toList(), [1, 2, 3, 4, 5, 6, 7]);
    }
  });

  test('Z12 r1 instant unaffected by dst', () {
    final hidden = DateTime.utc(2027, 3, 14, 6, 30);
    final p = planR1(
      now: hidden,
      hiddenAt: hidden,
      open: OpenWorkout(routineId: 3, validUntil: hidden.add(const Duration(hours: 4))),
      settings: const ReminderSettings(r1Enabled: true),
      zone: zoneOf('America/New_York'),
      texts: ReminderTexts.of(ReminderLang.en),
    );
    expect(p!.at.toUtc(), DateTime.utc(2027, 3, 14, 7, 30));
  });
}
