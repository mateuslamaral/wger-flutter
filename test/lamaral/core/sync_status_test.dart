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

// Freya (lamaral fork) — hook H10 (tool/lamaral/patches/20_hooks.py): a sync error that a later sync outlived.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:powersync/powersync.dart' show SyncStatus;
// The merge PowerSync itself applies to each status update (identity of a kept error).
// ignore: implementation_imports, invalid_use_of_internal_member
import 'package:powersync/src/sync/status_update.dart' show SyncStatusUpdate;
import 'package:wger/lamaral/sync_status.dart';

import '../../helpers/sync_status.dart';

final _t0 = DateTime.utc(2026, 12, 28, 21);
final _t1 = _t0.add(const Duration(seconds: 20));
final _t2 = _t1.add(const Duration(seconds: 20));

/// What PowerSync 2.6.1 stores when a write-checkpoint request was refused with an expired JWT.
final _jwtExpired = Exception('SyncResponseException: 401 [PSYNC_S2103] JWT has expired');

void main() {
  late StreamController<SyncStatus> source;
  late List<SyncStatus> seen;
  late StreamSubscription<SyncStatus> sub;

  setUp(() {
    source = StreamController<SyncStatus>();
    seen = [];
    sub = freyaHideOutlivedSyncErrors(source.stream).listen(seen.add);
  });

  tearDown(() async {
    await sub.cancel();
    await source.close();
  });

  /// The status the app sees after PowerSync emits [status].
  Future<SyncStatus> send(SyncStatus status) async {
    source.add(status);
    await pumpEventQueue();
    return seen.last;
  }

  test('the expired-JWT upload error clears once connected and a newer sync has completed', () async {
    // Failed write-checkpoint request: PowerSync stores it as the upload error.
    var s = await send(
      buildSyncStatus(connected: true, lastSyncedAt: _t0, uploadError: _jwtExpired),
    );
    expect(s.anyError, same(_jwtExpired));

    // The retry succeeds on the empty-queue path, which never resets the upload error; the next checkpoint
    // is applied (lastSyncedAt moves) with the old error still attached.
    s = await send(buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: _jwtExpired));
    expect(s.anyError, isNull);
    expect(s.connected, isTrue);
    expect(s.lastSyncedAt, _t1);
  });

  test('a current error still shows: no newer sync yet', () async {
    await send(buildSyncStatus(connected: true, lastSyncedAt: _t0));
    final s = await send(
      buildSyncStatus(connected: true, lastSyncedAt: _t0, uploadError: _jwtExpired),
    );
    expect(s.anyError, same(_jwtExpired));
  });

  test('a current error still shows: a newer sync while disconnected does not clear it', () async {
    await send(buildSyncStatus(connected: true, lastSyncedAt: _t0, downloadError: _jwtExpired));
    final s = await send(buildSyncStatus(lastSyncedAt: _t1, downloadError: _jwtExpired));
    expect(s.anyError, same(_jwtExpired));
  });

  test('a new failure after the sync shows again, and clears after the next sync', () async {
    await send(buildSyncStatus(connected: true, lastSyncedAt: _t0, uploadError: _jwtExpired));
    expect(
      (await send(
        buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: _jwtExpired),
      )).anyError,
      isNull,
    );

    final again = Exception('SyncResponseException: 503 Service Unavailable');
    var s = await send(buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: again));
    expect(s.anyError, same(again));

    s = await send(buildSyncStatus(connected: true, lastSyncedAt: _t2, uploadError: again));
    expect(s.anyError, isNull);
  });

  test('the first status already carrying an error shows it, even before any sync', () async {
    final s = await send(buildSyncStatus(connected: true, uploadError: _jwtExpired));
    expect(s.anyError, same(_jwtExpired));
  });

  test('a cleared download error keeps a current upload error', () async {
    final up = Exception('upload refused');
    await send(buildSyncStatus(connected: true, lastSyncedAt: _t0, downloadError: _jwtExpired));
    final s = await send(
      buildSyncStatus(
        connected: true,
        lastSyncedAt: _t1,
        downloadError: _jwtExpired,
        uploadError: up,
      ),
    );
    expect(s.downloadError, isNull);
    expect(s.uploadError, same(up));
    expect(s.anyError, same(up));
  });

  test('a status without errors passes through unchanged', () async {
    final status = buildSyncStatus(connected: true, uploading: true, lastSyncedAt: _t0);
    expect(await send(status), same(status));
  });

  test('a hidden error stays hidden while the stream reconnects', () async {
    await send(buildSyncStatus(connected: true, lastSyncedAt: _t0, uploadError: _jwtExpired));
    expect(
      (await send(
        buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: _jwtExpired),
      )).anyError,
      isNull,
    );

    // Reconnect: PowerSync keeps the same stale object while connected drops and comes back.
    var s = await send(
      buildSyncStatus(connecting: true, lastSyncedAt: _t1, uploadError: _jwtExpired),
    );
    expect(s.anyError, isNull);
    s = await send(buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: _jwtExpired));
    expect(s.anyError, isNull);

    // A failure during the reconnect is a new object and shows.
    final refused = Exception('SyncResponseException: 401 [PSYNC_S2101] JWT signature invalid');
    s = await send(
      buildSyncStatus(
        connecting: true,
        lastSyncedAt: _t1,
        downloadError: refused,
        uploadError: _jwtExpired,
      ),
    );
    expect(s.anyError, same(refused));
  });

  test(
    "built through PowerSync's own status merge: the stale error is the same object, and clears",
    () async {
      // ignore: invalid_use_of_internal_member
      var raw = const SyncStatus.uninitialized();
      Future<SyncStatus> apply(SyncStatusUpdate u) {
        raw = u.applyTo(raw);
        return send(raw);
      }

      raw = buildSyncStatus(connected: true, lastSyncedAt: _t0);
      await send(raw);
      // The write-checkpoint request is refused: PowerSync stores the error.
      var s = await apply(SyncStatusUpdate(uploadError: _jwtExpired));
      expect(s.anyError, same(_jwtExpired));
      // Later updates without an error keep the stored one (that is the bug) ...
      await apply(SyncStatusUpdate(uploading: false));
      expect(raw.uploadError, same(_jwtExpired));
      // ... and once a newer checkpoint is applied, the app no longer shows it.
      raw = buildSyncStatus(connected: true, lastSyncedAt: _t1, uploadError: raw.uploadError);
      s = await send(raw);
      expect(s.anyError, isNull);
    },
  );
}
