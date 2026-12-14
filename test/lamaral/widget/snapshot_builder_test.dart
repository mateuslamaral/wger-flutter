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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §10.1 (B1–B22)

import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

import 'helpers.dart';

/// Wed 16 Dec 2026, 12:00 São Paulo.
final wed = DateTime.utc(2026, 12, 16, 15);

List<({DateTime start, DateTime end})> spans(List<dynamic> rs) => [
  for (final r in rs)
    (
      start: day(r.start.year, r.start.month, r.start.day),
      end: day(r.end.year, r.end.month, r.end.day),
    ),
];

void main() {
  setUpAll(initTz);

  test('B1 hydrated active routine fills window Monday..today+13', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r]));
    expect(s.days.map((d) => d.date).toList(), [
      for (var i = 0; i < 16; i++) freyaYmd(plus(mon14, i)),
    ]);
    expect(s.days.first.date, '2026-12-14');
    expect(s.days.last.date, '2026-12-29');
    expect(s.daysState, FreyaDaysState.hydrated);
    expect(s.routineStatus, FreyaRoutineStatus.active);
    expect(s.days.every((d) => d.kind == FreyaDayKind.train && d.name == 'Treino A'), isTrue);
  });

  test('B2 unhydrated routine writes no days', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22), hydrated: false);
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r], fetchedAt: wed));
    expect(s.days, isEmpty);
    expect(s.daysState, FreyaDaysState.pending);
    expect(s.daysFetchedAt, isNull);
    expect(s.routine!.id, 1);
  });

  test('B3 no routines → none', () {
    final s = buildFreyaWidgetSnapshot(inputs(now: wed));
    expect(s.routineStatus, FreyaRoutineStatus.none);
    expect(s.routine, isNull);
    expect(s.days, isEmpty);
    expect(s.daysState, FreyaDaysState.none);
  });

  test('B4 only ended routine → ended', () {
    final s = buildFreyaWidgetSnapshot(
      inputs(now: wed, routines: [planned(1, day(2026, 10, 1), day(2026, 11, 30))]),
    );
    expect(s.routineStatus, FreyaRoutineStatus.ended);
    expect(s.routine, isNull);
    expect(s.days, isEmpty);
  });

  test('B5 future routine → future with start', () {
    final s = buildFreyaWidgetSnapshot(
      inputs(now: wed, routines: [planned(1, day(2027, 1, 5), day(2027, 3, 1))]),
    );
    expect(s.routineStatus, FreyaRoutineStatus.future);
    expect(s.routine!.start, '2027-01-05');
    expect(s.days, isEmpty, reason: '5 Jan is outside Mon 14 … Tue 29');
    final near = buildFreyaWidgetSnapshot(
      inputs(now: wed, routines: [planned(2, day(2026, 12, 20), day(2027, 3, 1))]),
    );
    expect(near.days.first.date, '2026-12-20');
  });

  test('B6 overlapping active routines → latest start wins', () {
    final a = planned(1, day(2026, 11, 1), day(2027, 1, 31));
    final b = planned(2, day(2026, 12, 10), day(2027, 3, 10));
    expect(buildFreyaWidgetSnapshot(inputs(now: wed, routines: [a, b])).routine!.id, 2);
    expect(buildFreyaWidgetSnapshot(inputs(now: wed, routines: [b, a])).routine!.id, 2);
  });

  test('B7 templates ignored', () {
    final tpl = planned(1, day(2026, 12, 1), day(2027, 2, 1), template: true);
    final old = planned(2, day(2026, 10, 1), day(2026, 11, 1));
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [tpl, old]));
    expect(s.routineStatus, FreyaRoutineStatus.ended);
    expect(selectFreyaRoutine([tpl], mon14).status, FreyaRoutineStatus.none);
  });

  test('B8 rest and none kinds', () {
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2027, 2, 22),
      dayFor: (d) => switch (d.weekday) {
        DateTime.tuesday => dd(d, name: 'Descanso', rest: true, dayId: 34),
        DateTime.thursday => dd(d),
        _ => dd(
          d,
          name: 'Treino A',
          slots: [
            [cfg(1)],
          ],
        ),
      },
    );
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r]));
    final tue = s.days.firstWhere((d) => d.date == '2026-12-15');
    final thu = s.days.firstWhere((d) => d.date == '2026-12-17');
    expect(tue.kind, FreyaDayKind.rest);
    expect(tue.name, 'Descanso');
    expect(thu.kind, FreyaDayKind.none);
    expect(thu.name, isNull);
    expect(thu.dayId, isNull);
  });

  test('B9 exercise names: lookup by id, dedupe, cap', () {
    final ids = [5, 5, 9, 1, 2, 3, 4, 6, 7, 8];
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2027, 2, 22),
      dayFor: (d) => dd(
        d,
        name: 'Treino A',
        slots: [
          [cfg(5), cfg(5)], // superset repeats id 5
          [for (final id in ids.skip(2)) cfg(id)],
        ],
      ),
    );
    final exercises = {
      for (final id in [1, 2, 3, 4, 5, 6, 7, 8]) id: ex(id, pt: 'Ex $id'),
    }; // 9 missing
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r], exercises: exercises));
    final today = s.days.firstWhere((d) => d.date == '2026-12-16');
    expect(today.exercises, ['Ex 5', 'Ex 1', 'Ex 2', 'Ex 3', 'Ex 4', 'Ex 6']);
    expect(today.exercises.where((n) => n == 'Ex 5'), hasLength(1));
    expect(today.more, 2, reason: '8 distinct resolvable (5,1,2,3,4,6,7,8) − 6 listed; 9 skipped');
    // The fixtures never set SetConfigData.exercise (late): reaching here proves it was never read.
  });

  test('B9b a warm-up-only exercise is labelled like LA ("Aquecimento · …")', () {
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2027, 2, 22),
      dayFor: (d) => dd(
        d,
        name: 'Treino A',
        slots: [
          [cfg(1, type: SlotEntryType.warmup)],
          [cfg(2, type: SlotEntryType.warmup), cfg(2)],
        ],
      ),
    );
    final exs = {1: ex(1, pt: 'Esteira', en: 'Treadmill'), 2: ex(2, pt: 'Supino', en: 'Bench')};
    final pt = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r], exercises: exs));
    expect(pt.days.first.exercises, ['Aquecimento · Esteira', 'Supino']);
    final en = buildFreyaWidgetSnapshot(
      inputs(now: wed, lang: 'en', routines: [r], exercises: exs),
    );
    expect(en.days.first.exercises, ['Warm-up · Treadmill', 'Bench']);
  });

  test('B10 translation pt → en → first', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final s = buildFreyaWidgetSnapshot(
      inputs(
        now: wed,
        routines: [r],
        exercises: {1: ex(1, en: 'Bench press')},
      ),
    );
    expect(s.days.first.exercises, ['Bench press']);
  });

  test('B11 names capped at 40 with …', () {
    final long = 'X' * 60;
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2027, 2, 22),
      name: long,
      dayFor: (d) => dd(
        d,
        name: long,
        slots: [
          [cfg(1)],
        ],
      ),
    );
    final s = buildFreyaWidgetSnapshot(
      inputs(
        now: wed,
        routines: [r],
        exercises: {1: ex(1, pt: long)},
      ),
    );
    expect(s.routine!.name.length, lessThanOrEqualTo(40));
    expect(s.routine!.name.endsWith('…'), isTrue);
    expect(s.days.first.name!.length, lessThanOrEqualTo(40));
    expect(s.days.first.exercises.single.length, lessThanOrEqualTo(40));
  });

  test('B12 budget trims farthest days first', () {
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2027, 2, 22),
      dayFor: (d) => dd(
        d,
        name: 'D' * 40,
        slots: [
          [for (var i = 1; i <= 8; i++) cfg(i)],
        ],
      ),
    );
    final exs = {for (var i = 1; i <= 8; i++) i: ex(i, pt: '${'é' * 38}$i')};
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r], exercises: exs));
    // Worst case: 20 days, 40-char 3-byte names everywhere (the builder's own window is only 16 days mid-week).
    final fat = s.copyWith(
      days: [
        for (var i = 0; i < kFreyaWidgetMaxDays; i++)
          FreyaWidgetDay(
            date: freyaYmd(plus(mon14, i)),
            kind: FreyaDayKind.train,
            dayId: 31,
            name: '€' * 40,
            exercises: [for (var k = 0; k < 6; k++) '${'€' * 39}$k'],
            more: 2,
          ),
      ],
    );
    expect(utf8.encode(fat.encode()).length, greaterThan(kFreyaWidgetMaxBytes));
    final out = encodeWithinBudget(fat, today: day(2026, 12, 16));
    expect(utf8.encode(out).length, lessThanOrEqualTo(kFreyaWidgetMaxBytes));
    final parsed = FreyaWidgetSnapshot.tryParse(out)!;
    final today = parsed.days.firstWhere((d) => d.date == '2026-12-16');
    expect(today.exercises, hasLength(6), reason: "today's exercises intact");
    final last = parsed.days.last;
    expect(last.exercises, isEmpty);
    expect(last.more, 8, reason: 'far days: names dropped, more raised to match');
    expect(parsed.days.length, fat.days.length, reason: 'step 1 was enough');
  });

  test('B12b (N1) budget step 2 keeps today + 7, drops later days', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r]));
    // Huge day names on every future day: step 1 (names of exercises) cannot fit it, step 2 must.
    final fat = s.copyWith(
      days: [
        for (var i = 0; i < kFreyaWidgetMaxDays; i++)
          FreyaWidgetDay(
            date: freyaYmd(plus(mon14, i)),
            kind: FreyaDayKind.train,
            dayId: 31,
            name: i <= 2 ? 'Treino A' : '€' * 400,
          ),
      ],
    );
    final out = FreyaWidgetSnapshot.tryParse(encodeWithinBudget(fat, today: day(2026, 12, 16)))!;
    expect(out.daysState, FreyaDaysState.hydrated);
    expect(out.days.last.date, '2026-12-23', reason: 'today (Wed 16) + 7');
    expect(out.days.first.date, '2026-12-14');
  });

  test('B13 week counts distinct local days in owner zone', () {
    // Sessions Mon 10:00, Mon 19:00, Sun 23:30 São Paulo (= Mon 02:30 UTC next day).
    final sessions = [
      sessionAt(DateTime.utc(2026, 12, 14, 13)),
      sessionAt(DateTime.utc(2026, 12, 14, 22)),
      sessionAt(DateTime.utc(2026, 12, 21, 2, 30)),
    ];
    final s = buildFreyaWidgetSnapshot(
      inputs(now: DateTime.utc(2026, 12, 21, 2, 50), sessions: sessions),
    );
    expect(s.week.start, '2026-12-14');
    expect(s.week.sessionDates, ['2026-12-14', '2026-12-20']);
  });

  test('B14 targets from expectedTrainingDays (incl. since, like the weekly summary)', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final since = day(2026, 12, 15);
    final s = buildFreyaWidgetSnapshot(
      inputs(now: wed, routines: [r], weekdays: {1, 3, 5, 6}, since: since),
    );
    int expected(DateTime ws) => expectedTrainingDays(
      weekStart: ws,
      weekdays: {1, 3, 5, 6},
      routines: spans([r]),
      since: since,
    );
    expect(s.week.targets.map((t) => t.start).toList(), ['2026-12-14', '2026-12-21']);
    expect(s.week.targets[0].m, expected(mon14));
    expect(s.week.targets[1].m, expected(plus(mon14, 7)));
    expect(s.week.targets[0].m, 3, reason: 'Monday is before since');
    // N7: the very number the weekly summary shows for this week.
    final report = buildWeekReport(
      weekStart: DateTime(2026, 12, 14),
      today: DateTime(2026, 12, 16),
      trainingDays: TrainingDays(weekdays: const {1, 3, 5, 6}, since: since),
      routines: [r],
      sessionsPerDay: const {},
    );
    expect(s.week.targets[0].m, report.expected);
  });

  test('B14b no since → no target, like the summary (missedLogicOn false)', () {
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r], weekdays: {1, 3}));
    expect(s.week.targets.map((t) => t.m), [null, null]);
  });

  test('B15 weight only when wanted', () {
    final entry = MeasurementEntry(
      categoryId: 'c',
      date: DateTime.utc(2026, 12, 12, 12),
      value: 82.44,
      notes: '',
    );
    final w = freyaWidgetWeightOf(
      entry,
      isMetric: true,
      categoryUnit: 'kg',
      zone: 'America/Sao_Paulo',
    )!;
    expect([w.value, w.unit, w.date], [82.4, 'kg', '2026-12-12']);
    expect(
      buildFreyaWidgetSnapshot(inputs(now: wed, wantsWeight: true, weight: w)).weight,
      w,
    );
    expect(buildFreyaWidgetSnapshot(inputs(now: wed, weight: w)).weight, isNull);
  });

  test('B16 weight in lb for imperial', () {
    final entry = MeasurementEntry(
      categoryId: 'c',
      date: DateTime.utc(2026, 12, 12, 12),
      value: 82.44,
      notes: '',
    );
    final w = freyaWidgetWeightOf(entry, isMetric: false, categoryUnit: 'kg', zone: '')!;
    expect(w.unit, 'lb');
    expect(
      w.value,
      closeTo(82.44 * 2.20462, 0.06),
      reason: 'upstream valueIn conversion, 1 decimal',
    );
  });

  test('B17 window clipped to routine end', () {
    final r = planned(1, day(2026, 12, 1), day(2026, 12, 18));
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r]));
    expect(s.days.last.date, '2026-12-18');
  });

  test('B18 locale', () {
    expect(freyaWidgetLanguage(const Locale('en'), const Locale('pt', 'BR')), 'en');
    expect(freyaWidgetLanguage(const Locale('pt', 'BR'), const Locale('en')), 'pt');
    expect(freyaWidgetLanguage(null, const Locale('pt')), 'pt');
    expect(freyaWidgetLanguage(null, const Locale('de')), 'en');
    expect(buildFreyaWidgetSnapshot(inputs(now: wed, lang: 'en')).locale, 'en');
  });

  test('B19 owner tag stable', () {
    final a = freyaOwnerTag('https://a.example', '1');
    expect(a, freyaOwnerTag('https://a.example', '1'));
    expect(a, isNot(freyaOwnerTag('https://a.example', '2')));
    expect(a, matches(RegExp(r'^[0-9a-f]{8}$')));
  });

  test('B20 target fallback from planned days', () {
    // Mon/Wed/Fri train, the rest rest; the routine ends next Wednesday (next week only partly covered).
    final r = planned(
      1,
      day(2026, 12, 1),
      day(2026, 12, 23),
      dayFor: (d) => [1, 3, 5].contains(d.weekday)
          ? dd(
              d,
              name: 'T',
              slots: [
                [cfg(1)],
              ],
            )
          : dd(d, name: 'R', rest: true),
    );
    final s = buildFreyaWidgetSnapshot(inputs(now: wed, routines: [r]));
    expect(s.week.targets[0].m, 3);
    expect(s.week.targets[1].m, isNull);
  });

  test('B21 target changes when the routine ends mid-week', () {
    final r = planned(1, day(2026, 12, 1), day(2026, 12, 16));
    final since = day(2026, 11, 1);
    final s = buildFreyaWidgetSnapshot(
      inputs(now: DateTime.utc(2026, 12, 14, 15), routines: [r], weekdays: {1, 3, 5}, since: since),
    );
    expect(
      s.week.targets[0].m,
      expectedTrainingDays(
        weekStart: mon14,
        weekdays: {1, 3, 5},
        routines: spans([r]),
        since: since,
      ),
    );
    expect(s.week.targets[0].m, 2);
  });

  test('B22 zone written; owner zone wins, device zone fallback', () {
    // 02:30 UTC Tue 15 = Mon 14 in São Paulo, Tue 15 in Lisbon.
    final now = DateTime.utc(2026, 12, 15, 2, 30);
    final r = planned(1, day(2026, 12, 1), day(2027, 2, 22));
    final lisbon = buildFreyaWidgetSnapshot(inputs(now: now, zone: 'Europe/Lisbon', routines: [r]));
    expect(lisbon.zone, 'Europe/Lisbon');
    expect(lisbon.days.last.date, '2026-12-28', reason: 'today = Tue 15 in Lisbon (+13)');
    final sp = buildFreyaWidgetSnapshot(inputs(now: now, routines: [r]));
    expect(sp.zone, 'America/Sao_Paulo');
    expect(sp.days.last.date, '2026-12-27', reason: 'today = Mon 14 in São Paulo (+13)');
  });
}
