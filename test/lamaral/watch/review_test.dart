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

// Freya (lamaral fork) — Revisar: late Together commands (health review §4.2, "Needs"). Synthetic data only (W-F10).

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/review.dart';

import 'helpers.dart';

const _sid = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';

const _plan = WatchSetPlan(
  slotEntryId: 102,
  exerciseId: 45,
  routineId: 3,
  iteration: 2,
  repetitionsUnitId: 1,
  weightUnitId: 1,
  repetitionsTarget: 8,
  weightTarget: 60,
  rirTarget: 2,
  dayId: 11,
);

void main() {
  late WatchTestEnv env;

  setUp(() async => env = await WatchTestEnv.create());
  tearDown(() => env.dispose());

  Future<String> addSession(String id, DateTime start, {int routineId = 3}) async {
    await env.db
        .into(env.db.workoutSessionTable)
        .insert(WorkoutSession(id: id, routineId: routineId, datetimeStart: start).toCompanion());
    return id;
  }

  Future<void> holdLog({
    String session = _sid,
    int seq = 4,
    bool withPlan = true,
    WatchLinkValues values = const WatchLinkValues(reps: 12, weight: 62.5, rir: 1),
  }) async {
    if (withPlan) {
      await writeWatchLinkPlan(
        env.paths,
        WatchLinkSession(sessionId: session, owner: fixtureOwner, sets: const {'102:2': _plan}),
      );
    }
    await holdLateWatchCommand(
      ledger: env.ledger,
      paths: env.paths,
      command: WatchLinkCommand.log(
        owner: fixtureOwner,
        at: 1797509190000,
        sessionId: session,
        seq: seq,
        setKey: '102:2',
        values: values,
      ),
      now: env.now,
    );
  }

  Future<List<WatchLateCommandItem>> late() async => (await loadWatchReview(
    env.importer(),
    fixtureOwner,
  )).whereType<WatchLateCommandItem>().toList();

  test('a held late set is listed with its values and plan', () async {
    await holdLog();
    final items = await late();
    expect(items, hasLength(1));
    final it = items.single;
    expect(it.setKey, '102:2');
    expect(it.values, const WatchLinkValues(reps: 12, weight: 62.5, rir: 1));
    expect(it.plan, _plan);
    expect(it.canKeep, isTrue);
  });

  test(
    'Manter writes one new phone row into the workout it belongs to, then the item goes',
    () async {
      await env.db
          .into(env.db.workoutSessionTable)
          .insert(
            WorkoutSession(
              id: _sid,
              routineId: 3,
              datetimeStart: env.now.subtract(const Duration(hours: 1)),
            ).toCompanion(),
          );
      // A newer workout on the same day: the set still goes to its own one.
      await env.db
          .into(env.db.workoutSessionTable)
          .insert(
            WorkoutSession(
              id: '0193f1a2-7b00-7c3d-8e4f-0000000000aa',
              routineId: 3,
              datetimeStart: env.now.subtract(const Duration(minutes: 10)),
            ).toCompanion(),
          );
      await holdLog();
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      final rows = await env.db.select(env.db.workoutLogTable).get();
      expect(rows, hasLength(1));
      final r = rows.single;
      expect(
        (r.sessionId, r.exerciseId, r.slotEntryId, r.repetitions, r.weight, r.rir),
        (_sid, 45, 102, 12, 62.5, 1),
      );
      expect(
        r.date.isAtSameMomentAs(DateTime.fromMillisecondsSinceEpoch(1797509190000, isUtc: true)),
        isTrue,
        reason: 'dated when the watch logged it',
      );
      expect(await late(), isEmpty);
      expect(env.names(env.paths.commands).where((n) => n.startsWith('cmd-')), isEmpty);
    },
  );

  test("Manter for a workout that is gone files the set into that day's session", () async {
    await holdLog();
    await watchActKeepLateCommand(env.importer(), (await late()).single);
    final rows = await env.db.select(env.db.workoutLogTable).get();
    expect(rows, hasLength(1));
    expect(rows.single.sessionId, isNot(_sid));
    expect(await env.count('manager_workoutsession'), 1);
    final created = (await env.db.select(env.db.workoutSessionTable).get()).single;
    expect(
      (created.routineId, created.dayId),
      (3, 11),
      reason: 'a created session carries its routine day',
    );
  });

  test("the day's session is one of that calendar day, of the set's routine first", () async {
    final local = env.now.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    await addSession(
      '0193f1a2-7b00-7c3d-8e4f-0000000000b1',
      day.subtract(const Duration(hours: 2)),
    );
    await addSession(
      '0193f1a2-7b00-7c3d-8e4f-0000000000b2',
      DateTime(local.year, local.month, local.day + 1, 9),
    );
    await addSession('0193f1a2-7b00-7c3d-8e4f-0000000000b3', day.add(const Duration(hours: 1)));
    await addSession(
      '0193f1a2-7b00-7c3d-8e4f-0000000000b4',
      day.add(const Duration(hours: 2)),
      routineId: 4,
    );
    await holdLog();
    await watchActKeepLateCommand(env.importer(), (await late()).single);
    final row = (await env.db.select(env.db.workoutLogTable).get()).single;
    expect(row.sessionId, '0193f1a2-7b00-7c3d-8e4f-0000000000b3');
    expect(await env.count('manager_workoutsession'), 4, reason: 'none created');
  });

  test(
    "part 2: Manter keeps the unit the watch logged in, for a new row and an edit; none: the row's",
    () async {
      await addSession(_sid, env.now.subtract(const Duration(hours: 1)));
      await holdLog(values: const WatchLinkValues(reps: 9, weight: 135, rir: null, weightUnit: 2));
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      expect((await env.db.select(env.db.workoutLogTable).getSingle()).weightUnitId, 2);
      // An edit without a unit: the row keeps its own (not the plan's 1).
      await holdLog(seq: 5, values: const WatchLinkValues(reps: 10, weight: 135, rir: null));
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      var row = await env.db.select(env.db.workoutLogTable).getSingle();
      expect((row.repetitions, row.weightUnitId), (10, 2));
      await holdLog(
        seq: 6,
        values: const WatchLinkValues(reps: 9, weight: 60, rir: null, weightUnit: 1),
      );
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      row = await env.db.select(env.db.workoutLogTable).getSingle();
      expect((row.weight, row.weightUnitId), (60, 1));
    },
  );

  test('Manter of a later edit updates the row the phone already has for that set', () async {
    await addSession(_sid, env.now.subtract(const Duration(hours: 1)));
    const logId = '0193f1a2-7b00-7c3d-8e4f-0000000000c1';
    await env.db
        .into(env.db.workoutLogTable)
        .insert(
          _plan
              .toLog(
                sessionId: _sid,
                values: const WatchLinkValues(reps: 8, weight: 60, rir: 2),
                date: env.now,
              )
              .toCompanion()
              .copyWith(id: const Value(logId)),
        );
    await env.ledger.setLinkRow(_sid, '102:2', logId, env.now);
    await holdLog(values: const WatchLinkValues(reps: 9, weight: 60, rir: null));
    await watchActKeepLateCommand(env.importer(), (await late()).single);
    final rows = await env.db.select(env.db.workoutLogTable).get();
    expect(rows.map((r) => (r.id, r.repetitions, r.rir)), [(logId, 9, null)]);
  });

  test(
    'several late edits of one set are one item, the newest; Manter writes one row and clears them all',
    () async {
      await holdLog(seq: 4, values: const WatchLinkValues(reps: 10, weight: 60, rir: 2));
      await holdLog(seq: 6, values: const WatchLinkValues(reps: 11, weight: 60, rir: 2));
      await holdLog(seq: 5, values: const WatchLinkValues(reps: 12, weight: 60, rir: 2));
      final items = await late();
      expect(items, hasLength(1));
      expect(
        (items.single.held.seq, items.single.values!.reps, items.single.older.length),
        (6, 11, 2),
      );
      await watchActKeepLateCommand(env.importer(), items.single);
      expect((await env.db.select(env.db.workoutLogTable).get()).map((r) => r.repetitions), [11]);
      expect(await env.ledger.heldCommands(fixtureOwner), isEmpty);
    },
  );

  test('without its plan it can only be discarded', () async {
    await holdLog(withPlan: false);
    final it = (await late()).single;
    expect(it.canKeep, isFalse);
    await watchActKeepLateCommand(env.importer(), it);
    expect(await env.db.select(env.db.workoutLogTable).get(), isEmpty);
    expect(await late(), hasLength(1), reason: 'nothing kept, still waiting');
  });

  test('Descartar drops it and its payload; nothing is written', () async {
    await holdLog();
    await watchActDiscardLateCommand(env.importer(), (await late()).single);
    expect(await late(), isEmpty);
    expect(await env.db.select(env.db.workoutLogTable).get(), isEmpty);
    expect(env.names(env.paths.commands).where((n) => n.startsWith('cmd-')), isEmpty);
  });

  test(
    'a resolved late set that arrives again is not a second item; a later edit updates its row',
    () async {
      await holdLog(seq: 7);
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      await holdLog(seq: 7);
      expect(await late(), isEmpty, reason: 'the copy of seq 7 is a replay now');
      await holdLog(seq: 8, values: const WatchLinkValues(reps: 13, weight: 62.5, rir: 1));
      await watchActKeepLateCommand(env.importer(), (await late()).single);
      expect((await env.db.select(env.db.workoutLogTable).get()).map((r) => r.repetitions), [13]);
    },
  );

  test('an unreadable payload is listed with only Descartar, never dropped unseen', () async {
    await holdLog();
    final name = env.names(env.paths.commands).firstWhere((n) => n.startsWith('cmd-'));
    File('${env.paths.commands.path}/$name').writeAsStringSync('{');
    final it = (await late()).single;
    expect((it.canKeep, it.values), (false, null));
    expect(await env.ledger.heldCommands(fixtureOwner), hasLength(1));
    await watchActKeepLateCommand(env.importer(), it);
    expect(await env.db.select(env.db.workoutLogTable).get(), isEmpty);
    await watchActDiscardLateCommand(env.importer(), it);
    expect(await env.ledger.heldCommands(fixtureOwner), isEmpty);
  });

  test(
    'deciding on a later set does not drop an earlier one still on its way from the watch',
    () async {
      await holdLog(seq: 5);
      await watchActDiscardLateCommand(env.importer(), (await late()).single);
      await holdLog(seq: 4, values: const WatchLinkValues(reps: 9, weight: 62.5, rir: 1));
      final items = await late();
      expect(items, hasLength(1), reason: 'set 4 was never decided on');
      expect((items.single.held.seq, items.single.values?.reps), (4, 9));
      await holdLog(seq: 5);
      expect(await late(), hasLength(1), reason: 'a copy of the discarded set 5 is a replay');
    },
  );

  test('a copy of a held set fills in the values the app lost before writing them', () async {
    await holdLog();
    // The app stopped after the ledger row and before the file.
    final name = env.names(env.paths.commands).firstWhere((n) => n.startsWith('cmd-'));
    File('${env.paths.commands.path}/$name').deleteSync();
    await holdLog();
    final it = (await late()).single;
    expect(it.values, const WatchLinkValues(reps: 12, weight: 62.5, rir: 1));
  });

  test('a held row whose payload file is missing is dropped', () async {
    await holdLog();
    final name = env.names(env.paths.commands).firstWhere((n) => n.startsWith('cmd-'));
    File('${env.paths.commands.path}/$name').deleteSync();
    expect(await late(), isEmpty);
    expect(await env.ledger.heldCommands(fixtureOwner), isEmpty);
  });
}
