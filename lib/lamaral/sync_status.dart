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

// Freya (lamaral fork) — hook H10 (tool/lamaral/patches/20_hooks.py)

import 'package:logging/logging.dart';
import 'package:powersync/powersync.dart' show SyncStatus;
// Keeps the two internal fields when rebuilding a status (powersync is pinned in pubspec.lock).
// ignore: implementation_imports, invalid_use_of_internal_member
import 'package:powersync/src/sync/sync_status.dart' show InternalSyncStatusAccess;

final _logger = Logger('Freya.syncStatus');

/// Hides a sync error that a later completed sync has outlived.
///
/// PowerSync 2.6.1 can keep an upload error after sync has recovered. When the upload queue is empty, the upload
/// loop asks the service for a write checkpoint. If that request is refused (after a token renewal: "JWT has
/// expired"), the error is stored as `uploadError`. The successful retry then leaves the loop on its empty-queue
/// branch, which never clears it (`StreamingSyncImplementation._crudUploadIteration`). The status keeps reading
/// "error" while Freya is connected and syncing.
///
/// An error is outlived when, still the same error object, it is seen while connected with a newer `lastSyncedAt`
/// than when it first appeared. Such a full sync can only be applied with the upload queue empty, so the work
/// behind the error is done. A failure after that is a new error object and shows again (PowerSync emits a fresh
/// one on every failed attempt). Once hidden, an error stays hidden until PowerSync reports a different one, so a
/// reconnect does not bring the old message back. Upload and download errors are tracked on their own.
Stream<SyncStatus> freyaHideOutlivedSyncErrors(Stream<SyncStatus> statuses) {
  final upload = _ErrorTracker('upload');
  final download = _ErrorTracker('download');
  return statuses.map((status) {
    final hideUpload = upload.outlived(status.uploadError, status);
    final hideDownload = download.outlived(status.downloadError, status);
    if (!hideUpload && !hideDownload) {
      return status;
    }
    // ignore: invalid_use_of_internal_member
    return SyncStatus(
      connected: status.connected,
      connecting: status.connecting,
      lastSyncedAt: status.lastSyncedAt,
      downloadProgress: status.downloadProgress,
      downloading: status.downloading,
      uploading: status.uploading,
      downloadError: hideDownload ? null : status.downloadError,
      uploadError: hideUpload ? null : status.uploadError,
      priorityStatusEntries: status.priorityStatusEntries,
      // ignore: invalid_use_of_internal_member
      streamSubscriptions: status.internalSubscriptions,
      // ignore: invalid_use_of_internal_member
      lastAppliedCheckpoint: status.lastAppliedCheckpoint,
    );
  });
}

class _ErrorTracker {
  _ErrorTracker(this.kind);

  final String kind;
  Object? _error;
  DateTime? _syncedAtFirstSeen;
  bool _hidden = false;

  /// Whether [error] (the status's current upload or download error) has been outlived by a completed sync.
  ///
  /// Once outlived, the same error object stays hidden, also while the stream reconnects (connected goes false for
  /// a moment): it is the old error, not a new failure. A new failure is a new object and is tracked afresh.
  bool outlived(Object? error, SyncStatus status) {
    if (error == null) {
      _error = null;
      _hidden = false;
      return false;
    }
    if (!identical(error, _error)) {
      _error = error;
      _syncedAtFirstSeen = status.lastSyncedAt;
      _hidden = false;
      return false;
    }
    if (_hidden) {
      return true;
    }
    final syncedAt = status.lastSyncedAt;
    final first = _syncedAtFirstSeen;
    _hidden = status.connected && syncedAt != null && (first == null || syncedAt.isAfter(first));
    if (_hidden) {
      _logger.info('Hiding the $kind error a later sync outlived: $error');
    }
    return _hidden;
  }
}
