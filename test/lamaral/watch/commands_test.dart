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

// Freya (lamaral fork) — the phone's handler for the watch's Together commands (health review §4.2 "No duplicate
// sets", rank 6). Synthetic data only (W-F10).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/review.dart';

import '../../helpers/in_memory_drift.dart';

const _sid = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';
const _owner = '7@3f2a9c1e';
const _restEnd = 1797509250123;

WatchLinkCommand _log(
  int seq,
  String key, {
  num reps = 10,
  String session = _sid,
  String owner = _owner,
  int? unit,
  int at = 1797509190000,
}) => WatchLinkCommand.log(
  owner: owner,
  at: at,
  sessionId: session,
  seq: seq,
  setKey: key,
  values: WatchLinkValues(reps: reps, weight: 62.5, rir: 2, weightUnit: unit),
);

WatchLinkCommand _pause(int seq, {String session = _sid}) =>
    WatchLinkCommand.pause(owner: _owner, sessionId: session, seq: seq, paused: true);

/// The watch's end tap (Together).
const _endAt = 1797510000000;

WatchLinkCommand _end(int seq, {String session = _sid, String owner = _owner}) =>
    WatchLinkCommand.watchEnd(owner: owner, sessionId: session, seq: seq, at: _endAt);

const _plan = {
  '102:1': WatchSetPlan(
    slotEntryId: 102,
    exerciseId: 45,
    routineId: 3,
    iteration: 2,
    repetitionsUnitId: 1,
    weightUnitId: 1,
    repetitionsTarget: 8,
    weightTarget: 60,
    rirTarget: 2,
  ),
  '102:2': WatchSetPlan(
    slotEntryId: 102,
    exerciseId: 45,
    routineId: 3,
    iteration: 2,
    repetitionsUnitId: 1,
    weightUnitId: 1,
    repetitionsTarget: 8,
    weightTarget: 60,
    rirTarget: 2,
  ),
};

/// Gym mode's side, recorded (gym_link.dart in the app).
class _Gym implements WatchLinkGym {
  @override
  int? restEndsAt = _restEnd;
  final calls = <String>[];
  bool failPause = false;

  @override
  void skipRest() => calls.add('skip');

  @override
  void addRest() => calls.add('add');

  @override
  void select(String setKey) {
    calls.add('select $setKey');
  }

  @override
  void setPaused(bool paused) {
    if (failPause) {
      throw StateError('gym mode failed');
    }
    calls.add('paused $paused');
  }

  final loggedRows = <Log>[];

  @override
  void logged(String setKey, Log row) {
    calls.add('logged $setKey');
    loggedRows.add(row);
  }

  /// The date of the latest set gym mode shows as logged (none when null).
  DateTime? phoneSetAt;

  @override
  DateTime? lastLoggedAt() => phoneSetAt;

  @override
  Future<void> endWorkout(String sessionId, DateTime at) async =>
      calls.add('end $sessionId ${at.toUtc().millisecondsSinceEpoch}');
}

