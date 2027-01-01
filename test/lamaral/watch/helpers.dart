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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §12. Synthetic data only (W-F10).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/paths.dart';

import '../../helpers/in_memory_drift.dart';

/// The fixtures' owner tag (synthetic).
const fixtureOwner = '7@3f2a9c1e';

/// "Now" for every import test: 1 h after the fixtures' session start.
final testNow = DateTime.utc(2026, 12, 17, 13);

const fixtureSessionId = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';
const fixtureLogId = '0193f1a2-7b40-7a11-9b22-0c0d0e0f1011';

/// A fixture as a fresh mutable map.
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/lamaral/watch/fixtures/$name.json').readAsStringSync())
        as Map<String, Object?>;

Map<String, Object?> sub(Map<String, Object?> m, String key) => m[key]! as Map<String, Object?>;

/// A log_upsert event (fixture) with overrides; [logId]/[rev]/[log] change the log, [session] the session.
Map<String, Object?> logEvent({
  String logId = fixtureLogId,
  int rev = 1,
  String owner = fixtureOwner,
  Map<String, Object?> log = const {},
  Map<String, Object?> session = const {},
}) {
  final e = fixture('event_log_upsert');
  e['owner'] = owner;
  e['id'] = logId;
  sub(e, 'log')
    ..['id'] = logId
    ..['rev'] = rev
    ..addAll(log);
  sub(e, 'session').addAll(session);
  return e;
}

Map<String, Object?> sessionEvent(
  String kind, {
  String owner = fixtureOwner,
  Map<String, Object?> session = const {},
}) {
  final e = fixture('event_$kind');
  e['owner'] = owner;
  sub(e, 'session').addAll(session);
  return e;
}

/// A synthetic UUID v7 for test ids.
String uuid(int n) => '0193f1a2-7b40-7a11-9b22-${n.toRadixString(16).padLeft(12, '0')}';

/// The refs (and W-F3 pairs) a copy of routine 3 (day 11: entries 101–105) and routine 4 (day 12: 106–108) records.
final Map<WatchRefKind, List<int>> fixtureRefs = {
  WatchRefKind.routine: [3, 4],
  WatchRefKind.day: [11, 12],
  WatchRefKind.slot: [101, 102, 103, 104, 105, 106, 107, 108],
  WatchRefKind.exercise: [12, 31, 45, 70, 81, 82, 99],
  WatchRefKind.routineDay: [watchRefPair(3, 11), watchRefPair(4, 12)],
  WatchRefKind.daySlot: [
    for (final e in [101, 102, 103, 104, 105]) watchRefPair(11, e),
    for (final e in [106, 107, 108]) watchRefPair(12, e),
  ],
  WatchRefKind.slotExercise: [
    for (final (e, x) in [
      (101, 45),
      (102, 45),
      (103, 81),
      (104, 82),
      (105, 12),
      (106, 31),
      (107, 70),
      (108, 99),
    ])
      watchRefPair(e, x),
  ],
};

class WatchTestEnv {
  WatchTestEnv._(this.dir, this.paths, this.ledger, this.db);

  final Directory dir;
  final WatchPaths paths;
  final WatchLedger ledger;
  DriftPowersyncDatabase db;
  DateTime now = testNow;
  int _seq = 0;

  static Future<WatchTestEnv> create({bool seed = true}) async {
    final dir = await Directory.systemTemp.createTemp('freya-watch-');
    final paths = WatchPaths(Directory('${dir.path}/$watchDirName'));
    await paths.ensure();
    final env = WatchTestEnv._(dir, paths, await WatchLedger.memory(), await openWatchDb());
    if (seed) {
      await env.seed();
    }
    return env;
  }

  /// Routine 3 (and 4) synced locally, and the refs a copy for [fixtureOwner] would have recorded.
  Future<void> seed({String owner = fixtureOwner}) async {
    await seedRoutine(db, 3);
    await seedRoutine(db, 4);
    await ledger.addRefs(owner, fixtureRefs, now);
  }

