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

import 'package:clock/clock.dart';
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

PlanEntry plan({num reps = 12, num weight = 40, int? weightUnit = 1, int repUnit = 1}) =>
    PlanEntry.of(
      SlotEntry.fromJson(
        entryJson(reps: reps, weight: weight, weightUnit: weightUnit, repUnit: repUnit),
      ),
      7,
    );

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

    test('only a version this app knows is read; none counts as 1', () {
      bool tooNew(Json extra) => ProgressionBlock.tooNew({
        'freya': {...block([]).json, ...extra},
      });
      expect(tooNew({}), isFalse);
      expect(tooNew({'v': null}), isFalse);
      expect(tooNew({'v': 2}), isTrue);
      expect(tooNew({'v': 'x'}), isTrue);
      expect(tooNew({'v': 2, 'exercise': 5}), isTrue, reason: "also another exercise's");
      expect(ProgressionBlock.tooNew(null), isFalse);
    });

    test('a change without the needed fields is skipped', () {
      final b = ProgressionBlock({
        'v': 1,
        'exercise': 4,
        'changes': [
          const {'id': 'x'},
          {...change('b', 1).json, 'routine': '7'},
          {...change('c', 1).json, 'at': 5},
          {
            ...change('d', 1).json,
            'after': const {'weight': '37.5', 'reps': 8},
          },
          change('a', 1).json,
          7,
        ],
      });
      expect(ids(b.changes), ['a']);
    });
  });

  // At 12:00 UTC on April 20
  group('joining two copies', () {
    final now = DateTime.utc(2026, 4, 20, 12);
    String at(int day, [int hour = 9]) => DateTime.utc(2026, 4, day, hour).toIso8601String();

    /// Joins, and checks that it settles: joining the result again with either copy changes nothing.
    ProgressionBlock merge(ProgressionBlock server, ProgressionBlock phone) =>
        withClock(Clock.fixed(now), () {
          final m = ProgressionBlock.merge(server, phone);
          expect(ProgressionBlock.merge(m, phone).json, m.json);
          expect(ProgressionBlock.merge(m, server).json, m.json);
          return m;
        });

    ProgressionBlock with_(Json extra) => block([], extra: extra);

    test('changes: by id, in time order, the newest five; pushes: the newest six', () {
      Json push(int day) => {'id': 'p$day', 'at': at(day)};
      final m = merge(
        block(
          [change('a', 1), change('c', 3), change('e', 5)],
          extra: {
            'pushes': [push(1), push(3), push(5), push(7)],
          },
        ),
        block(
          [change('b', 2), change('c', 3), change('d', 4), change('f', 6)],
          extra: {
            'pushes': [push(2), push(3), push(4), push(6)],
          },
        ),
      );
      expect(ids(m.changes), ['b', 'c', 'd', 'e', 'f']);
      expect(
        [for (final p in m.json['pushes'] as List) (p as Json)['id']],
        ['p2', 'p3', 'p4', 'p5', 'p6', 'p7'],
      );
    });

    test('a plain value: the later edit wins, from either side, also when it was cleared', () {
      final older = with_({
        'steps': 5,
        'edited': {'steps': at(1)},
      });
      for (final value in [2.5, null]) {
        final newer = with_({
          'steps': value,
          'edited': {'steps': at(2)},
        });
        for (final m in [merge(older, newer), merge(newer, older)]) {
          expect(m.json['steps'], value);
          expect(m.json['edited'], {'steps': at(2)});
        }
      }
    });

    test("a plain value of the same age: a filled one beats null, then the server's", () {
      expect(merge(with_({'steps': 5}), with_({'steps': 2.5})).json['steps'], 5);
      expect(merge(with_({'steps': null}), with_({'steps': 2.5})).json['steps'], 2.5);
      expect(merge(with_({'steps': 5}), with_({'steps': null})).json['steps'], 5);
    });

    test('times are compared as moments, not as text', () {
      // 08:00 in Japan is the evening before in Brazil
      final japan = with_({
        'steps': 1,
        'edited': {'steps': '2026-04-10T08:00:00+09:00'},
      });
      final brazil = with_({
        'steps': 2,
        'edited': {'steps': '2026-04-09T21:00:00-03:00'},
      });
      expect(merge(japan, brazil).json['steps'], 2);
      expect(merge(brazil, japan).json['steps'], 2);
    });

    test('the same record: the later edited (else at) wins value by value, all keys stay', () {
      Json push(Json extra) => {'id': 'p', 'at': at(1), ...extra};
      final old = with_({
        'pushes': [
          push({
            'rir_reply': 'answered',
            'x': 1,
            'plan': {'reps': 8, 'a': 1},
          }),
        ],
      });
      final edited = with_({
        'pushes': [
          push({
            'rir_reply': null,
            'y': 2,
            'plan': {'reps': 9, 'b': 2},
            'edited': at(2),
          }),
        ],
      });
      for (final m in [merge(old, edited), merge(edited, old)]) {
        expect(m.json['pushes'], [
          push({
            'rir_reply': null,
            'x': 1,
            'y': 2,
            'plan': {'reps': 9, 'a': 1, 'b': 2},
            'edited': at(2),
          }),
        ]);
      }
    });

    test('keys this version does not know stay at every level, and unknown records are joined', () {
      final server = with_({
        'later': {'a': 1},
        'log': [
          {'id': 1, 'at': at(2), 'x': 1},
        ],
        'only_server': 3,
      });
      final phone = with_({
        'later': {'b': 2},
        'log': [
          {'id': 1, 'at': at(2), 'y': 2},
          {'id': 2, 'at': at(1)},
        ],
        'only_phone': null,
      });
      final m = merge(server, phone);
      expect(m.json['later'], {'a': 1, 'b': 2});
      expect(m.json['log'], [
        {'id': 2, 'at': at(1)},
        {'id': 1, 'at': at(2), 'x': 1, 'y': 2},
      ]);
      expect(m.json['only_server'], 3);
      expect(m.json.containsKey('only_phone'), isTrue);
      // Every other write path keeps them too, also a change this version can't read
      final written = with_({
        ...m.json,
        'changes': [
          {'id': 'later', 'at': at(1), 'kind': 'new'},
          {...change('a', 2).json, 'x': 1},
        ],
      }).replace(change('none', 1)).add(change('b', 3)).withValue('steps', 5);
      expect(written.json['log'], m.json['log']);
      expect(
        [for (final c in written.json['changes'] as List) ((c as Json)['id'], c['kind'], c['x'])],
        [('later', 'new', null), ('a', null, 1), ('b', null, null)],
      );
    });

    test('saved: another id: the later one whole; the same id: joined, gone stays', () {
      Json saved(String id, int day, [Json extra = const {}]) => {
        'saved': {'id': id, 'at': at(day), 'gone': null, ...extra},
      };
      final a = with_(saved('a', 1, {'why': 'reps'}));
      final b = with_(saved('b', 2));
      for (final m in [merge(a, b), merge(b, a)]) {
        expect(m.json['saved'], b.json['saved']);
      }
      final gone = with_(saved('a', 1, {'gone': 'dismissed', 'edited': at(2)}));
      final edited = with_(saved('a', 1, {'edited': at(3)}));
      for (final m in [merge(gone, edited), merge(edited, gone)]) {
        expect((m.json['saved'] as Json)['gone'], 'dismissed');
      }
      expect(merge(a, with_({'saved': null})).json['saved'], a.json['saved']);
      expect(merge(with_({'saved': null}), a).json['saved'], a.json['saved']);
    });

    test('turn: the later one', () {
      Json turn(int day, String kind) => {
        'turn': {'at': at(day), 'kind': kind},
      };
      for (final m in [
        merge(with_(turn(1, 'weight')), with_(turn(2, 'reps'))),
        merge(with_(turn(2, 'reps')), with_(turn(1, 'weight'))),
      ]) {
        expect(m.json['turn'], turn(2, 'reps')['turn']);
      }
      expect(merge(with_({'turn': null}), with_(turn(1, 'reps'))).json['turn'], isNotNull);
    });

    test('undone on either side stays undone, also against a later edit', () {
      final undone = block([change('a', 1, undone: true)]);
      final open = block([
        ProgressionChange({...change('a', 1).json, 'edited': at(9)}),
      ]);
      for (final m in [merge(open, undone), merge(undone, open)]) {
        expect(m.changes.single.undone, isTrue);
      }
    });

    test('an old copy of a change does not undo a later edit of it', () {
      withClock(Clock.fixed(now), () {
        final old = change('a', 1);
        final edited = old.withBefore({'weight': 50});
        for (final m in [
          merge(block([old]), block([edited])),
          merge(block([edited]), block([old])),
        ]) {
          expect(m.changes.single.replaced, (weight: 50, reps: 12));
        }
      });
    });

    group('a time more than a day ahead was a wrong clock and counts as the oldest', () {
      final wrong = DateTime.utc(2027, 4, 20).toIso8601String();

      test('in edited, turn, saved and the order of changes', () {
        final a = with_({
          'steps': 5,
          'edited': {'steps': wrong},
          'turn': {'at': wrong, 'kind': 'weight'},
          'saved': {'id': 'old', 'at': wrong},
          'changes': [
            {...change('w', 1).json, 'at': wrong},
          ],
        });
        final b = with_({
          'steps': 2.5,
          'edited': {'steps': at(1)},
          'turn': {'at': at(1), 'kind': 'reps'},
          'saved': {'id': 'new', 'at': at(1)},
          'changes': [change('a', 1).json],
        });
        for (final m in [merge(a, b), merge(b, a)]) {
          expect(m.json['steps'], 2.5);
          expect((m.json['turn'] as Json)['kind'], 'reps');
          expect((m.json['saved'] as Json)['id'], 'new');
          expect(ids(m.changes), ['w', 'a']);
        }
      });

      test('a day ahead is still believed, and two wrong ones keep their own order', () {
        Json steps(num value, DateTime t) => {
          'steps': value,
          'edited': {'steps': t.toIso8601String()},
        };
        final today = with_(steps(1, now));
        final near = with_(steps(2, now.add(const Duration(days: 1))));
        final far = with_(steps(3, now.add(const Duration(days: 1, seconds: 1))));
        final farther = with_(steps(4, now.add(const Duration(days: 9))));
        expect(merge(today, near).json['steps'], 2);
        expect(merge(today, far).json['steps'], 1);
        expect(merge(farther, far).json['steps'], 4);
        expect(merge(with_({'steps': 5}), far).json['steps'], 3, reason: 'never edited is older');
      });

      test('a new edit replaces it with the right time', () {
        withClock(Clock.fixed(now), () {
          final b = with_({
            'edited': {'steps': wrong},
          }).withValue('steps', 5);
          final stamp = (b.json['edited'] as Json)['steps'] as String;
          expect(DateTime.parse(stamp).isAtSameMomentAs(now), isTrue);
        });
      });
    });

    test('a stamp is always later than the one it replaces, also with the clock set back', () {
      final first = withClock(Clock.fixed(now), () => with_({}).withValue('steps', 5));
      final second = withClock(
        Clock.fixed(now.subtract(const Duration(minutes: 5))),
        () => first.withValue('steps', null),
      );
      expect(merge(first, second).json['steps'], isNull);
      expect(merge(second, first).json['steps'], isNull);
      final undone = withClock(
        Clock.fixed(DateTime.utc(2026, 4, 1, 20, 59)),
        () => change('a', 1).undo(),
      );
      expect(
        DateTime.parse(undone.json['edited'] as String).isAfter(undone.at),
        isTrue,
      );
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

    test('reps of any change in the history are no edit', () {
      expect(b.historyFor(plan(weight: 50)).startReps, 8);
      // Undone after the load was edited on the web, or only half of it sent
      final undone = block([change('a', 1, reps: 14, weight: 40, undone: true)]);
      expect(undone.historyFor(plan(reps: 14, weight: 50)).startReps, 8);
      expect(undone.historyFor(plan(reps: 13, weight: 50)).startReps, 13);
    });

    test("the start reps are never above the plan's, once no number is waiting", () {
      final high = block([change('a', 1, fromReps: 8, reps: 10)], start: 12);
      // The newest change matches the plan, the one it replaced does, and an edit back to its number
      expect(high.historyFor(plan(reps: 10, weight: 42.5)).startReps, 10);
      expect(high.historyFor(plan(reps: 8)).startReps, 8);
      expect(high.historyFor(plan(reps: 8, weight: 42.5)).startReps, 8);
      expect(high.historyFor(plan(reps: 8), settled: false).startReps, 12);
      expect(high.following(plan(reps: 8), settled: true).startReps, 8);
      expect(high.following(plan(reps: 8), settled: false).startReps, 12);
      expect(block([], start: 12).historyFor(plan(reps: 8)).startReps, 8);
    });

    test('a copied routine: the lower start counts for the offer, and is not stored', () {
      final copy = block([change('a', 1, routine: 3)], start: 12);
      expect(copy.historyFor(plan(reps: 8)).startReps, 8);
      expect(copy.following(plan(reps: 8), settled: true).startReps, 12);
    });

    test('a plan without reps is no edit', () {
      final none = PlanEntry.of(SlotEntry.fromJson(entryJson()..['repetitions_configs'] = []), 7);
      expect(b.historyFor(none).startReps, 8);
    });

    test('an undone change: before and after swap roles', () {
      final u = block([change('a', 1, undone: true)]);
      expect(ids(u.historyFor(plan()).changes), ['a'], reason: 'the undo arrived');
      expect(ids(u.historyFor(plan(weight: 42.5)).changes), isEmpty, reason: 'it did not');
      final two = block([
        change('a', 1, reps: 10, undone: true),
        change('b', 2, fromReps: 10, fromWeight: 42.5, reps: 9, weight: 45, undone: true),
      ]);
      expect(two.historyFor(plan()).startReps, 8, reason: 'both undone, no edit');
      expect(two.historyFor(plan(reps: 11)).startReps, 11);
    });

    test('a copied routine: only the changes naming another routine go, the start stays', () {
      final c = block([change('a', 1, routine: 3), change('b', 2)]);
      final h = c.historyFor(plan(weight: 42.5));
      expect(ids(h.changes), ['b']);
      expect(h.startReps, 8);
    });
  });

  group("the units are the plan's", () {
    final kg = block([change('a', 1)], extra: {'weight_unit': 'kg', 'rep_unit': 'reps'});

    test('changed there: they follow, stamped, and no number is converted', () {
      final now = kg.following(plan(weight: 42.5, weightUnit: 2, repUnit: 3), settled: true);
      expect((now.json['weight_unit'], now.json['rep_unit']), ('lb', 3));
      expect((now.json['edited'] as Map).keys, containsAll(['weight_unit', 'rep_unit']));
      expect(now.json['changes'], kg.json['changes']);
      expect(now.startReps, 8);
    });

    test('the same, not named by the plan, or not stored before: nothing to write', () {
      expect(identical(kg.following(plan(weight: 42.5), settled: true), kg), isTrue);
      expect(
        identical(kg.following(plan(weight: 42.5, weightUnit: null), settled: true), kg),
        isTrue,
      );
      final lb = block([change('a', 1)], extra: {'weight_unit': 'lb'});
      expect(
        identical(lb.following(plan(weight: 42.5, weightUnit: null), settled: true), lb),
        isTrue,
      );
      final old = block([change('a', 1)]);
      expect(
        identical(old.following(plan(weight: 42.5, weightUnit: 2), settled: true), old),
        isTrue,
      );
    });

    test("a copied routine's stay until its first own change", () {
      final copy = block([change('a', 1, routine: 3)], extra: {'weight_unit': 'kg'});
      expect(identical(copy.following(plan(weightUnit: 2), settled: true), copy), isTrue);
    });
  });
}
