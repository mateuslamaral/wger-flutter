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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.4 (M1–M9)

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';

import 'helpers.dart';

const w824 = FreyaWidgetWeight(value: 82.4, unit: 'kg', date: '2026-12-12');

FreyaWidgetSnapshot merge(
  FreyaWidgetSnapshot? prev,
  FreyaWidgetSnapshot next, {
  bool weightKnown = true,
  List<FreyaWidgetWeekTarget> Function(List<FreyaWidgetDay>)? retarget,
}) => mergeFreyaWidgetSnapshot(prev, next, weightKnown: weightKnown, retarget: retarget);

void main() {
  test('M1a null previous → next', () {
    final next = snap(daysState: FreyaDaysState.pending);
    expect(merge(null, next), next);
  });

  test('M1b other owner never carried', () {
    final prev = snap(owner: 'X', weight: w824);
    final next = snap(owner: 'Y', daysState: FreyaDaysState.pending);
    final out = merge(prev, next, weightKnown: false);
    expect(out.days, isEmpty);
    expect(out.daysState, FreyaDaysState.pending);
    expect(out.weight, isNull);
    expect(out.owner, 'Y');
  });

  test('M2 hydrated replaces', () {
    final prev = snap(fetchedAt: 100);
    final newDays = [
      const FreyaWidgetDay(date: '2026-12-14', kind: FreyaDayKind.rest, dayId: 2, name: 'Descanso'),
    ];
    final next = snap(fetchedAt: 200, days: newDays);
    final out = merge(prev, next);
    expect(out.days, newDays);
    expect(out.daysFetchedAt, 200);
  });

  test('M3 offline cold start keeps good days (re-windowed, targets recomputed)', () {
    final prev = snap(fetchedAt: 111); // Mon 14 … Sun 27
    final next = snap(daysState: FreyaDaysState.pending, weekStart: '2026-12-21');
    var retargeted = 0;
    final out = merge(
      prev,
      next,
      retarget: (kept) {
        retargeted++;
        return [FreyaWidgetWeekTarget(start: '2026-12-21', m: kept.length)];
      },
    );
    expect(out.daysState, FreyaDaysState.hydrated);
    expect(out.daysFetchedAt, 111);
    expect(out.days.first.date, '2026-12-21');
    expect(out.days.every((d) => d.date.compareTo('2026-12-21') >= 0), isTrue);
    expect(out.days, hasLength(7));
    expect(retargeted, 1);
    expect(out.week.targets.single.m, 7);
  });

  test('M3b kept days are clipped to the routine dates', () {
    final prev = snap();
    final next = snap(daysState: FreyaDaysState.pending, end: '2026-12-20');
    expect(merge(prev, next).days.last.date, '2026-12-20');
  });

  test('M4 new routine never shows old days', () {
    final out = merge(snap(routineId: 12), snap(routineId: 13, daysState: FreyaDaysState.pending));
    expect(out.days, isEmpty);
    expect(out.daysState, FreyaDaysState.pending);
    expect(out.daysFetchedAt, isNull);
  });

  test('M5 ended / none clears', () {
    for (final st in [FreyaRoutineStatus.ended, FreyaRoutineStatus.none]) {
      final out = merge(
        snap(),
        snap(status: st, routineId: null, daysState: FreyaDaysState.none),
      );
      expect(out.days, isEmpty);
      expect(out.daysState, FreyaDaysState.none);
    }
  });

  test('M6 toggle off (or unknown config) removes the stored weight', () {
    expect(merge(snap(weight: w824), snap()).weight, isNull);
  });

  test('M7 weight stream not ready keeps previous', () {
    expect(merge(snap(weight: w824), snap(), weightKnown: false).weight, w824);
  });

  test('M8 local fields always fresh', () {
    final prev = snap(routineName: 'Old', zone: 'America/Sao_Paulo');
    final next = snap(
      routineName: 'New',
      zone: 'Europe/Lisbon',
      daysState: FreyaDaysState.pending,
      weekStart: '2026-12-21',
    );
    final out = merge(prev, next);
    expect(out.routine!.name, 'New');
    expect(out.zone, 'Europe/Lisbon');
    expect(out.week.start, '2026-12-21');
    expect(out.routineStatus, next.routineStatus);
    expect(out.writtenAt, next.writtenAt);
    expect(out.locale, next.locale);
  });

  test('M9 zone change keeps plan dates by string', () {
    final prev = snap(zone: 'America/Sao_Paulo');
    final next = snap(zone: 'Europe/Lisbon', daysState: FreyaDaysState.pending);
    final out = merge(prev, next);
    expect(out.zone, 'Europe/Lisbon');
    expect(out.days.map((d) => d.date), prev.days.map((d) => d.date));
    expect(out.week.sessionDates, next.week.sessionDates);
  });

  test('freyaYmd round-trips', () => expect(freyaYmd(day(2027, 1, 5)), '2027-01-05'));
}
