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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/lamaral/gym_ui/progression/logout_warning.dart';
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
      expect((f['start_reps'], f['weight_unit'], f['rep_unit']), (12, 1, 1));
    });

    test('the new target shows at once, before the server has it', () async {
      final h = await start(withStart());
      h.online(false);
      await h.take(heavier);
      expect(h.shown(1), (10, 42.5));
      expect(h.words(1), '3 Sets, 10 × 42.5 kg');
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

    test('reps edited on the web after a change are the new start', () async {
      final server = withStart();
      final h = await start(server);
      await h.take(heavier);
      server.setValue(1, 'repetitions_configs', 6);
      await h.load();
      await withClock(Clock.fixed(DateTime.now().add(const Duration(days: 2))), () async {
        final o = await h.offer([set(5, 45, session: 's2')]);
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
      expect(h.words(1), '3 Sets, 12 × 40 kg');
      expect(await h.progression.unsentCount(), 0);
      h.online(true);
      await h.settle();
      expect(paths(h.server), isNot(contains(_load)));
      expect(h.shown(1), (12, 40));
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
      // An old copy written back by the website doesn't bring it back
      h.server.changes(1).single['undone'] = false;
      await h.load();
      expect(h.server.changes(1).single['undone'], isTrue);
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
      expect(h.progression.conflicts.single.changeId, id);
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

    test('dismissed: the other number stays', () async {
      final (h, id) = await conflict();
      await h.progression.dismissConflict(id);
      await h.settle();
      expect((h.server.repsOf(1), h.server.weightOf(1)), (12, 50));
      expect(h.progression.conflicts, isEmpty);
      expect(h.shown(1), (12, 50));
    });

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
      expect(find.textContaining('1 mudança de meta'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      await tester.tap(find.text('sair'));
      await tester.runAsync(h.settle);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sair mesmo assim'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(
        await tester.runAsync(h.progression.unsentCount),
        1,
        reason: 'deleted at the logout itself',
      );
    });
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
