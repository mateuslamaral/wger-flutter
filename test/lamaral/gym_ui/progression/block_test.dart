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
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/lamaral/gym_ui/progression/block.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

import 'harness.dart';

ProgressionChange change(
  String id,
  int day, {
  num fromReps = 12,
  num fromWeight = 40,
  num reps = 12,
  num weight = 42.5,
  int routine = 7,
  bool undone = false,
}) => ProgressionChange({
  'id': id,
  'at': '2026-04-${day.toString().padLeft(2, '0')}T18:00:00.000-03:00',
  'routine': routine,
  'before': {'weight': fromWeight, 'reps': fromReps},
  'after': {'weight': weight, 'reps': reps},
  'undone': undone,
});

ProgressionBlock block(List<ProgressionChange> changes, {num? start = 8, Json extra = const {}}) =>
    ProgressionBlock({
      'v': 1,
      'exercise': 4,
      'start_reps': start,
      'changes': [for (final c in changes) c.json],
      ...extra,
    });

PlanEntry plan({num reps = 12, num weight = 40}) =>
    PlanEntry.of(SlotEntry.fromJson(entryJson(reps: reps, weight: weight)), 7);

List<String> ids(Iterable<ProgressionChange> changes) => [for (final c in changes) c.id];

void main() {
  test('the time keeps the offset, and is the same instant', () {
    final t = DateTime.utc(2026, 4, 15, 21, 5);
    final s = freyaIsoWithOffset(t);
    expect(s, matches(RegExp(r'[+-]\d\d:\d\d$')));
    expect(DateTime.parse(s).isAtSameMomentAs(t), isTrue);
  });

  group('reading', () {
    test("no block, another exercise's block, or a broken one: none", () {
      expect(ProgressionBlock.read(null, 4), isNull);
      expect(ProgressionBlock.read('text', 4), isNull);
      expect(ProgressionBlock.read({'other': 1}, 4), isNull);
      expect(ProgressionBlock.read({'freya': block([]).json}, 5), isNull);
      expect(ProgressionBlock.read({'freya': block([]).json}, 4), isNotNull);
    });

    test('a change without the needed fields is skipped', () {
      final b = ProgressionBlock({
        'v': 1,
        'exercise': 4,
        'changes': [
          const {'id': 'x'},
          change('a', 1).json,
          7,
        ],
      });
      expect(ids(b.changes), ['a']);
    });
  });

  group('joining two histories', () {
    test('by id, in time order, the newest five', () {
      final m = ProgressionBlock.merge(
        block([change('a', 1), change('c', 3), change('e', 5)]),
        block([change('b', 2), change('c', 3), change('d', 4), change('f', 6)]),
      );
      expect(ids(m.changes), ['b', 'c', 'd', 'e', 'f']);
    });

    test("the server's start reps and other keys win; an edit outside Freya wins over both", () {
      final server = block([], start: 6, extra: {'steps': 2.5});
      final phone = block([], extra: {'steps': 5});
      final m = ProgressionBlock.merge(server, phone);
      expect((m.startReps, m.json['steps']), (6, 2.5));
      expect(ProgressionBlock.merge(server, phone, startReps: 10).startReps, 10);
      expect(ProgressionBlock.merge(block([], start: null), phone).startReps, 8);
    });

    test(
      'keys this version does not know stay, from either side, in the block and in a change',
      () {
        ProgressionChange with_(Json extra) =>
            ProgressionChange({...change('a', 1).json, ...extra});
        final server = block(
          [
            with_({
              'x': 1,
              'both': 1,
              'plan': {'a': 1},
            }),
          ],
          extra: {
            'pushes': [
              {
                'id': 'p',
                'rir_est': 2,
                'plan': {'a': 1},
              },
              {'id': 'q'},
            ],
            'both': 1,
          },
        );
        final phone = block(
          [
            with_({
              'y': 2,
              'both': 2,
              'plan': {'b': 2},
            }),
          ],
          extra: {
            'pushes': [
              {
                'id': 'p',
                'rir_est': 3,
                'plan': {'b': 2},
              },
              {'id': 'r'},
            ],
            'saved': {'id': 's', 'why': 'w'},
            'both': 2,
          },
        );
        final m = ProgressionBlock.merge(server, phone);
        expect(m.json['pushes'], [
          {'id': 'r'},
          {
            'id': 'p',
            'rir_est': 2,
            'plan': {'a': 1, 'b': 2},
          },
          {'id': 'q'},
        ]);
        expect(m.json['saved'], phone.json['saved']);
        expect(m.json['both'], 1);
        final c = m.changes.single.json;
        expect((c['x'], c['y'], c['both']), (1, 2, 2), reason: "in a change the phone's wins");
        expect(c['plan'], {'a': 1, 'b': 2});
        // Every other write path keeps them too
        final written = m.replace(m.changes.single.undo()).add(change('b', 2), startReps: 8);
        expect(
          (written.json['pushes'], written.json['saved']),
          (m.json['pushes'], m.json['saved']),
        );
        expect((written.changes.first.json['x'], written.changes.first.json['y']), (1, 2));
      },
    );

    test('undone on either side stays undone', () {
      final open = block([change('a', 1)]);
      final undone = block([change('a', 1, undone: true)]);
      for (final (server, phone) in [(open, undone), (undone, open)]) {
        expect(ProgressionBlock.merge(server, phone).changes.single.undone, isTrue);
      }
    });

    test("an older copy on the server does not bring back a change's old numbers", () {
      final old = change('a', 1);
      final m = ProgressionBlock.merge(
        block([old]),
        block([
          old.withBefore({'weight': 50}),
        ]),
      );
      expect(m.changes.single.replaced, (weight: 50, reps: 12));
    });
  });

  group('the newest change against the plan', () {
    final b = block([change('a', 1), change('b', 2, fromWeight: 42.5, weight: 45, reps: 10)]);

    test('its own numbers: it counts', () {
      expect(ids(b.historyFor(plan(reps: 10, weight: 45)).changes), ['a', 'b']);
    });

    test('the ones it replaced: it never arrived', () {
      expect(ids(b.historyFor(plan(weight: 42.5)).changes), ['a']);
      expect(ids(b.historyFor(plan(weight: 42.5), settled: false).changes), ['a', 'b']);
    });

    test('neither: edited later, the history stands; only edited reps move the start', () {
      final weight = b.historyFor(plan(reps: 10, weight: 50));
      expect(ids(weight.changes), ['a', 'b']);
      expect(weight.startReps, 8);
      final reps = b.historyFor(plan(reps: 9, weight: 45));
      expect(ids(reps.changes), ['a', 'b']);
      expect(reps.startReps, 9);
    });

    test('reps edited back to what they were are an edit too', () {
      expect(b.historyFor(plan(weight: 45)).startReps, 12);
    });

    test('an undone change: before and after swap roles', () {
      final u = block([change('a', 1, undone: true)]);
      expect(ids(u.historyFor(plan()).changes), ['a'], reason: 'the undo arrived');
      expect(ids(u.historyFor(plan(weight: 42.5)).changes), isEmpty, reason: 'it did not');
    });

    test('a copied routine: only the changes naming another routine go, the start stays', () {
      final c = block([change('a', 1, routine: 3), change('b', 2)]);
      final h = c.historyFor(plan(weight: 42.5));
      expect(ids(h.changes), ['b']);
      expect(h.startReps, 8);
    });
  });
}
