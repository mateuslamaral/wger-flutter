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

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/exceptions/http_exception.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/lamaral/gym_ui/progression/logout_warning.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';

import '../../../helpers/fake_connectivity.dart';
import 'harness.dart';

const _reps = 'repetitions-config/101';
const _load = 'weight-config/103';

void main() {
  installFakeConnectivity();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  Future<ProgressionHarness> start(
    FakeWger server, {
    bool online = true,
    AuthState? auth,
  }) async {
    final h = ProgressionHarness(server, online: online, auth: auth);
    await h.settle();
    await h.load();
    return h;
  }

  List<String> paths(FakeWger s) => [for (final (p, _) in s.writes) p];

  /// Two days ago, for a change with a later one on top.
  Future<T> earlier<T>(Future<T> Function() f) =>
      withClock(Clock.fixed(DateTime.now().subtract(const Duration(days: 2))), f);

  /// Plan 12 × 40 with start reps 8 already stored.
  FakeWger withStart() => FakeWger([
    entryJson(
      config: {
        'other': {'a': 1},
        'freya': {'v': 1, 'exercise': 4, 'start_reps': 8, 'steps': 2.5, 'changes': <Object?>[]},
      },
    ),
  ]);

  /// Starts at 10 × 42,5: both numbers change.
  final heavier = [set(10, 42.5)];

  group('sending', () {
    test('loading and offering write nothing', () async {
      final h = await start(withStart());
      expect(await h.offer(heavier), isNotNull);
      await h.settle();
      expect(h.server.writes, isEmpty);
    });

    test('heavier: history, then reps, then load; only what changes', () async {
      final h = await start(withStart());
      final id = await h.take(heavier);
      expect(paths(h.server), ['slot-entry/1', _reps, _load]);
      expect(h.server.writes[1].$2, {'value': 10});
      expect(h.server.writes[2].$2, {'value': 42.5});
      final config = h.server.writes[0].$2;
      expect(config.keys, ['config']);
      expect(config['config']['other'], {'a': 1});
      final freya = config['config']['freya'] as Json;
      expect((freya['v'], freya['exercise'], freya['start_reps'], freya['steps']), (1, 4, 8, 2.5));
      final change = (freya['changes'] as List).single as Json;
      expect(DateTime.tryParse(change.remove('at') as String), isNotNull);
      expect(change, {
        'id': id,
        'session': 's1',
        'routine': 7,
        'set_nr': 1,
        'before': {'weight': 40, 'reps': 12, 'sets': 3, 'start_reps': 8},
        'after': {'weight': 42.5, 'reps': 10, 'sets': 3, 'start_reps': 8},
        'done': {'weight': 42.5, 'reps': 10},
        'source': 'hand',
        'suggestion_id': null,
        'undone': false,
      });
      expect(await h.progression.unsentCount(), 0);
      expect(h.shown(1), (10, 42.5));
    });

    test('lighter: one number; a first change stores the start reps and units', () async {
      final h = await start(FakeWger([entryJson()]));
      await h.take([set(12, 35)]);
      expect(paths(h.server), ['slot-entry/1', _load]);
      final f = h.server.freya(1)!;
      expect((f['start_reps'], f['weight_unit'], f['rep_unit']), (12, 'kg', 'reps'));
    });

    test('the new target shows at once, before the server has it', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take(heavier);
      expect(h.shown(1), (10, 42.5));
      expect(h.words(1), '3 Sets, 10 × 42.5 kg @ 2 RiR 120s rest');
      expect((h.plan(1).reps, h.plan(1).weight), (10, 42.5));
      expect(await h.progression.unsentCount(), 1);
    });

    test('offline, a restart, then online: sent once, and shown all the time', () async {
      final server = withStart();
      final a = await start(server);
      a.online(false);
      await a.take(heavier);
      a.container.dispose();

      server.offline = false;
      final b = await start(server, online: false);
      expect(b.shown(1), (10, 42.5));
      expect(server.writes, isEmpty);
      b.online(true);
      await b.settle();
      expect(paths(server), ['slot-entry/1', _reps, _load]);
      expect(b.shown(1), (10, 42.5));
    });

    test(
      'a break after the first number: never harder than either, and only the rest is resent',
      () async {
        final server = withStart();
        final h = await start(server);
        server.beforeWrite = (p, _) => p == _load ? throw http.ClientException('gone') : null;
        await h.take(heavier);
        expect((server.repsOf(1), server.weightOf(1)), (10, 40));
        expect(await h.progression.unsentCount(), 1);
        server
          ..beforeWrite = null
          ..writes.clear();
        await h.progression.send();
        expect(paths(server), [_load]);
        expect(await h.progression.unsentCount(), 0);
      },
    );

    test('a lost reply: read again, not written twice', () async {
      final server = withStart();
      final h = await start(server);
      server.afterWrite = (p) => p == _load ? throw http.ClientException('gone') : null;
      await h.take(heavier);
      expect(await h.progression.unsentCount(), 1);
      server
        ..afterWrite = null
        ..writes.clear();
      await h.progression.send();
      expect(server.writes, isEmpty);
      expect(await h.progression.unsentCount(), 0);
    });

    test('a load that began before the write does not bring the old target back', () async {
      final server = withStart();
      final h = await start(server);
      final gate = Completer<void>();
      final reading = Completer<void>();
      h.online(false);
      await h.take(heavier);
      server
        ..offline = false
        ..duringRead = () {
          server.duringRead = null;
          reading.complete();
          return gate.future;
        };
      final slow = h.container.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(7);
      await reading.future;
      h.online(true);
      await h.settle();
      gate.complete();
      await slow;
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (10, 42.5));
      expect(h.shown(1), (10, 42.5));
    });

    test('the same when the history had already arrived before the break', () async {
      final server = withStart();
      final h = await start(server);
      server.beforeWrite = (p, _) => p == _load ? throw http.ClientException('gone') : null;
      await h.take([set(12, 42.5)]);
      server.beforeWrite = null;
      final gate = Completer<void>();
      final reading = Completer<void>();
      server.duringRead = () {
        server.duringRead = null;
        reading.complete();
        return gate.future;
      };
      final slow = h.container.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(7);
      await reading.future;
      final sent = h.progression.send();
      await h.settle();
      gate.complete();
      await Future.wait([slow, sent]);
      await h.settle();
      expect(server.weightOf(1), 42.5);
      expect(h.shown(1), (12, 42.5));
    });

    test('days that are older than the structure are loaded again', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      await h.take([set(12, 42.5)]);
      server.oldDays = true;
      h.online(true);
      await h.settle();
      expect(h.plan(1).weight, 42.5);
      expect(h.shown(1), (12, 42.5));
    });

    test('split in two entries: both change, under one id, counted once', () async {
      final h = await start(FakeWger([entryJson(sets: 1), entryJson(id: 2, sets: 2)]));
      h.online(false);
      final id = await h.take([set(12, 42.5, entry: 2)]);
      expect(await h.progression.unsentCount(), 1);
      h.online(true);
      await h.settle();
      expect((h.server.weightOf(1), h.server.weightOf(2)), (42.5, 42.5));
      expect((h.server.changes(1).single['id'], h.server.changes(2).single['id']), (id, id));
      expect(await h.progression.undo(id), isTrue);
      await h.settle();
      expect((h.server.weightOf(1), h.server.weightOf(2)), (40, 40));
    });

    test('an exercise changed or removed meanwhile: dropped, nothing written', () async {
      for (final gone in [true, false]) {
        SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
        final server = withStart();
        final h = await start(server);
        h.online(false);
        await h.take(heavier);
        gone ? server.entries = [entryJson(id: 2)] : server.entry(1)['exercise'] = 9;
        h.online(true);
        await h.settle();
        expect(server.writes, isEmpty);
        expect(await h.progression.unsentCount(), 0);
      }
    });

    test('a load that fails deletes nothing', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      await h.take(heavier);
      server
        ..offline = false
        ..readStatus = 403;
      await expectLater(h.load(), throwsA(anything));
      expect(await h.progression.unsentCount(), 1);
      expect(h.shown(1), (10, 42.5));
    });

    test('a block of a newer app version is not touched, and nothing is offered', () async {
      final server = withStart();
      server.freya(1)!['v'] = 2;
      final h = await start(server);
      expect(await h.offer(heavier), isNull);
    });
  });

  group('the offer', () {
    test(
      'stays until the tap with new numbers, then is gone that day, also after a restart',
      () async {
        final server = withStart();
        final h = await start(server);
        expect((await h.offer(heavier))!.reps, 10);
        expect((await h.offer([...heavier, set(9, 42.5)]))!.reps, 9);
        await h.take([...heavier, set(9, 42.5)]);
        final later = [...heavier, set(9, 42.5), set(9, 45)];
        expect(await h.offer(later), isNull);
        h.container.dispose();
        final b = await start(server);
        expect(await b.offer(later), isNull);
        expect(await b.offer([set(9, 45, session: 's2')]), isNull, reason: 'same day');
        await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 2))), () async {
          expect(await b.offer([set(9, 45)]), isNull, reason: 'the same workout, past midnight');
        });
        await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 2))), () async {
          expect((await b.offer([set(9, 45, session: 's2')]))!.weight, 45);
        });
      },
    );

    test('a second tap on the same card changes nothing', () async {
      final h = await start(withStart());
      final o = (await h.offer(heavier))!;
      final ids = await Future.wait([h.progression.accept(o), h.progression.accept(o)]);
      await h.settle();
      expect(ids.nonNulls, hasLength(1));
      expect(h.server.changes(1), hasLength(1));
    });

    test('a swapped set never offers, also after a restart', () async {
      final server = withStart();
      final h = await start(server);
      expect(await h.offer([set(10, 42.5, exercise: 9)]), isNull);
      h.container.dispose();
      final b = await start(server);
      expect(await b.offer([set(10, 42.5, exercise: 9)]), isNull);
      expect(server.writes, isEmpty);
    });

    test('under the start reps: only once the exercise is known not to be a free press', () async {
      final server = withStart();
      final h = await start(server);
      expect(await h.offer([set(7, 42.5)]), isNull, reason: 'not asked yet');
      server.freya(1)!['free_press'] = false;
      await h.load();
      expect((await h.offer([set(7, 42.5)]))!.reps, 8);
      server.freya(1)!['free_press'] = true;
      server.freya(1)!['edited'] = {'free_press': DateTime.now().toIso8601String()};
      await h.load();
      expect(await h.offer([set(7, 42.5)]), isNull);
    });

    test('reps edited on the web after a change are the new start', () async {
      final server = withStart();
      final h = await start(server);
      await h.take(heavier);
      server.setValue(1, 'repetitions_configs', 6);
      await h.load();
      await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 2))), () async {
        final o = await h.offer([set(6, 45, session: 's2')]);
        expect((o!.startReps, o.reps, o.weight), (6, null, 45));
      });
    });
  });

  group('undo', () {
    test('before anything was tried: gone without a request, the old target is back', () async {
      final h = await start(withStart());
      h.online(false);
      final id = await h.take(heavier);
      expect(await h.progression.undo(id), isTrue);
      await h.settle();
      expect(h.shown(1), (12, 40));
      expect(h.words(1), '3 Sets, 12 × 40 kg @ 2 RiR 120s rest');
      expect(await h.progression.unsentCount(), 0);
      h.online(true);
      await h.settle();
      expect(h.server.writes, isEmpty);
      expect(h.shown(1), (12, 40));
      expect((await h.offer(heavier))!.weight, 42.5, reason: 'as if never tapped');
    });

    test('an old undo does not touch the same number set on the web later', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      await h.progression.undo(await h.take(heavier));
      server
        ..setValue(1, 'weight_configs', 42.5)
        ..setValue(1, 'repetitions_configs', 10);
      h.online(true);
      await h.load();
      h.online(false);
      h.online(true);
      await h.settle();
      expect(h.shown(1), (10, 42.5));
    });

    test('nor does it when another exercise changes later', () async {
      final server = FakeWger([entryJson(), entryJson(id: 2, slot: 2, exercise: 6)]);
      final h = await start(server);
      h.online(false);
      await h.progression.undo(await h.take([set(12, 42.5)]));
      server
        ..offline = false
        ..setValue(1, 'weight_configs', 42.5);
      await h.load();
      await h.take([set(12, 45, entry: 2, exercise: 6)]);
      expect(h.shown(1), (12, 42.5));
      expect(h.shown(2), (12, 45));
    });

    test('after sending: load, then reps, and the change stays, marked undone', () async {
      final h = await start(withStart());
      final id = await h.take(heavier);
      h.server.writes.clear();
      expect(await h.progression.undo(id), isTrue);
      expect(h.shown(1), (12, 40));
      await h.settle();
      expect(paths(h.server), ['slot-entry/1', _load, _reps]);
      expect((h.server.repsOf(1), h.server.weightOf(1)), (12, 40));
      expect(h.server.changes(1).single['undone'], isTrue);
      expect(await h.progression.undo(id), isFalse);
      expect((await h.offer(heavier))!.weight, 42.5, reason: 'the tap was taken back');
      // An old copy written back by the website doesn't bring it back
      h.server.changes(1).single['undone'] = false;
      await h.load();
      expect(h.server.changes(1).single['undone'], isTrue);
    });

    test("puts back the plan's stored number, not the rounded one on the screen", () async {
      final h = await start(FakeWger([entryJson(weight: 41)]));
      expect(h.shown(1), (12, 40));
      final id = await h.take([set(12, 42.5)]);
      expect(h.server.weightOf(1), 42.5);
      await h.progression.undo(id);
      await h.settle();
      expect(h.server.weightOf(1), 41);
    });

    test('sending and undoing keep the keys of a later version on the server', () async {
      final server = withStart();
      server.freya(1)!['pushes'] = [
        {'id': 'p', 'rir_est': 2},
      ];
      final h = await start(server);
      final id = await h.take(heavier);
      server.changes(1).single['later'] = 1;
      await h.load();
      await h.progression.undo(id);
      await h.settle();
      expect(server.freya(1)!['pushes'], [
        {'id': 'p', 'rir_est': 2},
      ]);
      expect(server.changes(1).single['later'], 1);
      expect(server.changes(1).single['undone'], isTrue);
    });

    test('leaves the start reps alone, also with an earlier change', () async {
      final server = withStart();
      server.freya(1)!['changes'] = [
        {
          'id': 'z',
          'at': '2026-04-01T18:00:00.000-03:00',
          'routine': 7,
          'before': {'weight': 37.5, 'reps': 14},
          'after': {'weight': 40, 'reps': 12},
        },
      ];
      final h = await start(server);
      final id = await h.take(heavier);
      await h.progression.undo(id);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 40));
      expect(server.freya(1)!['start_reps'], 8);
      expect((await h.offer([set(10, 45)]))!.startReps, 8);
    });

    test(
      'of a change that only reached the history: undone there too, then the one below',
      () async {
        final server = withStart();
        final h = await start(server);
        h.online(false);
        final a = await earlier(() => h.take(heavier));
        final b = await h.take([set(10, 45, session: 's2')], session: 's2');
        server.beforeWrite = (p, _) => p == _reps ? throw http.ClientException('gone') : null;
        h.online(true);
        await h.settle();
        expect(server.changes(1), hasLength(2));
        expect(await h.progression.undo(b), isTrue);
        expect(h.shown(1), (10, 42.5));
        expect(await h.progression.undo(a), isTrue);
        expect(h.shown(1), (12, 40));
        server.beforeWrite = null;
        await h.progression.send();
        await h.settle();
        expect([for (final c in server.changes(1)) c['undone']], [true, true]);
        expect((server.repsOf(1), server.weightOf(1)), (12, 40));
        expect(await h.progression.problemsOf(7), isEmpty);
        expect(await h.progression.undo(b), isFalse);
      },
    );

    test('in a routine and its copy: only the one it was made in changes', () async {
      final server = withStart();
      final h = await start(server);
      final id = await h.take(heavier);
      final data = await h.stored();
      final original = data.blocks.single;
      // The copy's block, from an earlier load of that routine
      await h.store(data.withBlock(99, 8, original.block));
      h.container.dispose();
      final b = await start(server);
      expect(await b.progression.undo(id), isTrue);
      await b.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 40));
      final after = await b.stored();
      expect(after.jobs, isEmpty);
      expect(after.blockOf(99, 4)!.json, original.block.json);
    });

    test('after the load was edited on the web: the start reps stay', () async {
      final server = withStart();
      final h = await start(server);
      final id = await h.take([set(14, 40)]);
      server.setValue(1, 'weight_configs', 50);
      await h.load();
      expect(await h.progression.undo(id), isTrue);
      await h.settle();
      await h.load();
      expect(server.repsOf(1), 12);
      expect(server.freya(1)!['start_reps'], 8);
    });

    test('of two sent changes, one after the other', () async {
      final server = withStart();
      final h = await start(server);
      final a = await earlier(() => h.take(heavier));
      final b = await h.take([set(9, 45, session: 's2')], session: 's2');
      expect(await h.progression.undo(a), isFalse, reason: 'the later one stands on it');
      h.online(false);
      expect(await h.progression.undo(b), isTrue);
      expect(await h.progression.undo(a), isTrue);
      expect(h.shown(1), (12, 40));
      h.online(true);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 40));
      expect(server.freya(1)!['start_reps'], 8);
    });

    test('of a change whose sending was tried: the server is checked and put back', () async {
      final server = withStart();
      final h = await start(server);
      server.afterWrite = (p) => p == _load ? throw http.ClientException('gone') : null;
      final id = await h.take(heavier);
      server.afterWrite = null;
      expect((server.repsOf(1), server.weightOf(1)), (10, 42.5));
      expect(await h.progression.undo(id), isTrue);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 40));
      expect(h.shown(1), (12, 40));
    });

    test('while it is being sent: what arrived is put back', () async {
      final server = withStart();
      final h = await start(server);
      late String id;
      Future<bool>? undone;
      server.beforeWrite = (p, _) {
        if (p == _reps) {
          id = server.changes(1).single['id'] as String;
          undone ??= h.progression.undo(id);
        }
      };
      await h.take(heavier);
      expect(await undone, isTrue);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 40));
      expect(server.changes(1).single['undone'], isTrue);
      expect(await h.progression.unsentCount(), 0);
    });
  });

  group('changed elsewhere', () {
    Future<(ProgressionHarness, String)> conflict() async {
      final h = await start(withStart());
      h.online(false);
      final id = await h.take(heavier);
      h.server.setValue(1, 'weight_configs', 50);
      h.online(true);
      await h.settle();
      return (h, id);
    }

    test('nothing is written, not even the number that still matched', () async {
      final (h, id) = await conflict();
      expect(h.server.writes, isEmpty);
      expect((await h.progression.problemsOf(7)).single.changeId, id);
      expect(h.shown(1), (12, 50));
      expect(await h.offer([set(12, 55)]), isNull);
    });

    test('a load shows the other number, also before sending is tried', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take([set(12, 42.5)]);
      h.server
        ..offline = false
        ..setValue(1, 'weight_configs', 50);
      await h.load();
      expect(h.shown(1), (12, 50));
    });

    for (final reload in [true, false]) {
      test('more repetitions waiting behind the load: neither shows (reload: $reload)', () async {
        final h = await start(withStart());
        h.online(false);
        final a = await earlier(() => h.take([set(12, 42.5)]));
        await h.take([set(13, 42.5, session: 's2')], session: 's2');
        expect(h.shown(1), (13, 42.5));
        h.server.setValue(1, 'weight_configs', 50);
        var reads = 0;
        h.server.duringRead = () async {
          if (!reload && ++reads > 1) {
            throw http.ClientException('gone again');
          }
        };
        h.online(true);
        await h.settle();
        expect(h.server.writes, isEmpty);
        expect(h.shown(1), (12, 50));
        h.server.duringRead = null;
        await h.progression.dismissConflict(a);
        await h.progression.send(); // after the reload that is still being tried
        await h.settle();
        expect((h.server.repsOf(1), h.server.weightOf(1)), (13, 50), reason: 'its own change');
        expect(h.shown(1), (13, 50));
      });
    }

    test('dismissed: the other number stays', () async {
      final (h, id) = await conflict();
      await h.progression.dismissConflict(id);
      await h.settle();
      expect((h.server.repsOf(1), h.server.weightOf(1)), (12, 50));
      expect(await h.progression.problemsOf(7), isEmpty);
      expect(h.shown(1), (12, 50));
    });

    test('dismissed after one number was written: it is put back', () async {
      final server = withStart();
      final h = await start(server);
      server.beforeWrite = (p, _) => p == _load ? throw http.ClientException('gone') : null;
      final id = await h.take(heavier);
      server
        ..beforeWrite = null
        ..setValue(1, 'weight_configs', 50);
      await h.progression.send();
      await h.settle();
      expect((server.repsOf(1), (await h.progression.problemsOf(7)).length), (10, 1));
      await h.progression.dismissConflict(id);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (12, 50));
    });

    test('in one of two entries: dismissing puts the other back too', () async {
      final server = FakeWger([entryJson(sets: 1), entryJson(id: 2, sets: 2)]);
      final h = await start(server);
      h.online(false);
      final id = await h.take([set(12, 42.5)]);
      server.setValue(1, 'weight_configs', 50);
      h.online(true);
      await h.settle();
      expect((server.weightOf(1), server.weightOf(2)), (50, 42.5));
      await h.progression.dismissConflict(id);
      await h.settle();
      expect((server.weightOf(1), server.weightOf(2)), (50, 40));
      expect(await h.progression.undo(id), isFalse);
    });

    test('in one of two entries with two changes waiting: both go from the other', () async {
      final server = FakeWger([entryJson(sets: 1), entryJson(id: 2, sets: 2)]);
      final h = await start(server);
      h.online(false);
      final a = await earlier(() => h.take([set(12, 42.5)]));
      final b = await h.take([set(12, 45, session: 's2')], session: 's2');
      server.setValue(1, 'weight_configs', 50);
      h.online(true);
      await h.settle();
      await h.progression.dismissConflict(a);
      await h.settle();
      await h.progression.dismissConflict(b);
      await h.settle();
      expect((server.weightOf(1), server.weightOf(2)), (50, 40));
      expect(await h.progression.problemsOf(7), isEmpty);
    });

    test(
      'a recreated number can be used anyway; one with progression rules only dismissed',
      () async {
        final (h, id) = await conflict();
        ((h.server.entry(1)['weight_configs'] as List).single as Json)['id'] = 555;
        expect(await h.progression.overwriteConflict(id), isTrue);
        await h.settle();
        expect(
          (await h.progression.problemsOf(7)).single.canOverwrite,
          isTrue,
          reason: 'asks again, new row',
        );
        expect(await h.progression.overwriteConflict(id), isTrue);
        await h.settle();
        expect((h.server.repsOf(1), h.server.weightOf(1)), (10, 42.5));

        SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
        final server = withStart();
        final b = await start(server);
        b.online(false);
        final second = await b.take(heavier);
        final rows = server.entry(1)['weight_configs'] as List;
        rows.add({...rows.single as Json, 'id': 777, 'iteration': 2, 'operation': '+'});
        b.online(true);
        await b.settle();
        expect((await b.progression.problemsOf(7)).single.canOverwrite, isFalse);
        expect(await b.progression.overwriteConflict(second), isFalse);
        await b.progression.dismissConflict(second);
        await b.settle();
        expect(await b.progression.problemsOf(7), isEmpty);
      },
    );

    test('used anyway: written, and an undo goes back to the other number', () async {
      final (h, id) = await conflict();
      await h.progression.overwriteConflict(id);
      await h.settle();
      expect((h.server.repsOf(1), h.server.weightOf(1)), (10, 42.5));
      expect(await h.progression.undo(id), isTrue);
      await h.settle();
      expect((h.server.repsOf(1), h.server.weightOf(1)), (12, 50));
    });
  });

  group('the account', () {
    test('a confirmed logout deletes the queue and the copies', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take(heavier);
      h.progression.signingOut();
      h.emitAuth(const AuthState());
      await h.settle();
      expect(await SharedPreferencesAsync().getKeys(), isEmpty);
    });

    test('a load that began under another account is not stored under this one', () async {
      final server = withStart();
      server.freya(1)!['changes'] = [
        {
          'id': 'a',
          'at': '2026-04-01T18:00:00.000-03:00',
          'routine': 7,
          'before': {'weight': 37.5, 'reps': 12},
          'after': {'weight': 40, 'reps': 12},
        },
      ];
      final h = ProgressionHarness(server);
      await h.settle();
      final gate = Completer<void>();
      server.duringRead = () => gate.future;
      final slow = h.container.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(7);
      await h.settle();
      h.emitAuth(signedIn(user: 2));
      await h.settle();
      gate.complete();
      await slow;
      await h.settle();
      expect(await SharedPreferencesAsync().getKeys(), isEmpty);
    });

    test('a queue that could not be read is not written over', () async {
      final server = withStart();
      final a = await start(server);
      a.online(false);
      await a.take(heavier);
      a.container.dispose();
      server.offline = false;
      final b = ProgressionHarness(server, online: false, unreadable: true);
      await b.settle();
      await b.load();
      expect(await b.offer([set(10, 45)]), isNull);
      expect(await b.progression.unsentCount(), isNull, reason: 'the logout still warns');
      b.container.dispose();
      final c = await start(server, online: false);
      expect(await c.progression.unsentCount(), 1);
    });

    test('answering a conflict after the session ended does nothing', () async {
      final h = await start(withStart());
      h.online(false);
      final id = await h.take(heavier);
      h.emitAuth(const AuthState(sessionExpired: true));
      await h.settle();
      expect(await h.progression.overwriteConflict(id), isFalse);
      await h.progression.dismissConflict(id);
      expect(await h.progression.undo(id), isFalse);
    });

    test('a session that expires after a cancelled logout still keeps them', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take(heavier);
      h.progression.signingOut();
      h.emitAuth(const AuthState(sessionExpired: true));
      await h.settle();
      expect(await SharedPreferencesAsync().getKeys(), hasLength(1));
    });

    test('an expired session keeps them for the same account, not for another', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take(heavier);
      h.emitAuth(const AuthState(sessionExpired: true));
      await h.settle();
      expect(await h.progression.unsentCount(), 0);
      h.emitAuth(signedIn(user: 2));
      h.online(true);
      await h.settle();
      expect(await h.progression.unsentCount(), 0);
      expect(h.server.writes, isEmpty);
      h.emitAuth(signedIn());
      await h.settle();
      expect(h.server.weightOf(1), 42.5);
    });

    test('a session ended while sending: nothing more is written', () async {
      final server = withStart();
      final h = await start(server);
      server.beforeWrite = (p, _) =>
          p == _reps ? h.emitAuth(const AuthState(sessionExpired: true)) : null;
      await h.take(heavier);
      await h.settle();
      expect(paths(server), ['slot-entry/1', _reps]);
    });

    testWidgets('logout warns with the count; Cancelar keeps everything', (tester) async {
      final server = withStart();
      late ProgressionHarness h;
      await tester.runAsync(() async {
        h = ProgressionHarness(server);
        await h.settle();
        await h.load();
        h.online(false);
        await h.take(heavier);
      });
      bool? result;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () async => result = await freyaConfirmUnsentTargets(context, ref),
                child: const Text('sair'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('sair'));
      await tester.runAsync(h.settle);
      await tester.pumpAndSettle();
      expect(find.text("1 weight or reps change wasn't sent and will be deleted."), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      await tester.tap(find.text('sair'));
      await tester.runAsync(h.settle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out anyway'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(
        await tester.runAsync(h.progression.unsentCount),
        1,
        reason: 'deleted at the logout itself',
      );
    });
  });

  group('the history on the server', () {
    test('an old copy written back by the website is repaired, and the start reps stay', () async {
      final server = withStart();
      final h = await start(server);
      await earlier(() => h.take(heavier));
      final old = Map<String, dynamic>.of(server.freya(1)!);
      await h.take([set(9, 45, session: 's2')], session: 's2');
      expect((server.repsOf(1), server.weightOf(1)), (9, 45));
      server.entry(1)['config'] = {'freya': old};
      await h.load();
      expect(server.changes(1), hasLength(2));
      expect(server.freya(1)!['start_reps'], 8);
    });

    test('reps edited on the web: the new start, stored with a stamp by the next load', () async {
      final server = withStart();
      final h = await start(server);
      await earlier(() => h.take(heavier));
      final old = Map<String, dynamic>.of(server.freya(1)!);
      server
        ..setValue(1, 'repetitions_configs', 6)
        ..writes.clear();
      await h.load();
      expect(paths(server), ['slot-entry/1']);
      expect(server.freya(1)!['start_reps'], 6);
      expect((server.freya(1)!['edited'] as Json).keys, ['start_reps']);
      await h.load();
      expect(paths(server), ['slot-entry/1'], reason: 'once');
      // The website writes its old copy back
      server.entry(1)['config'] = {'freya': old};
      await h.load();
      expect(server.freya(1)!['start_reps'], 6);
      await h.take([set(6, 45, session: 's2')], session: 's2');
      expect(server.freya(1)!['start_reps'], 6);
    });

    test(
      'reps edited on the web, and offline before that is stored: still the new start',
      () async {
        final server = withStart();
        final h = await start(server);
        await earlier(() => h.take(heavier));
        server.setValue(1, 'repetitions_configs', 6);
        // The load gets through, the look before storing does not
        server.duringRead = () async {
          server.duringRead = () async => throw http.ClientException('gone');
        };
        await h.load();
        expect(server.freya(1)!['start_reps'], 8);
        expect((await h.offer([set(6, 45, session: 's2')]))!.startReps, 6);
        await h.take([set(6, 45, session: 's2')], session: 's2');
        server.duringRead = null;
        await h.progression.send();
        await h.settle();
        expect((server.repsOf(1), server.weightOf(1)), (6, 45));
        expect(server.freya(1)!['start_reps'], 6);
      },
    );

    test('reps edited on the web and written over anyway are the new start', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      final id = await h.take(heavier);
      server.setValue(1, 'repetitions_configs', 6);
      h.online(true);
      await h.settle();
      expect(await h.progression.overwriteConflict(id), isTrue);
      await h.settle();
      expect(server.repsOf(1), 10);
      expect(server.freya(1)!['start_reps'], 6);
    });

    test('higher reps written over with lower ones: the start is not above the plan', () async {
      final server = withStart();
      final h = await start(server);
      await earlier(() => h.take([set(14, 40)]));
      h.online(false);
      final id = await h.take([set(10, 42.5, session: 's2')], session: 's2');
      server.setValue(1, 'repetitions_configs', 13);
      h.online(true);
      await h.settle();
      expect(await h.progression.overwriteConflict(id), isTrue);
      await h.settle();
      expect(server.repsOf(1), 10);
      expect(server.freya(1)!['start_reps'], 10);
      expect(paths(server).where((p) => p == 'slot-entry/1'), hasLength(2), reason: 'stored once');
    });

    test('reps edited up on the web, then back down: the start follows down', () async {
      final server = FakeWger([
        entryJson(
          reps: 8,
          config: {
            'freya': {'v': 1, 'exercise': 4, 'start_reps': 8, 'changes': <Object?>[]},
          },
        ),
      ]);
      final h = await start(server);
      await earlier(() => h.take([set(10, 40)]));
      server.setValue(1, 'repetitions_configs', 12);
      await h.load();
      expect(server.freya(1)!['start_reps'], 12);
      server.setValue(1, 'repetitions_configs', 8);
      await h.load();
      expect(server.freya(1)!['start_reps'], 8);
      final writes = server.writes.length;
      await h.load();
      expect(server.writes, hasLength(writes), reason: 'once');
      expect((await h.offer([set(10, 42.5, session: 's2')]))!.reps, 10);
    });

    test(
      'a copied routine: its lower start is used at once and stored with the next tap',
      () async {
        final server = FakeWger([
          entryJson(
            reps: 8,
            config: {
              'freya': {
                'v': 1,
                'exercise': 4,
                'start_reps': 12,
                'changes': [
                  {
                    'id': 'z',
                    'at': '2026-04-01T18:00:00.000-03:00',
                    'routine': 3,
                    'before': {'weight': 40, 'reps': 12},
                    'after': {'weight': 40, 'reps': 14},
                  },
                ],
              },
            },
          ),
        ]);
        final h = await start(server);
        final sets = [set(10, 42.5)];
        final offer = (await h.offer(sets))!;
        expect((offer.startReps, offer.reps), (8, 10));
        await h.load();
        expect(server.writes, isEmpty);
        await h.take(sets);
        expect(server.freya(1)!['start_reps'], 8);
      },
    );

    test('a load written over anyway leaves the start reps alone', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      final id = await h.take(heavier);
      server.setValue(1, 'weight_configs', 50);
      h.online(true);
      await h.settle();
      expect(await h.progression.overwriteConflict(id), isTrue);
      await h.settle();
      expect(server.weightOf(1), 42.5);
      expect(server.freya(1)!['start_reps'], 8);
      expect(server.freya(1)!['edited'], isNull);
    });

    test('an edit seen in a load is checked again before it is stored', () async {
      final server = withStart();
      final h = await start(server);
      await h.take(heavier);
      server
        ..writes.clear()
        ..setValue(1, 'repetitions_configs', 6)
        // This load still answers 6
        ..duringRead = () async => server.setValue(1, 'repetitions_configs', 10);
      await h.load();
      expect(server.writes, isEmpty);
      expect(server.freya(1)!['start_reps'], 8);
      expect(h.shown(1), (10, 42.5));
    });

    test('undoing a change made with a wrong clock leaves the start reps alone', () async {
      final server = withStart();
      final h = await start(server);
      await withClock(
        Clock.fixed(DateTime.now().add(const Duration(days: 300))),
        () => h.take(heavier),
      );
      await h.load();
      final b = await h.take([set(9, 45, session: 's2')], session: 's2');
      await h.load();
      expect(server.freya(1)!['start_reps'], 8);
      expect(await h.progression.undo(b), isTrue);
      await h.settle();
      expect((server.repsOf(1), server.weightOf(1)), (10, 42.5));
      expect(server.freya(1)!['start_reps'], 8);
    });

    test('an old copy written back twice in one run is repaired twice', () async {
      final server = withStart();
      final h = await start(server);
      final old = server.entry(1)['config'];
      await h.take(heavier);
      for (var i = 0; i < 2; i++) {
        server.entry(1)['config'] = old;
        await h.load();
        expect(server.changes(1), hasLength(1));
      }
    });

    test("a block of a later app does not replace the phone's copy", () async {
      final server = withStart();
      final h = await start(server);
      await h.take(heavier);
      await h.load();
      final kept = (await h.stored()).toJson();
      server.freya(1)!['v'] = 2;
      server.writes.clear();
      await h.load();
      expect((await h.stored()).toJson(), kept);
      expect(server.writes, isEmpty);
    });

    test('a broken block does not stop the other exercises', () async {
      final server = FakeWger([
        entryJson(
          config: {
            'freya': {
              'v': 1,
              'exercise': 4,
              'start_reps': 'x',
              'edited': 3,
              'changes': [
                {'id': 'a', 'at': 7, 'routine': '7', 'before': <String, dynamic>{}, 'after': 1},
                5,
              ],
            },
          },
        ),
        entryJson(id: 2, slot: 2, exercise: 5),
      ]);
      final h = await start(server);
      server.entry(2)['config'] = {
        'freya': {'v': 1, 'exercise': 5, 'start_reps': 6, 'changes': <Object?>[]},
      };
      await h.load();
      expect((await h.stored()).blockOf(2, 5)!.startReps, 6);
      expect(await h.offer([set(14, 40)]), isNotNull);
    });

    test('a server that does not keep it is written to once, not after every load', () async {
      final server = withStart();
      final h = await start(server);
      await h.take(heavier);
      server
        ..writes.clear()
        ..entry(1)['config'] = null
        ..afterWrite = (_) => server.entry(1)['config'] = null;
      for (var i = 0; i < 4; i++) {
        await h.load();
      }
      expect(paths(server), ['slot-entry/1']);
    });

    test('something else in config: the numbers go, config stays', () async {
      final server = FakeWger([entryJson()]);
      final h = await start(server);
      h.online(false);
      await h.take([set(12, 42.5)]);
      server.entry(1)['config'] = 'text';
      h.online(true);
      await h.settle();
      await h.load();
      expect(paths(server), [_load]);
      expect(server.entry(1)['config'], 'text');
    });

    test(
      'a block of a later app: nothing is offered, undone or written until the update',
      () async {
        final server = withStart();
        final h = await start(server);
        await earlier(() => h.take(heavier));
        h.online(false);
        final id = await h.take([set(9, 45, session: 's2')], session: 's2');
        final known = server.freya(1)!;
        final later = {...known, 'v': 2, 'steps': 'new', 'exercise': 9};
        server
          ..entry(1)['config'] = {'freya': later}
          ..writes.clear();
        final kept = (await h.stored()).toJson();
        h.online(true);
        await h.settle();
        await h.load();
        expect(server.writes, isEmpty, reason: 'the queued numbers wait too');
        expect(server.freya(1), later);
        expect((await h.stored()).toJson(), kept);
        expect(await h.progression.unsentCount(), 1);
        expect(await h.progression.problemsOf(7), isEmpty);
        expect(await h.offer([set(9, 50, session: 's3')]), isNull);
        expect(await h.progression.undo(id), isFalse);
        // The app was updated: what waited is still there
        server.entry(1)['config'] = {'freya': known};
        await h.load();
        expect((server.repsOf(1), server.weightOf(1)), (9, 45));
        expect(server.changes(1), hasLength(2));
      },
    );
  });

  test('a unit changed on the web is stored by the next load, once', () async {
    final server = withStart();
    final h = await start(server);
    await h.take(heavier);
    expect(server.freya(1)!['weight_unit'], isNull, reason: 'the block had none');
    server.entries.add(entryJson(id: 2, slot: 2, exercise: 5));
    await h.load();
    await h.take([set(12, 42.5, entry: 2, exercise: 5)]);
    expect(server.freya(2)!['weight_unit'], 'kg');
    server
      ..entry(2)['weight_unit'] = 2
      ..writes.clear();
    await h.load();
    await h.load();
    expect(paths(server), ['slot-entry/2']);
    expect(server.freya(2)!['weight_unit'], 'lb');
    expect(server.weightOf(2), 42.5);
  });

  group('where a change is', () {
    for (final (status, delivery) in [
      (400, ProgressionDelivery.refused),
      (403, ProgressionDelivery.refused),
      (401, ProgressionDelivery.waiting),
      (408, ProgressionDelivery.waiting),
      (429, ProgressionDelivery.waiting),
      (500, ProgressionDelivery.waiting),
    ]) {
      test('server says $status: ${delivery.name}', () {
        fakeAsync((time) {
          void run() => time.elapse(const Duration(seconds: 1));
          final server = withStart();
          final h = ProgressionHarness(server);
          run();
          unawaited(h.load());
          run();
          var tries = 0;
          server.beforeWrite = (_, _) {
            tries++;
            throw WgerHttpException(http.Response('{}', status));
          };
          late String id;
          unawaited(h.take(heavier).then((v) => id = v));
          run();
          expect(h.progression.deliveryOf(id), delivery);
          final problems = <ProgressionJob>[];
          unawaited(h.progression.problemsOf(7).then(problems.addAll));
          run();
          expect(problems, hasLength(delivery == ProgressionDelivery.refused ? 1 : 0));
          final before = tries;
          time.elapse(const Duration(minutes: 3));
          expect(tries > before, delivery == ProgressionDelivery.waiting);
          server.beforeWrite = null;
          unawaited(h.progression.retry());
          run();
          expect(h.progression.deliveryOf(id), ProgressionDelivery.sent);
          expect(server.weightOf(1), 42.5);
          h.container.dispose();
          time.flushTimers();
        });
      });
    }

    test('behind a refused one: waiting, not as if it was sent', () async {
      final server = withStart();
      final h = await start(server);
      h.online(false);
      final a = await earlier(() => h.take(heavier));
      final b = await h.take([set(10, 45, session: 's2')], session: 's2');
      server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
      h.online(true);
      await h.settle();
      expect(h.progression.deliveryOf(a), ProgressionDelivery.refused);
      expect(h.progression.deliveryOf(b), ProgressionDelivery.waiting);
    });

    test('one problem per change, of this routine only, and it is not shown as taken', () async {
      final server = FakeWger([entryJson(sets: 1), entryJson(id: 2, sets: 2)]);
      final h = await start(server);
      server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
      final id = await h.take([set(12, 42.5)]);
      expect(h.progression.changeOf((await h.progression.problemsOf(7)).single)!.id, id);
      expect(await h.progression.problemsOf(8), isEmpty);
      expect(
        await h.progression.takenAfter(routine: h.routine, sets: [set(12, 42.5)]),
        isNull,
      );
    });
  });

  test('taken after a set: until the next one, an undo or another day', () async {
    final h = await start(withStart());
    Future<String?> taken(List<Log> sets) async =>
        (await h.progression.takenAfter(routine: h.routine, sets: sets))?.id;
    expect(await taken(heavier), isNull);
    final id = await h.take(heavier);
    expect(await taken(heavier), id);
    expect(await taken([...heavier, set(10, 42.5)]), isNull);
    final nextWeek = DateTime.now().add(const Duration(days: 7));
    await withClock(Clock.fixed(nextWeek), () async {
      expect(await taken([set(10, 42.5, session: 's2')]), isNull);
    });
    expect(await h.progression.undo(id), isTrue);
    await h.settle();
    expect(await taken(heavier), isNull);
  });

  test('a failed change is tried again after two minutes, and a later one waits for it', () {
    fakeAsync((time) {
      void run() => time.elapse(const Duration(seconds: 1));
      final server = withStart();
      final h = ProgressionHarness(server);
      run();
      unawaited(h.load());
      run();
      server.beforeWrite = (p, _) => p == _load ? throw http.ClientException('gone') : null;
      unawaited(h.take(heavier));
      run();
      time.elapse(const Duration(days: 1));
      server
        ..writes.clear()
        ..beforeWrite = (_, b) => b['value'] == 42.5 ? throw http.ClientException('gone') : null;
      unawaited(h.take([set(10, 45, session: 's2')], session: 's2'));
      run();
      expect(paths(server), isNot(contains(_load)), reason: '45 stands on 42.5');
      server
        ..beforeWrite = null
        ..writes.clear();
      time.elapse(const Duration(seconds: 100));
      expect(server.weightOf(1), 40);
      time.elapse(const Duration(seconds: 30));
      expect(
        [
          for (final (p, b) in server.writes)
            if (p == _load) b['value'],
        ],
        [42.5, 45],
      );
      h.container.dispose();
      time.flushTimers();
    });
  });

  test(
    'a routine deleted meanwhile: its queue goes; a 404 while it still exists keeps it',
    () async {
      for (final deleted in [true, false]) {
        SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
        final server = withStart();
        final a = await start(server);
        a.online(false);
        await a.take(heavier);
        a.container.dispose();
        server
          ..offline = false
          ..readStatus = deleted ? 404 : null;
        final b = ProgressionHarness(server, online: false);
        await b.settle();
        b.container.listen(routinesRiverpodProvider, (_, _) {});
        if (!deleted) {
          await b.load();
          server.readStatus = 404;
        }
        await b.settle();
        b.online(true);
        await b.settle();
        expect(await b.progression.unsentCount(), deleted ? 0 : 1);
      }
    },
  );

  test('gym_ui off: a stored queue is neither shown nor sent', () async {
    final server = withStart();
    final a = await start(server);
    a.online(false);
    await a.take(heavier);
    a.container.dispose();
    server.offline = false;
    final b = ProgressionHarness(server, started: false);
    await b.load();
    expect(b.shown(1), (12, 40));
    expect(server.writes, isEmpty);
  });

  test('the routine editor leaves config out when it saves an exercise', () async {
    final h = await start(withStart());
    final entry = h.routine.days.single.slots.single.entries.single;
    await h.container.read(routinesRepositoryProvider).editSlotEntryServer(entry);
    expect(h.server.writes.single.$2.keys, isNot(contains('config')));
    expect(h.server.writes.single.$2.keys, contains('exercise'));
  });

  test("a stored queue that can't be read: starts empty", () async {
    final store = ProgressionStore(SharedPreferencesAsync());
    await SharedPreferencesAsync().setString(ProgressionStore.keyOf('1@x'), '{"jobs":[{}]}');
    expect((await store.read('1@x')).jobs, isEmpty);
  });

  test('no log line carries a number of the plan', () async {
    final lines = <String>[];
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord.listen((r) {
      if (r.loggerName.startsWith('Freya')) {
        lines.add('${r.message} ${r.error ?? ''}');
      }
    });
    addTearDown(sub.cancel);
    final server = withStart();
    final h = await start(server);
    server.beforeWrite = (p, b) => throw http.ClientException('failed for $b');
    await h.take(heavier);
    expect(lines, isNotEmpty);
    expect(lines.join('\n'), isNot(matches(RegExp(r'42|40|\b10\b|\b12\b'))));
  });
}