void main() {
  group('WatchCommandSequencer: seq order, gaps and replays', () {
    test('applies in order and ignores anything at or below the last applied', () {
      final s = WatchCommandSequencer(_sid);
      expect(s.accept(_pause(1)).map((c) => c.seq), [1]);
      expect(s.accept(_pause(2)).map((c) => c.seq), [2]);
      expect(s.accept(_pause(2)), isEmpty, reason: 'the queued copy of an applied command');
      expect(s.accept(_pause(1)), isEmpty);
      expect((s.lastApplied, s.held), (2, 0), reason: 'a replay is not held either');
    });

    test('holds a command until the gap before it fills, then releases all in order', () {
      final s = WatchCommandSequencer(_sid, lastApplied: 3);
      expect(s.accept(_pause(6)), isEmpty);
      expect(s.accept(_pause(5)), isEmpty);
      expect(s.accept(_pause(6)), isEmpty, reason: 'a second copy of a held command');
      expect(s.held, 2);
      expect(s.accept(_pause(4)).map((c) => c.seq), [4, 5, 6]);
      expect((s.lastApplied, s.held), (6, 0));
    });

    test("another session's command is not this sequence's", () {
      final s = WatchCommandSequencer(_sid);
      expect(s.accept(_pause(1, session: '0193f1a2-7b00-7c3d-8e4f-000000000001')), isEmpty);
      expect(s.lastApplied, 0);
    });

    test('a flood of out-of-order commands stays bounded', () {
      final s = WatchCommandSequencer(_sid);
      for (var i = 2; i < 2 + watchHeldCommandsMax + 50; i++) {
        s.accept(_pause(i));
      }
      expect(s.held, watchHeldCommandsMax);
    });
  });

  group('WatchCommandHandler (Together: the phone is the only writer)', () {
    late DriftPowersyncDatabase db;
    late WatchLedger ledger;
    late WatchPaths paths;
    late Directory dir;
    late _Gym gym;
    final now = DateTime.utc(2026, 12, 17, 12, 5);

    setUp(() async {
      db = await openTestDatabase();
      ledger = await WatchLedger.memory();
      dir = await Directory.systemTemp.createTemp('freya-link-');
      paths = WatchPaths(Directory('${dir.path}/$watchDirName'));
      await paths.ensure();
      gym = _Gym();
    });

    tearDown(() async {
      await db.close();
      await ledger.close();
      await dir.delete(recursive: true);
    });

    Future<WatchCommandHandler> open() => WatchCommandHandler.open(
      session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
      gym: gym,
      repo: WorkoutLogRepository(db),
      ledger: ledger,
      paths: paths,
      now: () => now,
    );

    Future<List<Map<String, Object?>>> rows() async => [
      for (final r in await db.select(db.workoutLogTable).get())
        {'id': r.id, 'reps': r.repetitions},
    ];

    test('a watch log writes one phone row from the plan, in the link session', () async {
      final h = await open();
      expect(await h.handle(_log(1, '102:1')), [(1, WatchCommandOutcome.applied)]);
      final all = await db.select(db.workoutLogTable).get();
      expect(all, hasLength(1));
      final r = all.single;
      expect(
        (r.sessionId, r.exerciseId, r.slotEntryId, r.routineId, r.iteration),
        (_sid, 45, 102, 3, 2),
      );
      expect((r.repetitions, r.weight, r.rir), (10, 62.5, 2));
      expect((r.repetitionsTarget, r.weightTarget, r.rirTarget), (8, 60, 2));
      expect(
        r.date.isAtSameMomentAs(DateTime.fromMillisecondsSinceEpoch(1797509190000, isUtc: true)),
        isTrue,
        reason: 'dated when the watch logged it',
      );
      expect(h.lastSeq, 1);
    });

    test(
      "part 2: a watch log is saved in the unit it carries, never converted; none: the plan's",
      () async {
        final h = await open();
        final plan = _plan['102:1']!.weightUnitId;
        const other = 2;
        expect(plan, isNot(other));
        await h.handle(_log(1, '102:1', unit: other));
        expect((await db.select(db.workoutLogTable).getSingle()).weightUnitId, other);
        expect((await db.select(db.workoutLogTable).getSingle()).weight, 62.5);
        // A later edit without a unit keeps the row's (not the plan's).
        await h.handle(_log(2, '102:1'));
        expect((await db.select(db.workoutLogTable).getSingle()).weightUnitId, other);
        // One in the plan's unit: the row takes that unit.
        await h.handle(_log(3, '102:1', unit: plan));
        expect((await db.select(db.workoutLogTable).getSingle()).weightUnitId, plan);
        // A new set without a unit: the plan's.
        await h.handle(_log(4, '102:2'));
        final rows = await db.select(db.workoutLogTable).get();
        expect(rows.map((r) => r.weightUnitId), [plan, plan]);
      },
    );

    test(
      'the same set logged on the watch and on the phone stays one row; the later values win',
      () async {
        final h = await open();
        await h.handle(_log(1, '102:1', reps: 9));
        await h.book.log('102:1', const WatchLinkValues(reps: 11, weight: 62.5, rir: 1), now);
        final r = await rows();
        expect(r, hasLength(1));
        expect(r.single['reps'], 11);
        // and the other way round: phone first, then the watch
        await h.book.log('102:2', const WatchLinkValues(reps: 7, weight: 60, rir: 3), now);
        await h.handle(_log(2, '102:2', reps: 8));
        expect(await rows(), hasLength(2));
        expect((await rows()).map((x) => x['reps']), containsAll([11, 8]));
      },
    );

    test(
      'a set gym mode logged before the link opened is updated by a watch log, not doubled',
      () async {
        const phoneId = '0193f1a2-7b00-7c3d-8e4f-0000000000b1';
        await WorkoutLogRepository(db).addLocalDrift(
          _plan['102:1']!.toLog(
            sessionId: _sid,
            values: const WatchLinkValues(reps: 8, weight: 60, rir: 2),
            date: now,
          )..id = phoneId,
        );
        final h = await WatchCommandHandler.open(
          session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
          gym: gym,
          repo: WorkoutLogRepository(db),
          ledger: ledger,
          paths: paths,
          now: () => now,
          phoneRows: {'102:1': phoneId},
        );
        await h.handle(_log(1, '102:1', reps: 9));
        final r = await rows();
        expect(r, hasLength(1));
        expect((r.single['id'], r.single['reps']), (phoneId, 9));
      },
    );

    test('after an exercise swap, a watch log is saved under the new exercise', () async {
      final h = await open();
      await h.updatePlan(
        WatchLinkSession(
          sessionId: _sid,
          owner: _owner,
          sets: {
            for (final MapEntry(:key, :value) in _plan.entries)
              key: WatchSetPlan(
                slotEntryId: value.slotEntryId,
                exerciseId: 46,
                routineId: value.routineId,
                iteration: value.iteration,
                repetitionsUnitId: value.repetitionsUnitId,
                weightUnitId: value.weightUnitId,
                repetitionsTarget: value.repetitionsTarget,
                weightTarget: value.weightTarget,
                rirTarget: value.rirTarget,
                dayId: value.dayId,
              ),
          },
        ),
      );
      await h.handle(_log(1, '102:1'));
      expect((await db.select(db.workoutLogTable).get()).single.exerciseId, 46);
      expect((await readWatchLinkPlan(paths, _sid))!.sets['102:1']!.exerciseId, 46);
      expect(
        () =>
            h.updatePlan(const WatchLinkSession(sessionId: _sid, owner: '8@3f2a9c1e', sets: _plan)),
        throwsArgumentError,
      );
    });

    test('a replayed log (the queued copy) writes nothing new', () async {
      final h = await open();
      await h.handle(_log(1, '102:1', reps: 9));
      await h.book.log('102:1', const WatchLinkValues(reps: 11, weight: 62.5, rir: 1), now);
      expect(await h.handle(_log(1, '102:1', reps: 9)), [(1, WatchCommandOutcome.replay)]);
      expect((await rows()).single['reps'], 11, reason: 'the replay must not undo the phone edit');
    });

    test('commands after a gap wait, then apply in seq order', () async {
      final h = await open();
      expect(await h.handle(_log(2, '102:2')), [(2, WatchCommandOutcome.held)]);
      expect(await rows(), isEmpty);
      expect(await h.handle(_log(1, '102:1')), [
        (1, WatchCommandOutcome.applied),
        (2, WatchCommandOutcome.applied),
      ]);
      expect(await rows(), hasLength(2));
      expect(h.lastSeq, 2);
    });

    test('a stale Pular or +30 s (another rest) is dropped; the current one applies', () async {
      final h = await open();
      final stale = await h.handle(
        const WatchLinkCommand.skipRest(owner: _owner, sessionId: _sid, seq: 1, rest: _restEnd - 1),
      );
      expect(stale, [(1, WatchCommandOutcome.staleRest)]);
      expect(gym.calls, isEmpty);
      await h.handle(
        const WatchLinkCommand.addRest(owner: _owner, sessionId: _sid, seq: 2, rest: _restEnd),
      );
      await h.handle(
        const WatchLinkCommand.skipRest(owner: _owner, sessionId: _sid, seq: 3, rest: _restEnd),
      );
      expect(gym.calls, ['add', 'skip']);
      gym.restEndsAt = null;
      expect(
        await h.handle(
          const WatchLinkCommand.skipRest(owner: _owner, sessionId: _sid, seq: 4, rest: _restEnd),
        ),
        [(4, WatchCommandOutcome.staleRest)],
        reason: 'no rest runs any more',
      );
      expect(h.lastSeq, 4, reason: 'a dropped command still moves the sequence on');
    });

    test('select and pause reach gym mode with their target', () async {
      final h = await open();
      await h.handle(
        const WatchLinkCommand.select(owner: _owner, sessionId: _sid, setKey: '102:2'),
      );
      await h.handle(
        const WatchLinkCommand.pause(owner: _owner, sessionId: _sid, seq: 1, paused: false),
      );
      expect(gym.calls, ['select 102:2', 'paused false']);
      expect(h.lastSeq, 1, reason: 'a select has no seq: the pause is the first in the sequence');
    });

    test("another account's command is never applied, nor held under either account", () async {
      final h = await open();
      const other = '8@3f2a9c1e';
      expect(await h.handle(_log(1, '102:1', owner: other)), [(1, WatchCommandOutcome.replay)]);
      expect(await rows(), isEmpty);
      expect(h.lastSeq, 0, reason: 'its seq is not this account’s sequence');
      expect(await ledger.heldCommands(_owner), isEmpty);
      expect(await ledger.heldCommands(other), isEmpty, reason: 'the plan is not its account’s');
      // the same set from this account still applies as seq 1
      expect(await h.handle(_log(1, '102:1')), [(1, WatchCommandOutcome.applied)]);
    });

    test(
      'a select (a swipe, no seq) applies at once, outside the sequence, and not after close',
      () async {
        final h = await open();
        expect(await h.handle(_log(2, '102:2')), [(2, WatchCommandOutcome.held)]);
        const select = WatchLinkCommand.select(owner: _owner, sessionId: _sid, setKey: '102:2');
        expect(await h.handle(select), isEmpty);
        expect(gym.calls, ['select 102:2'], reason: 'not held behind the gap');
        expect(h.lastSeq, 0);
        expect(await ledger.linkSeq(_sid), isNull);
        expect(await ledger.linkDone(_sid), isEmpty);
        expect(paths.commands.listSync().where((e) => e.path.contains('ahead-')), hasLength(1));
        await h.close();
        await h.handle(select);
        expect(gym.calls, ['select 102:2'], reason: 'the workout ended on the phone');
        expect(await ledger.heldCommands(_owner), hasLength(1), reason: 'only the waiting log');
      },
    );

    test('a log for a set the plan does not have writes nothing and waits in Revisar', () async {
      final h = await open();
      expect(await h.handle(_log(1, '999:1')), [(1, WatchCommandOutcome.unknownSet)]);
      expect(await rows(), isEmpty);
      expect(h.lastSeq, 1);
      final held = await ledger.heldCommands(_owner);
      expect(held.map((x) => (x.sessionId, x.seq)), [(_sid, 1)]);
      expect((await readHeldWatchCommand(paths, held.single) as WatchHeldOk).plan, isNull);
    });

    test('a failed apply keeps the command and the seq: nothing is skipped', () async {
      final h = await open();
      gym.failPause = true;
      await expectLater(h.handle(_pause(1)), throwsStateError);
      expect(h.lastSeq, 0);
      expect(await ledger.linkSeq(_sid), isNull);
      // the next command retries the kept one first, in order
      gym.failPause = false;
      expect(await h.handle(_pause(2)), [
        (1, WatchCommandOutcome.applied),
        (2, WatchCommandOutcome.applied),
      ]);
      expect(gym.calls, ['paused true', 'paused true']);
      expect(h.lastSeq, 2);
    });

    test('a command waiting for a gap survives a restart (kept on disk)', () async {
      final h = await open();
      expect(await h.handle(_log(2, '102:2', reps: 7)), [(2, WatchCommandOutcome.held)]);
      final again = await open();
      expect(await again.handle(_log(1, '102:1')), [
        (1, WatchCommandOutcome.applied),
        (2, WatchCommandOutcome.applied),
      ]);
      expect((await rows()).map((x) => x['reps']), containsAll([10, 7]));
      expect(paths.commands.listSync().where((e) => e.path.contains('ahead-')), isEmpty);
    });

    test(
      'closing the session moves a log still waiting for a gap to Revisar, drops the rest',
      () async {
        final h = await open();
        await h.handle(_log(3, '102:2', reps: 7));
        await h.handle(_pause(4));
        expect(await h.close(), 1);
        final held = await ledger.heldCommands(_owner);
        expect(held.map((x) => x.seq), [3]);
        expect(
          (await readHeldWatchCommand(paths, held.single) as WatchHeldOk).plan,
          _plan['102:2'],
        );
        expect(paths.commands.listSync().where((e) => e.path.contains('ahead-')), isEmpty);
      },
    );

    test('after close, a command is a late one: held for Revisar, never applied', () async {
      final h = await open();
      await h.handle(_log(1, '102:1'));
      await h.close();
      expect(await h.handle(_log(2, '102:2')), [(2, WatchCommandOutcome.held)]);
      expect(await rows(), hasLength(1));
      expect((await ledger.heldCommands(_owner)).map((x) => x.seq), [2]);
    });

    group("the watch's end", () {
      test('applies after every earlier command and ends the workout at its tap', () async {
        final h = await open();
        expect(await h.handle(_end(3)), [(3, WatchCommandOutcome.held)]);
        expect(gym.calls, isEmpty, reason: 'logs before it are still on their way');
        await h.handle(_log(1, '102:1'));
        expect(await h.handle(_log(2, '102:2')), [
          (2, WatchCommandOutcome.applied),
          (3, WatchCommandOutcome.applied),
        ]);
        expect(gym.calls, ['logged 102:1', 'logged 102:2', 'end $_sid $_endAt']);
      });

      test(
        'a set logged on the phone after it: the workout ends too, without a question, at that set',
        () async {
          gym.phoneSetAt = DateTime.fromMillisecondsSinceEpoch(_endAt + 1000, isUtc: true);
          final h = await open();
          expect(await h.handle(_end(1)), [(1, WatchCommandOutcome.applied)]);
          expect(gym.calls, ['end $_sid ${_endAt + 1000}']);
        },
      );

      test('a set logged on the phone before it: the workout ends at the tap', () async {
        gym.phoneSetAt = DateTime.fromMillisecondsSinceEpoch(_endAt - 1000, isUtc: true);
        final h = await open();
        await h.handle(_end(1));
        expect(gym.calls, ['end $_sid $_endAt']);
      });

      test(
        'a set saved on the phone after it, its form opened before it: ended at that save',
        () async {
          final endAt = DateTime.fromMillisecondsSinceEpoch(_endAt, isUtc: true);
          var at = endAt.add(const Duration(minutes: 1));
          final h = await WatchCommandHandler.open(
            session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
            gym: gym,
            repo: WorkoutLogRepository(db),
            ledger: ledger,
            paths: paths,
            now: () => at,
          );
          // The form opened before the watch's tap; the set was saved after it.
          final log = _plan['102:1']!.toLog(
            sessionId: null,
            values: const WatchLinkValues(reps: 8, weight: 60, rir: 2),
            date: endAt.subtract(const Duration(minutes: 1)),
          );
          await h.phoneWrite(
            '102:1',
            log,
            extra: false,
            add: () => WorkoutLogRepository(db).addLocalDrift(log),
            update: () => WorkoutLogRepository(db).updateLocalDrift(log),
          );
          at = endAt.add(const Duration(minutes: 2));
          expect(await h.handle(_end(1)), [(1, WatchCommandOutcome.applied)]);
          expect(gym.calls, [
            'end $_sid ${_endAt + 60000}',
          ], reason: 'saved a minute after the tap');
        },
      );

      test("the watch's own sets, applied after its tap, never count as the phone's", () async {
        final endAt = DateTime.fromMillisecondsSinceEpoch(_endAt, isUtc: true);
        final h = await WatchCommandHandler.open(
          session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
          gym: gym,
          repo: WorkoutLogRepository(db),
          ledger: ledger,
          paths: paths,
          now: () => endAt.add(const Duration(minutes: 1)),
        );
        await h.handle(_log(1, '102:1'));
        await h.handle(_end(2));
        expect(gym.calls, ['logged 102:1', 'end $_sid $_endAt']);
      });

      test("another account's or another session's end never ends this workout", () async {
        final h = await open();
        await h.handle(_end(1, owner: '8@3f2a9c1e'));
        await h.handle(_end(1, session: '0193f1a2-7b00-7c3d-8e4f-0000000000ff'));
        expect(gym.calls, isEmpty);
        expect(h.lastSeq, 0);
      });

      test('a late end is kept off Revisar until its session opens again, then applies after '
          'its held logs', () async {
        final h = await open();
        await h.close();
        // The workout ended on the phone; then the watch's last set and its end arrive.
        expect(await h.handle(_log(1, '102:1')), [(1, WatchCommandOutcome.held)]);
        expect(await h.handle(_end(2)), [(2, WatchCommandOutcome.held)]);
        expect((await ledger.heldCommands(_owner)).map((x) => x.seq), [
          1,
        ], reason: 'not in Revisar');
        expect(File('${paths.commands.path}/end-$_sid.json').existsSync(), isTrue);
        expect(gym.calls, isEmpty);
        // Gym mode opens the same workout again.
        final again = await open();
        expect(gym.calls, ['logged 102:1', 'end $_sid $_endAt']);
        expect(again.lastSeq, 2);
        expect(paths.commands.listSync().map((e) => e.path.split('/').last), ['$_sid.plan.json']);
      });

      test('a late end of a seq already applied is not kept', () async {
        final h = await open();
        await h.handle(_pause(1));
        await h.close();
        expect(await h.handle(_end(1)), [(1, WatchCommandOutcome.replay)]);
        expect(File('${paths.commands.path}/end-$_sid.json').existsSync(), isFalse);
      });

      test('the logout wipe deletes a kept late end; ages out after 2 days', () async {
        const other = '0193f1a2-7b00-7c3d-8e4f-0000000000ff';
        final h = await open();
        await h.close();
        await h.handle(_end(1));
        await holdLateWatchCommand(
          ledger: ledger,
          paths: paths,
          command: _end(1, session: other, owner: '8@3f2a9c1e'),
          now: now,
        );
        await wipeWatchLinkFor(ledger, paths, _owner);
        expect(File('${paths.commands.path}/end-$_sid.json').existsSync(), isFalse);
        final kept = File('${paths.commands.path}/end-$other.json');
        expect(kept.existsSync(), isTrue, reason: "another account's stays");
        final keptAt = kept.lastModifiedSync();
        await pruneWatchLateEnds(paths, keptAt.add(const Duration(days: 1)));
        expect(kept.existsSync(), isTrue);
        await pruneWatchLateEnds(paths, keptAt.add(const Duration(days: 2, minutes: 1)));
        expect(kept.existsSync(), isFalse);
      });
    });

    test('a command behind a failed one is kept on disk too', () async {
      final h = await open();
      gym.failPause = true;
      await expectLater(h.handle(_pause(1)), throwsStateError);
      await expectLater(h.handle(_log(2, '102:2')), throwsStateError);
      expect(
        paths.commands.listSync().where((e) => e.path.contains('ahead-$_sid-2')),
        hasLength(1),
      );
    });

    test('a kept command that is already next applies when the session reopens', () async {
      final h = await open();
      await h.handle(_log(2, '102:2', reps: 7));
      await ledger.setLinkSeq(_sid, 1, now); // seq 1 applied elsewhere before the restart
      final again = await open();
      expect(again.lastSeq, 2);
      expect((await rows()).single['reps'], 7);
      expect(h.lastSeq, 0);
    });

    test(
      'ahead files of a handler that is gone go to Revisar at the sweep; an open one keeps its own',
      () async {
        final h = await open();
        await h.handle(_log(3, '102:2', reps: 7));
        expect(
          await sweepWatchLinkAhead(ledger, paths, now),
          0,
          reason: 'its handler is open',
        );
        expect(await aheadWatchLogs(paths, _owner), hasLength(1));
        await h.close();
        // a file left by a process that died mid-session, with no handler open now
        File(
          '${paths.commands.path}/ahead-$_sid-9.json',
        ).writeAsStringSync(encodeWatchLink(_log(9, '102:1')));
        expect(await sweepWatchLinkAhead(ledger, paths, now), 1);
        expect(paths.commands.listSync().where((e) => e.path.contains('ahead-')), isEmpty);
        expect((await ledger.heldCommands(_owner)).map((x) => x.seq), containsAll([3, 9]));
      },
    );

    test(
      'a set swept to Revisar while its workout still ran leaves Revisar when the workout opens and applies in order',
      () async {
        // After an app restart, before gym mode opened again: the scan sweeps the kept set 2 to Revisar.
        File(
          '${paths.commands.path}/ahead-$_sid-2.json',
        ).writeAsStringSync(encodeWatchLink(_log(2, '102:2', reps: 7)));
        expect(await sweepWatchLinkAhead(ledger, paths, now), 1);
        expect(await ledger.heldCommands(_owner), hasLength(1));
        final h = await open();
        expect(await ledger.heldCommands(_owner), isEmpty, reason: 'no stale copy left to keep');
        expect(await h.handle(_log(1, '102:1')), [
          (1, WatchCommandOutcome.applied),
          (2, WatchCommandOutcome.applied),
        ]);
        expect((await rows()).map((r) => r['reps']), containsAll([10, 7]));
      },
    );

    test('a set the plan lacks stays in Revisar when its workout opens again', () async {
      final h = await open();
      expect(await h.handle(_log(1, '999:1')), [(1, WatchCommandOutcome.unknownSet)]);
      expect(h.lastSeq, 1, reason: 'the sequence moves past it');
      // The app restarts and gym mode opens the same workout again.
      await open();
      final held = await ledger.heldCommands(_owner);
      expect(held.map((x) => x.seq), [1], reason: 'neither taken back nor decided on');
      expect(File('${paths.commands.path}/${held.single.payload}').existsSync(), isTrue);
    });

    test(
      'values whose row was never written (a stop in between) go with the logout wipe',
      () async {
        final h = await open();
        await h.handle(_log(1, '999:1'));
        final held = (await ledger.heldCommands(_owner)).single;
        // As if the app had stopped after the values file and before the row.
        await ledger.dropHeldCommand(held.sessionId, held.seq);
        await wipeWatchLinkFor(ledger, paths, _owner);
        expect(paths.commands.listSync().where((e) => e.path.contains('cmd-')), isEmpty);
      },
    );

    test('a seq decided on in Revisar is passed, so the ones after it still apply', () async {
      await ledger.markLinkDone(_sid, [2], _owner, now);
      final h = await open();
      expect(await h.handle(_log(1, '102:1')), [(1, WatchCommandOutcome.applied)]);
      expect(await h.handle(_pause(3)), [(3, WatchCommandOutcome.applied)]);
      expect(await h.handle(_log(2, '102:2')), [(2, WatchCommandOutcome.replay)]);
      expect(await rows(), hasLength(1));
    });

    test('an ahead file that does not parse is quarantined, not deleted', () async {
      File('${paths.commands.path}/ahead-$_sid-4.json').writeAsStringSync('{');
      await open();
      expect(paths.quarantine.listSync().map((e) => e.path.split('/').last), [
        'ahead-$_sid-4.json',
      ]);
    });

    test('the logout wipe deletes every ahead file', () async {
      const other = '0193f1a2-7b00-7c3d-8e4f-0000000000ff';
      File(
        '${paths.commands.path}/ahead-$other-3.json',
      ).writeAsStringSync(encodeWatchLink(_log(3, '102:1', session: other)));
      await wipeWatchLinkFor(ledger, paths, _owner);
      expect(paths.commands.listSync().where((e) => e.path.contains('ahead-')), isEmpty);
    });

    test(
      'after a crash between the ledger and the row, the replay writes the row under the same id',
      () async {
        const minted = '0193f1a2-7b00-7c3d-8e4f-00000000abcd';
        await ledger.setLinkRow(_sid, '102:1', minted, now);
        final h = await open();
        await h.handle(_log(1, '102:1'));
        final r = await db.select(db.workoutLogTable).get();
        expect(r.map((x) => x.id), [minted]);
      },
    );

    test('a re-log clears a value the watch cleared (rir 2 → null)', () async {
      final h = await open();
      await h.handle(_log(1, '102:1'));
      await h.handle(
        const WatchLinkCommand.log(
          owner: _owner,
          at: 1797509190000,
          sessionId: _sid,
          seq: 2,
          setKey: '102:1',
          values: WatchLinkValues(reps: 10, weight: null, rir: null),
        ),
      );
      final r = (await db.select(db.workoutLogTable).get()).single;
      expect((r.repetitions, r.weight, r.rir), (10, null, null));
    });

    test('the last applied seq survives a phone app restart', () async {
      final h = await open();
      await h.handle(_log(1, '102:1'));
      await h.handle(_pause(2));
      final again = await open();
      expect(again.lastSeq, 2);
      expect(await again.handle(_log(1, '102:1', reps: 3)), [(1, WatchCommandOutcome.replay)]);
      expect((await rows()).single['reps'], 10);
    });

    test('a watch log tells gym mode which set, with the row it wrote', () async {
      final h = await open();
      await h.handle(_log(1, '102:1', reps: 9));
      expect(gym.calls, ['logged 102:1']);
      final row = gym.loggedRows.single;
      final stored = (await db.select(db.workoutLogTable).get()).single;
      expect((row.id, row.repetitions), (stored.id, 9));
    });

    test('the session row is ensured before the first new set, not for an update', () async {
      var ensured = 0;
      final h = await WatchCommandHandler.open(
        session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
        gym: gym,
        repo: WorkoutLogRepository(db),
        ledger: ledger,
        paths: paths,
        now: () => now,
        beforeNewRow: () async {
          expect(await rows(), hasLength(ensured), reason: 'before the row is written');
          ensured++;
        },
      );
      await h.handle(_log(1, '102:1'));
      expect(ensured, 1);
      await h.handle(_log(2, '102:1', reps: 12));
      expect(ensured, 1, reason: 'a re-log updates its row');
      final phone = _plan['102:2']!.toLog(
        sessionId: null,
        values: const WatchLinkValues(reps: 8, weight: 60, rir: 2),
        date: now,
      );
      await h.phoneWrite(
        '102:2',
        phone,
        extra: false,
        add: () => WorkoutLogRepository(db).addLocalDrift(phone),
        update: () => WorkoutLogRepository(db).updateLocalDrift(phone),
      );
      expect(ensured, 2);
    });

    group("gym mode's own writes (phoneWrite)", () {
      Log draft(String key, num reps) => _plan[key]!.toLog(
        sessionId: null,
        values: WatchLinkValues(reps: reps, weight: 60, rir: 2),
        date: now,
      );

      Future<void> write(
        WatchCommandHandler h,
        String key,
        Log log, {
        bool extra = false,
        Future<void> Function()? add,
      }) => h.phoneWrite(
        key,
        log,
        extra: extra,
        add: add ?? () => WorkoutLogRepository(db).addLocalDrift(log),
        update: () => WorkoutLogRepository(db).updateLocalDrift(log),
      );

      test('a set logged on the phone first, then on the watch, stays one row', () async {
        final h = await open();
        final log = draft('102:1', 8);
        await write(h, '102:1', log);
        expect(log.sessionId, _sid, reason: 'in the link session');
        await h.handle(_log(1, '102:1', reps: 11));
        final r = await rows();
        expect(r, hasLength(1));
        expect((r.single['id'], r.single['reps']), (log.id, 11));
      });

      test('a set logged on the watch first, then on the phone, stays one row', () async {
        final h = await open();
        await h.handle(_log(1, '102:1', reps: 9));
        final watchRow = (await rows()).single['id'];
        final log = draft('102:1', 7);
        await write(h, '102:1', log);
        final r = await rows();
        expect(r, hasLength(1));
        expect((r.single['id'], r.single['reps']), (watchRow, 7));
      });

      test(
        "part 2: a watch log older than the phone's save of that set leaves the phone's numbers; it waits in "
        'Revisar, where Manter still takes it',
        () async {
          final h = await open();
          final log = draft('102:1', 8);
          await write(h, '102:1', log); // saved at 12:05
          final older = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(1, '102:1', reps: 11, at: older)), [
            (1, WatchCommandOutcome.phoneNewer),
          ]);
          expect((await rows()).single['reps'], 8);
          expect(gym.loggedRows, isEmpty, reason: "gym mode keeps the phone's set");
          final items = await watchLateCommandItems(ledger, paths, _owner);
          expect(
            (items.single.setKey, items.single.values?.reps, items.single.canKeep),
            ('102:1', 11, true),
          );
          await watchKeepLateCommand(db, ledger, paths, items.single);
          expect((await rows()).single['reps'], 11, reason: 'Manter is a tap: it replaces');
        },
      );

      test(
        "part 2: the phone's edit of a logged set counts as its save: an older watch log of it waits in Revisar",
        () async {
          var at =
              now; // the phone logs it at 12:05, the watch at 12:06, the phone edits it at 12:07
          final h = await WatchCommandHandler.open(
            session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
            gym: gym,
            repo: WorkoutLogRepository(db),
            ledger: ledger,
            paths: paths,
            now: () => at,
          );
          final log = draft('102:1', 8);
          await write(h, '102:1', log);
          at = now.add(const Duration(minutes: 2));
          log.repetitions = 6;
          await write(h, '102:1', log, extra: true); // the set is done: wasDone
          final watchAt = now.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(1, '102:1', reps: 11, at: watchAt)), [
            (1, WatchCommandOutcome.phoneNewer),
          ]);
          expect((await rows()).single['reps'], 6);
        },
      );

      test(
        "part 2: a watch log newer than the phone's save of that set replaces its numbers",
        () async {
          final h = await open();
          await write(h, '102:1', draft('102:1', 8)); // saved at 12:05
          final newer = now.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(1, '102:1', reps: 11, at: newer)), [
            (1, WatchCommandOutcome.applied),
          ]);
          expect((await rows()).single['reps'], 11);
          expect(await watchLateCommandItems(ledger, paths, _owner), isEmpty);
        },
      );

      test(
        'part 2: a newer watch log applied takes its older one of the set out of Revisar, so Manter cannot bring '
        'the old numbers back',
        () async {
          const other = '0193f1a2-7b00-7c3d-8e4f-0000000000ff';
          expect(
            await holdLateWatchCommand(
              ledger: ledger,
              paths: paths,
              command: _log(1, '102:1', session: other, reps: 5),
              now: now,
            ),
            isTrue,
            reason: "another workout's late set of the same key",
          );
          final h = await open();
          await write(h, '102:1', draft('102:1', 8)); // both saved at 12:05
          await write(h, '102:2', draft('102:2', 8));
          final older = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
          final newer = now.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(1, '102:1', reps: 11, at: older)), [
            (1, WatchCommandOutcome.phoneNewer),
          ]);
          expect(await h.handle(_log(2, '102:2', reps: 7, at: older)), [
            (2, WatchCommandOutcome.phoneNewer),
          ]);
          expect(await h.handle(_log(3, '102:1', reps: 12, at: newer)), [
            (3, WatchCommandOutcome.applied),
          ]);
          final row = await ledger.linkRow(_sid, '102:1');
          expect((await rows()).firstWhere((r) => r['id'] == row)['reps'], 12);
          final items = await watchLateCommandItems(ledger, paths, _owner);
          expect(
            items.map((i) => (i.held.sessionId, i.setKey, i.values?.reps)).toSet(),
            {(other, '102:1', 5), (_sid, '102:2', 7)},
            reason: "another set's older log stays, and another workout's",
          );
          expect(
            await h.handle(_log(1, '102:1', reps: 11, at: older)),
            [(1, WatchCommandOutcome.replay)],
            reason: "the watch's queued copy of the old one is a replay",
          );
          expect(await watchLateCommandItems(ledger, paths, _owner), hasLength(2));
        },
      );

      test(
        'part 2: a set gym mode saved while the link opened counts as saved then: an older watch log of it waits '
        'in Revisar, a newer one replaces it',
        () async {
          var at = now; // the link learns of the row at 12:05
          final h = await WatchCommandHandler.open(
            session: const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
            gym: gym,
            repo: WorkoutLogRepository(db),
            ledger: ledger,
            paths: paths,
            now: () => at,
          );
          final phone = draft('102:1', 8)..sessionId = _sid;
          await WorkoutLogRepository(db).addLocalDrift(phone); // saved without the link
          await h.notePhoneRows({'102:1': phone.id!});
          at = now.add(const Duration(minutes: 5));
          final older = now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(1, '102:1', reps: 11, at: older)), [
            (1, WatchCommandOutcome.phoneNewer),
          ]);
          expect((await rows()).single['reps'], 8);
          final newer = now.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
          expect(await h.handle(_log(2, '102:1', reps: 12, at: newer)), [
            (2, WatchCommandOutcome.applied),
          ]);
          expect((await rows()).single, containsPair('id', phone.id));
          expect((await rows()).single['reps'], 12);
        },
      );

      test('a set the plan lacks is written as gym mode would, outside the link', () async {
        final h = await open();
        final log = draft('102:1', 8);
        await write(h, '999:1', log);
        expect(await rows(), hasLength(1));
        await h.handle(_log(1, '102:1', reps: 11));
        expect(await rows(), hasLength(2), reason: 'no link row was recorded for 999:1');
      });

      test('"Adicionar série" on a logged set adds a row, the first one stays', () async {
        final h = await open();
        final first = draft('102:1', 8);
        await write(h, '102:1', first);
        final second = draft('102:1', 6);
        await write(h, '102:1', second, extra: true);
        final r = await rows();
        expect(r, hasLength(2));
        expect(r.firstWhere((e) => e['id'] == first.id)['reps'], 8, reason: 'not overwritten');
        expect(r.firstWhere((e) => e['id'] == second.id)['reps'], 6);
        await h.handle(_log(1, '102:1', reps: 5));
        expect(
          (await rows()).firstWhere((e) => e['id'] == second.id)['reps'],
          5,
          reason: 'a watch log updates the set the phone shows, the newest',
        );
      });

      test("a new set's row id is recorded before the row is written (crash in between)", () async {
        final h = await open();
        final log = draft('102:1', 8);
        String? recorded;
        await expectLater(
          write(
            h,
            '102:1',
            log,
            add: () async {
              recorded = await ledger.linkRow(_sid, '102:1');
              throw StateError('the app stops here');
            },
          ),
          throwsStateError,
        );
        expect(recorded, isNotNull, reason: 'recorded before the write');
        expect(log.id, isNull, reason: 'a retry of the tap adds the row again');
        expect(await rows(), isEmpty);
        await h.handle(_log(1, '102:1', reps: 9));
        expect(
          (await rows()).single['id'],
          recorded,
          reason: 'the watch log writes it under that id',
        );
      });

      test('a retried tap after a stop writes the recorded row under its id', () async {
        final h = await open();
        final log = draft('102:1', 8);
        await expectLater(
          write(h, '102:1', log, add: () async => throw StateError('stop')),
          throwsStateError,
        );
        final recorded = await ledger.linkRow(_sid, '102:1');
        await write(h, '102:1', log);
        expect((await rows()).single['id'], recorded);
      });

      test("the link's storage failing doesn't stop the phone's set", () async {
        final h = await open();
        await ledger.close();
        final log = draft('102:1', 8);
        await write(h, '102:1', log);
        expect((await rows()).single['reps'], 8);
      });
    });

    test("another session's command is not applied here", () async {
      final h = await open();
      expect(
        await h.handle(_log(1, '102:1', session: '0193f1a2-7b00-7c3d-8e4f-000000000001')),
        isEmpty,
      );
      expect(await rows(), isEmpty);
    });
  });

  group('late commands (after the phone finished that session) go to Revisar', () {
    late WatchLedger ledger;
    late WatchPaths paths;
    late Directory dir;
    final now = DateTime.utc(2026, 12, 18, 9);

    setUp(() async {
      ledger = await WatchLedger.memory();
      dir = await Directory.systemTemp.createTemp('freya-link-');
      paths = WatchPaths(Directory('${dir.path}/$watchDirName'));
      await paths.ensure();
      await writeWatchLinkPlan(
        paths,
        const WatchLinkSession(sessionId: _sid, owner: _owner, sets: _plan),
      );
      await ledger.setLinkSeq(_sid, 3, now);
    });

    tearDown(() async {
      await ledger.close();
      await dir.delete(recursive: true);
    });

    Future<bool> hold(WatchLinkCommand c) =>
        holdLateWatchCommand(ledger: ledger, paths: paths, command: c, now: now);

    test("a late log of another account's session is not held under this one", () async {
      final held = await holdLateWatchCommand(
        ledger: ledger,
        paths: paths,
        command: _log(5, '102:1', owner: '8@3f2a9c1e'),
        now: now,
      );
      expect(held, isFalse);
      expect(await ledger.heldCommands('8@3f2a9c1e'), isEmpty);
      expect(paths.commands.listSync().where((e) => e.path.contains('cmd-')), isEmpty);
    });

    test(
      'a log above the last applied seq is held, with its values only in the payload file',
      () async {
        expect(await hold(_log(4, '102:2', reps: 12)), isTrue);
        final held = await ledger.heldCommands(_owner);
        expect(held, hasLength(1));
        final h = held.single;
        expect((h.sessionId, h.seq, h.owner), (_sid, 4, _owner));
        final payload =
            jsonDecode(File('${paths.commands.path}/${h.payload}').readAsStringSync()) as Map;
        expect((payload['command'] as Map)['values'], {
          'reps': 12,
          'weight': 62.5,
          'rir': 2,
          'weightUnit': null,
        });
        expect((payload['plan'] as Map)['exerciseId'], 45);
        expect(
          await hold(_log(4, '102:2', reps: 12)),
          isFalse,
          reason: 'the second copy of a held command',
        );
        expect(await ledger.heldCommands(_owner), hasLength(1));
      },
    );

    test("a late log is held under the command's own account, not the signed-in one", () async {
      const other = '9@3f2a9c1e';
      const session = '0193f1a2-7b00-7c3d-8e4f-00000000cafe';
      expect(await hold(_log(4, '102:2', session: session, owner: other)), isTrue);
      expect((await ledger.heldCommands(other)).map((x) => (x.sessionId, x.seq)), [(session, 4)]);
      expect(await ledger.heldCommands(_owner), isEmpty);
    });

    test('a log at or below the last applied seq was applied before: dropped', () async {
      expect(await hold(_log(3, '102:2')), isFalse);
      expect(await ledger.heldCommands(_owner), isEmpty);
    });

    test('a late Pular, +30 s, select or pause means nothing any more: dropped', () async {
      expect(await hold(_pause(5)), isFalse);
      expect(
        await hold(
          const WatchLinkCommand.skipRest(owner: _owner, sessionId: _sid, seq: 6, rest: _restEnd),
        ),
        isFalse,
      );
      expect(await ledger.heldCommands(_owner), isEmpty);
    });

    test('a log of a session the phone never knew is held without a plan', () async {
      const other = '0193f1a2-7b00-7c3d-8e4f-000000000009';
      expect(await hold(_log(1, '102:1', session: other)), isTrue);
      final h = (await ledger.heldCommands(_owner)).single;
      final payload =
          jsonDecode(File('${paths.commands.path}/${h.payload}').readAsStringSync()) as Map;
      expect(payload['plan'], isNull);
    });
  });

  test('WatchSetPlan round-trips through its file', () {
    final p = _plan['102:1']!;
    expect(WatchSetPlan.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, Object?>), p);
  });

  group('queued commands (cmd_inbox/, PROTOCOL §8)', () {
    late Directory dir;
    late WatchPaths paths;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('freya-link-');
      paths = WatchPaths(Directory('${dir.path}/$watchDirName'));
      await paths.ensure();
    });

    tearDown(() => dir.delete(recursive: true));

    void queue(String name, String text) =>
        File('${paths.cmdInbox.path}/$name').writeAsStringSync(text);

    test(
      'route each command oldest first, unreadable ones to quarantine (Revisar), folder empty',
      () async {
        queue('300-c.json', encodeWatchLink(_pause(3)));
        queue('100-a.json', encodeWatchLink(_log(1, '102:1')));
        queue('200-b.json', '{"v":2,"kind":"cmd"}');
        queue('250-x.json', encodeWatchLink(const WatchLinkStatus()));
        final routed = <int>[];
        final done = <int>[];
        expect(
          await drainQueuedWatchCommands(
            paths,
            (c) async {
              routed.add(c.seq!);
              return c.seq == 1;
            },
            onDone: (c) => done.add(c.seq!),
          ),
          2,
        );
        expect(routed, [1, 3]);
        expect(done, [1], reason: 'only what the route finished is confirmed to the watch (M5)');
        expect(paths.cmdInbox.listSync().map((e) => e.path.split('/').last), ['300-c.json']);
        expect(await drainQueuedWatchCommands(paths, (c) async => true), 1);
        expect(paths.cmdInbox.listSync(), isEmpty);
        expect(paths.quarantine.listSync().map((e) => e.path.split('/').last).toSet(), {
          '200-b.json',
          '250-x.json',
        });
      },
    );

    test('a command the route did not finish (full) stays queued', () async {
      queue('100-a.json', encodeWatchLink(_log(1, '102:1')));
      final done = <int>[];
      expect(
        await drainQueuedWatchCommands(paths, (c) async => false, onDone: (c) => done.add(c.seq!)),
        1,
      );
      expect(paths.cmdInbox.listSync(), hasLength(1));
      expect(done, isEmpty, reason: 'not confirmed: the watch keeps it');
    });

    test('acks (M5): one per account and session, each seq once, at most 500 seqs each', () {
      const other = '0193f1a2-7b00-7c3d-8e4f-00000000000b';
      final acks = watchLinkAcksFor([
        _log(2, '102:1'),
        _log(1, '102:1'),
        _log(2, '102:1'),
        _log(1, '102:1', session: other),
        _log(5, '102:1', owner: '9@aaaaaaaa'),
        const WatchLinkCommand.select(owner: _owner, sessionId: _sid, setKey: '102:1'),
        for (var i = 10; i < 512; i++) _log(i, '102:1'),
      ]);
      String key(WatchLinkAck a) => '${a.owner} ${a.sessionId}';
      expect(acks.map(key).toList(), [
        '$_owner $_sid',
        '$_owner $_sid',
        '$_owner $other',
        '9@aaaaaaaa $_sid',
      ]);
      expect(acks[0].seqs, [1, 2, for (var i = 10; i < 508; i++) i]);
      expect(acks[0].seqs, hasLength(watchLinkAckMaxSeqs));
      expect(acks[1].seqs, [508, 509, 510, 511]);
      expect(acks[2].seqs, [1]);
      expect(acks[3].seqs, [5]);
      expect(watchLinkAcksFor([]), isEmpty);
    });

    test('the logout wipe deletes queued commands too', () async {
      final ledger = await WatchLedger.memory();
      queue('100-a.json', encodeWatchLink(_log(1, '102:1')));
      await wipeWatchLinkFor(ledger, paths, _owner);
      expect(paths.cmdInbox.listSync(), isEmpty);
      await ledger.close();
    });

    test("the logout wipe keeps another account's queued and kept-ahead commands", () async {
      final ledger = await WatchLedger.memory();
      const other = '8@3f2a9c1e';
      queue('100-a.json', encodeWatchLink(_log(1, '102:1')));
      queue('200-b.json', encodeWatchLink(_log(1, '102:1', owner: other)));
      queue('300-c.json', 'not a command');
      await paths.commands.create(recursive: true);
      File(
        '${paths.commands.path}/ahead-$_sid-2.json',
      ).writeAsStringSync(encodeWatchLink(_log(2, '102:2')));
      const otherSid = '0193f1a2-7b00-7c3d-8e4f-00000000beef';
      File(
        '${paths.commands.path}/ahead-$otherSid-2.json',
      ).writeAsStringSync(encodeWatchLink(_log(2, '102:2', session: otherSid, owner: other)));
      expect(await aheadWatchLogs(paths, _owner), hasLength(1), reason: 'only its own');
      await wipeWatchLinkFor(ledger, paths, _owner);
      expect(paths.cmdInbox.listSync().map((e) => e.path.split('/').last), ['200-b.json']);
      expect(await aheadWatchLogs(paths, other), hasLength(1));
      expect(
        paths.commands.listSync().where((e) => e.path.contains('ahead-$_sid')),
        isEmpty,
      );
      await ledger.close();
    });
  });
}
