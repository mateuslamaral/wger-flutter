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
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/shared/training_days.dart';

void main() {
  // Monday 2026-12-14
  final mon = DateTime(2026, 12, 14);
  ({DateTime start, DateTime end}) span(DateTime s, DateTime e) => (start: s, end: e);
  final december = span(DateTime(2026, 12, 1), DateTime(2026, 12, 31));

  int days({
    DateTime? weekStart,
    Set<int> weekdays = const {1, 3, 5},
    List<({DateTime start, DateTime end})>? routines,
    DateTime? since,
  }) => expectedTrainingDays(
    weekStart: weekStart ?? mon,
    weekdays: weekdays,
    routines: routines ?? [december],
    since: since,
  );

  test('TD1 week starts on Monday', () {
    expect(freyaWeekStartsOn, DateTime.monday);
  });

  test('TD2 notifier starts null and can be set and cleared', () {
    final c = ProviderContainer.test();
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
    c.read(freyaTrainingWeekdaysProvider.notifier).set({1, 3, 5});
    final v = c.read(freyaTrainingWeekdaysProvider)!;
    expect(v, {1, 3, 5});
    expect(() => v.add(2), throwsUnsupportedError);
    c.read(freyaTrainingWeekdaysProvider.notifier).set(null);
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
  });

  test('TD3 notifier rejects bad weekdays', () {
    final c = ProviderContainer.test();
    final n = c.read(freyaTrainingWeekdaysProvider.notifier);
    n.set({2});
    expect(() => n.set({0}), throwsArgumentError);
    expect(() => n.set({8}), throwsArgumentError);
    expect(c.read(freyaTrainingWeekdaysProvider), {2});
  });

  test('TD4 full week inside one routine', () {
    expect(days(), 3);
  });

  test('TD5 routine ends mid-week (inclusive)', () {
    expect(days(routines: [span(DateTime(2026, 12, 1), DateTime(2026, 12, 16))]), 2);
  });

  test('TD6 routine starts mid-week (inclusive)', () {
    expect(days(routines: [span(DateTime(2026, 12, 18), DateTime(2027, 1, 31))]), 1);
  });

  test('TD7 overlapping routines count a date once', () {
    expect(days(routines: [december, span(DateTime(2026, 12, 10), DateTime(2026, 12, 25))]), 3);
  });

  test('TD8 no routines or no weekdays → 0', () {
    expect(days(routines: []), 0);
    expect(days(weekdays: {}), 0);
  });

  test('TD9 time of day ignored', () {
    expect(
      days(
        weekStart: DateTime(2026, 12, 14, 23, 30),
        routines: [span(DateTime(2026, 12, 1), DateTime(2026, 12, 18))],
      ),
      3,
    );
  });

  test('TD10 week start must be Monday', () {
    expect(() => days(weekStart: DateTime(2026, 12, 15)), throwsArgumentError);
  });

  test('TD10b weekday outside 1..7', () {
    expect(() => days(weekdays: {0, 1}), throwsArgumentError);
  });

  test('TD11 inverted routine ignored', () {
    expect(days(routines: [span(DateTime(2026, 12, 31), DateTime(2026, 12, 1))]), 0);
  });

  test('TD12 since cuts the week', () {
    expect(days(since: DateTime(2026, 12, 16, 15)), 2);
  });

  test('TD13 since after the week', () {
    expect(days(since: DateTime(2026, 12, 21)), 0);
  });

  test('TD14 a UTC weekStart is read by its calendar fields, never converted to local', () {
    // 2026-12-14 00:30 UTC is a Monday; west of UTC (e.g. America/Sao_Paulo) its local date is Sunday 12-13.
    // The function works on calendar dates as given, so the result is the same in every time zone.
    final utcMonday = DateTime.utc(2026, 12, 14, 0, 30);
    expect(utcMonday.weekday, DateTime.monday);
    expect(days(weekStart: utcMonday), 3);
    expect(days(weekStart: utcMonday), days());
  });

  test('DST week counts calendar days', () {
    // Week of the 2026 EU spring change (Sun 29 March): Monday 23 March … Sunday 29 March
    expect(
      days(
        weekStart: DateTime(2026, 3, 23),
        weekdays: {7},
        routines: [span(DateTime(2026, 3, 1), DateTime(2026, 3, 31))],
      ),
      1,
    );
  });
}
