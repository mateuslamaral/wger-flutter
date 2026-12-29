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
);

void main() {
  late WatchTestEnv env;

  setUp(() async => env = await WatchTestEnv.create());
  tearDown(() => env.dispose());

  Future<void> holdLog({String session = _sid, int seq = 4, bool withPlan = true}) async {
    if (withPlan) {
      await writeWatchLinkPlan(
        env.paths,
        WatchLinkSession(sessionId: session, owner: fixtureOwner, sets: const {'102:2': _plan}),
      );
    }
    await holdLateWatchCommand(
      ledger: env.ledger,
      paths: env.paths,
      owner: fixtureOwner,
      command: WatchLinkCommand.log(
        sessionId: session,
        seq: seq,
        setKey: '102:2',
        values: const WatchLinkValues(reps: 12, weight: 62.5, rir: 1),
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
      expect(r.date.isAtSameMomentAs(env.now), isTrue);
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
  });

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

  test('an unreadable payload is dropped instead of listed', () async {
    await holdLog();
    final name = env.names(env.paths.commands).firstWhere((n) => n.startsWith('cmd-'));
    File('${env.paths.commands.path}/$name').writeAsStringSync('{');
    expect(await late(), isEmpty);
    expect(await env.ledger.heldCommands(fixtureOwner), isEmpty);
  });
}