  WatchImporter importer({Future<void> Function()? beforeLogWrite}) => WatchImporter(
    paths: paths,
    ledger: ledger,
    db: db,
    now: () => now,
    debugBeforeLogWrite: beforeLogWrite,
  );

  /// Two confirmation passes around a checkpoint (R2-1): the first records when the upload queue was seen free of
  /// the ids, the second sees a checkpoint strictly after it. Returns whether the second pass changed a state.
  Future<bool> checkpoint(WatchImporter imp, {String owner = fixtureOwner}) async {
    await imp.confirm(owner: owner, lastSyncedAt: now);
    now = now.add(const Duration(minutes: 1));
    return imp.confirm(owner: owner, lastSyncedAt: now);
  }

  Future<WatchImportReport> scan({String? owner = fixtureOwner, bool optedIn = true}) =>
      importer().scan(owner: owner, optedIn: optedIn);

  /// Writes an event to the inbox as native would (`<millis>-<uuid>.json`), receivedAt increasing.
  File drop(Object? event, {String? raw}) {
    _seq++;
    final f = File('${paths.inbox.path}/${1797510000000 + _seq}-file$_seq.json');
    f.writeAsStringSync(raw ?? jsonEncode(event));
    return f;
  }

  List<String> names(Directory d) =>
      d.existsSync() ? (d.listSync().map((e) => e.path.split('/').last).toList()..sort()) : [];

  Future<int> count(String table) async =>
      (await db.customSelect('SELECT count(*) AS c FROM $table').getSingle()).read<int>('c');

  Future<void> dispose() async {
    await ledger.close();
    await db.close();
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

/// The in-memory drift DB of the app plus PowerSync's `ps_crud` (the confirmation reads it).
Future<DriftPowersyncDatabase> openWatchDb() async {
  final db = await openTestDatabase();
  await db.customStatement(
    'CREATE TABLE IF NOT EXISTS ps_crud (id INTEGER PRIMARY KEY AUTOINCREMENT, data TEXT, tx_id INTEGER)',
  );
  return db;
}

Future<void> seedRoutine(DriftPowersyncDatabase db, int id) => db.customStatement(
  'INSERT OR IGNORE INTO manager_routine (id, name, description, created, start, "end", is_template, '
  "is_public, fit_in_week) VALUES (?, 'Rotina', '', '2026-12-01T00:00:00.000Z', '2026-12-01', '2027-02-01', "
  '0, 0, 0)',
  [id],
);

/// A pending upload for [id] in PowerSync's queue.
Future<void> queueUpload(DriftPowersyncDatabase db, String id) => db.customStatement(
  'INSERT INTO ps_crud (data, tx_id) VALUES (?, 1)',
  [
    jsonEncode({'op': 'PUT', 'type': 'manager_workoutlog', 'id': id}),
  ],
);

/// Records the native channel's calls.
class FakeWatchChannel extends FreyaWatchChannel {
  FakeWatchChannel() : super(channel: const MethodChannel('test.freya.watch'));

  final calls = <(String, String?)>[];
  bool fail = false;

  /// The watch's queue report as the native side returns it (null: a watch app that doesn't report).
  String? watchQueueReport;

  @override
  Future<String?> watchQueue() async => watchQueueReport;

  /// The watch app's `freya_follow` (an older app: false).
  bool follows = true;

  @override
  Future<bool> watchFollows() async => follows;

  List<Map<String, Object?>> get contexts => [
    for (final (m, a) in calls)
      if (m == 'updateContext') jsonDecode(a!) as Map<String, Object?>,
  ];

  @override
  Stream<void> get inboxChanged => const Stream.empty();

  @override
  Future<bool> updateContext(String json) async {
    calls.add(('updateContext', json));
    return !fail;
  }

  @override
  Future<bool> transferAck(String json) async {
    calls.add(('transferAck', json));
    return !fail;
  }

  @override
  Future<WatchStartResult> startWatchApp({bool led = false}) async {
    calls.add(('startWatchApp', led ? 'led' : null));
    return WatchStartResult.started;
  }

  @override
  Future<WatchDeviceStatus> status() async => const WatchDeviceStatus(supported: true);
}
