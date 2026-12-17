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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §12 (janitor_test), §14

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/module.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';

import '../reminders/helpers.dart' show SettableAuth, loggedIn;
import 'helpers.dart';

final _refProvider = Provider<Ref>((ref) => ref);

/// Refs written into the ledger FILE (the janitor opens it from disk).
Future<void> seedLedgerFile(WatchTestEnv env, String owner) async {
  final l = await WatchLedger.openFile(env.paths.ledger);
  await l.addRefs(owner, {
    WatchRefKind.routine: [3],
    WatchRefKind.day: [11],
    WatchRefKind.slot: [102],
    WatchRefKind.exercise: [45],
  }, testNow);
  await l.close();
}

void main() {
  test(
    'watch=off: drains the inbox with the pure-Dart import, then deletes freya_watch/',
    () async {
      final env = await WatchTestEnv.create(seed: false);
      await seedRoutine(env.db, 3);
      await seedLedgerFile(env, fixtureOwner);
      env.drop(logEvent());
      final r = await watchDrainAndDelete(
        paths: env.paths,
        db: env.db,
        owner: fixtureOwner,
        optedIn: true,
        now: () => testNow,
      );
      expect(r.imported, 1);
      expect(await env.count('manager_workoutlog'), 1);
      expect(env.paths.root.existsSync(), isFalse);
      await env.dispose();
    },
  );

  test(
    'without a logged-in, opted-in owner nothing is imported; the directory still goes',
    () async {
      for (final (owner, opted) in [(null, true), (fixtureOwner, false)]) {
        final env = await WatchTestEnv.create(seed: false);
        await seedRoutine(env.db, 3);
        await seedLedgerFile(env, fixtureOwner);
        env.drop(logEvent());
        await watchDrainAndDelete(
          paths: env.paths,
          db: env.db,
          owner: owner,
          optedIn: opted,
          now: () => testNow,
        );
        expect(await env.count('manager_workoutlog'), 0);
        expect(env.paths.root.existsSync(), isFalse);
        await env.dispose();
      }
    },
  );

  test('no directory → no-op', () async {
    final env = await WatchTestEnv.create(seed: false);
    env.paths.root.deleteSync(recursive: true);
    final r = await watchDrainAndDelete(paths: env.paths, db: env.db, owner: null, optedIn: false);
    expect(r.imported, 0);
    await env.dispose();
  });

  test(
    'WatchModule.janitor needs no native channel (a throwing channel is never called)',
    () async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      final env = await WatchTestEnv.create(seed: false);
      await seedRoutine(env.db, 3);
      final owner = watchOwnerTag('https://a.example', '7')!;
      await seedLedgerFile(env, owner);
      env.drop(logEvent(owner: owner));
      await SharedPreferencesAsync().setString(WatchOptInStore.key, owner);
      final channel = _ThrowingChannel();
      final c = ProviderContainer.test(
        overrides: [
          authProvider.overrideWith(() => SettableAuth(loggedIn(user: '7'))),
          driftPowerSyncDatabase.overrideWithValue(env.db),
          freyaWatchPathsProvider.overrideWith((_) async => env.paths),
          freyaWatchChannelProvider.overrideWithValue(channel),
        ],
      );
      await withClock(
        Clock.fixed(testNow),
        () => const WatchModule().janitor(c.read(_refProvider)),
      );
      expect(channel.touched, isFalse);
      expect(env.paths.root.existsSync(), isFalse);
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.key), isNull);
      expect(await env.count('manager_workoutlog'), 1, reason: 'drained before the delete');
      await env.dispose();
    },
  );
}

class _ThrowingChannel extends FreyaWatchChannel {
  _ThrowingChannel() : super(channel: const MethodChannel('test.freya.watch.throwing'));

  bool touched = false;

  @override
  Future<bool> updateContext(String json) {
    touched = true;
    throw MissingPluginException();
  }

  @override
  Future<bool> transferAck(String json) {
    touched = true;
    throw MissingPluginException();
  }
}
