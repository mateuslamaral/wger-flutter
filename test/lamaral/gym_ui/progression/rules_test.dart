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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §5

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

import 'harness.dart';

PlanEntry entry(Json j) => PlanEntry.of(SlotEntry.fromJson(j), 7);

/// The offer as (reps, load), or null.
(num?, num?)? offer(
  Json plan,
  List<Log> sets, {
  num? start = 8,
  List<PlanEntry>? entries,
  bool freePress = false,
}) {
  final o = freyaProgressionOffer(
    entries: entries ?? [entry(plan)],
    sets: sets,
    startReps: start,
    freePress: freePress,
  );
  return o == null ? null : (o.reps, o.weight);
}

void main() {
  test('rounds like the server: to the step, a tie to the even multiple', () {
    expect(freyaServerRound(61.25, 2.5), 60);
    expect(freyaServerRound(63.75, 2.5), 65);
    expect(freyaServerRound(61.3, 2.5), 62.5);
    expect(freyaServerRound(8.5, 1), 8);
    expect(freyaServerRound(9.5, 1), 10);
    expect(freyaServerRound(0.29, null), 0.29);
    expect(freyaServerRound(10.004, 0), 10);
    expect(freyaServerRound(null, 2.5), isNull);
  });

  group('offer, plan 12 × 40 kg and start 8', () {
    final plan = entryJson();

    test('heavier: that load with the reps done, never under the start', () {
      expect(offer(plan, [set(10, 42.5)]), (10, 42.5));
      expect(offer(plan, [set(7, 42.5)]), (8, 42.5));
      expect(offer(plan, [set(14, 42.5)]), (14, 42.5));
    });

    test('heavier and the reps target already right: only the load', () {
      expect(offer(plan, [set(12, 42.5)]), (null, 42.5));
    });

    test('2 under the start still offers, 3 under does not', () {
      expect(offer(plan, [set(6, 42.5)]), (8, 42.5));
      expect(offer(plan, [set(5, 42.5)]), isNull);
      expect(offer(plan, [set(3, 50)]), isNull);
    });

    test('a press with free weights: heavier only once the start reps are reached', () {
      expect(offer(plan, [set(8, 42.5)], freePress: true), (8, 42.5));
      expect(offer(plan, [set(7, 42.5)], freePress: true), isNull);
      expect(offer(plan, [set(10, 42.5), set(7, 42.5)], freePress: true), isNull);
      // Only the heavier load is stricter
      expect(offer(plan, [set(6, 35)], freePress: true), (null, 35));
      expect(offer(plan, [set(13, 40)], freePress: true), (13, null));
    });

    test('the first change ever starts from the plan itself', () {
      expect(offer(plan, [set(10, 42.5)], start: null), (null, 42.5));
      expect(offer(plan, [set(9, 42.5)], start: null), isNull);
    });

    test("heavier: today's lowest reps at that load count, other loads don't", () {
      expect(offer(plan, [set(12, 40), set(11, 42.5), set(9, 42.5), set(10, 42.5)]), (9, 42.5));
      expect(offer(plan, [set(5, 45), set(11, 42.5)]), (11, 42.5));
    });

    test('lighter: that load, the reps target stays', () {
      expect(offer(plan, [set(6, 35)]), (null, 35));
      expect(offer(plan, [set(15, 35)]), (null, 35));
    });

    test('same load: more reps are offered, fewer are not', () {
      expect(offer(plan, [set(14, 40)]), (14, null));
      expect(offer(plan, [set(14, 40), set(13, 40)]), (13, null));
      expect(offer(plan, [set(14, 40), set(12, 40)]), isNull);
      expect(offer(plan, [set(12, 40)]), isNull);
      expect(offer(plan, [set(8, 40)]), isNull);
    });

    test('more sets than planned: after the last one the best three count', () {
      expect(offer(plan, [set(14, 40), set(13, 40), set(12, 40)]), isNull);
      expect(offer(plan, [set(14, 40), set(13, 40), set(12, 40), set(15, 40)]), (13, null));
      // Only two at the new load: both count
      expect(offer(plan, [set(12, 40), set(12, 40), set(10, 42.5), set(9, 42.5)]), (9, 42.5));
    });

    test('the load is rounded to the entry step; the old target after rounding is no offer', () {
      expect(offer(plan, [set(10, 42)]), (10, 42.5));
      expect(offer(plan, [set(12, 41)]), isNull);
    });

    test('nothing for a set without reps or load, in another unit, or timed', () {
      expect(offer(plan, [set(10, null)]), isNull);
      expect(offer(plan, [set(10, 0)]), isNull);
      expect(offer(plan, [set(10, 90, unit: 2)]), isNull);
      expect(offer(plan, [set(45, 42.5, repUnit: 3)]), isNull);
      expect(offer(entryJson(repUnit: 3), [set(45, 42.5, repUnit: 3)]), isNull);
    });

    test('nothing above what the server takes', () {
      expect(offer(plan, [set(12, 3000)]), (null, 3000));
      expect(offer(plan, [set(12, 3002.5)]), isNull);
      expect(offer(plan, [set(3001, 40)]), isNull);
    });
  });

  test('no planned load: reps only', () {
    final plan = entryJson(weight: null);
    expect(offer(plan, [set(14, null)]), (14, null));
    expect(offer(plan, [set(14, 10)]), (14, null));
    expect(offer(plan, [set(12, 10)]), isNull);
    expect(offer(entryJson(weight: 0), [set(14, 10)]), (
      14,
      null,
    ), reason: 'the server shows 0 as no load');
  });

  test('a rep range: only the load, start at the bottom of the range', () {
    final plan = entryJson(reps: 8, maxReps: 12);
    expect(offer(plan, [set(10, 42.5)], start: null), (null, 42.5));
    expect(offer(plan, [set(5, 42.5)], start: null), isNull);
    expect(offer(plan, [set(14, 40)], start: null), isNull);
  });

  test('a load range or progression rules: no offer', () {
    expect(offer(entryJson(maxWeight: 50), [set(12, 42.5)]), isNull);
    final rules = entryJson();
    final configs = rules['weight_configs'] as List;
    configs.add({...configs.single as Json, 'id': 999, 'iteration': 2, 'operation': '+'});
    expect(offer(rules, [set(12, 42.5)]), isNull);
  });

  group('which plan entries a set belongs to', () {
    Routine routine(List<Json> entries) => Routine.fromJson(routineJson(entries));
    List<int> ids(List<Json> entries, Log log, {bool added = false}) => [
      for (final e in freyaPlanEntriesFor(routine(entries), log, added: added)) e.id,
    ];

    test('its own, and the same exercise with the same target in the same block', () {
      final plan = [
        entryJson(type: 'warmup', weight: 20),
        entryJson(id: 2),
        entryJson(id: 3),
        entryJson(id: 4, weight: 30, type: 'dropset'),
        entryJson(id: 5, exercise: 6),
        entryJson(id: 6, slot: 2),
        entryJson(id: 7, type: 'warmup'),
      ];
      expect(ids(plan, set(12, 42.5, entry: 2)), [2, 3]);
      expect(ids(plan, set(12, 42.5, entry: 3)), [3, 2]);
      expect(ids(plan, set(12, 25)), [1], reason: 'warm-up alone');
      expect(ids(plan, set(12, 35, entry: 4)), [4], reason: 'one load of a drop-set');
      expect(ids(plan, set(12, 42.5, entry: 5, exercise: 6)), [5], reason: 'superset');
    });

    test('a range, or another rounding step, is another target', () {
      final plan = [
        entryJson(reps: 8),
        entryJson(id: 2, reps: 8, maxReps: 12),
        entryJson(id: 3, reps: 8, weightRounding: 5),
      ];
      expect(ids(plan, set(10, 40)), [1]);
    });

    test('swapped, added or unknown: none', () {
      final plan = [entryJson()];
      expect(ids(plan, set(12, 42.5, exercise: 9)), isEmpty);
      expect(ids(plan, set(12, 42.5), added: true), isEmpty);
      expect(ids(plan, set(12, 42.5, entry: 99)), isEmpty);
    });

    test('split in two entries: the sets of both count as planned', () {
      final both = [entry(entryJson(sets: 1)), entry(entryJson(id: 2, sets: 2))];
      expect(
        offer(entryJson(), [
          set(14, 40),
          set(13, 40, entry: 2),
          set(12, 40, entry: 2),
        ], entries: both),
        isNull,
      );
    });
  });
}
