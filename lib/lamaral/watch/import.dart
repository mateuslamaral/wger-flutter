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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.3 (import, confirmation, ack),
// §3.5; SECURITY-REVIEW W-F2, W-F3, W-F4, W-F5, W-F9

import 'dart:io';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/watch/export.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';

// W-F9: this file logs kinds, counts and fixed codes only — never an event, a payload or a value.
final _logger = Logger('Freya.watch.import');

/// Parse failures before a file goes to `quarantine/` (plan §3.3 step 1).
const int watchMaxParseFailures = 3;

/// Owner-mismatch and quarantined files are kept this long (plan §3.3 step 2, R2-9).
const Duration watchHoldFiles = Duration(days: 30);

/// Event dates: none later than now + 10 min, none older than 30 days (R2-8).
const Duration watchFutureSlack = Duration(minutes: 10);
const Duration watchMaxAge = Duration(days: 30);

/// Ids in a final state stay in the copy's `acked` list this long (PROTOCOL §1).
const Duration watchAckWindow = Duration(days: 14);

/// Bounds (PROTOCOL §5): reps 0–100 (seconds ≤ 3600, distance ≤ 100000), weight 0–500.
num watchRepsMax(String? type) => switch (type) {
  'seconds' => 3600,
  'minutes' => 60,
  'meters' => 100000,
  'kilometers' || 'miles' => 100,
  _ => 100,
};
const num watchWeightMax = 500;
const num watchRirMax = 10;

@immutable
class WatchImportReport {
  const WatchImportReport({
    this.imported = 0,
    this.skipped = 0,
    this.review = 0,
    this.quarantined = 0,
    this.mismatched = 0,
    this.failed = 0,
    this.waiting = 0,
  });

  final int imported;
  final int skipped;

  /// Held in Revisar by a phone-side check.
  final int review;
  final int quarantined;
  final int mismatched;

  /// Drift transactions that failed (the file stays in the inbox for the next scan).
  final int failed;

  /// Files left in the inbox because no account is logged in.
  final int waiting;

  bool get changed => imported + review + quarantined + mismatched > 0;

  WatchImportReport operator +(WatchImportReport o) => WatchImportReport(
    imported: imported + o.imported,
    skipped: skipped + o.skipped,
    review: review + o.review,
    quarantined: quarantined + o.quarantined,
    mismatched: mismatched + o.mismatched,
    failed: failed + o.failed,
    waiting: waiting + o.waiting,
  );
}

/// The unit lists of the synced tables (the copy's `units`; the import's unit check).
Future<WatchUnits> loadWatchUnits(DriftPowersyncDatabase db) async {
  Future<List<(int, String)>> rows(String table) async {
    try {
      final res = await db.customSelect('SELECT id, name FROM $table ORDER BY id').get();
      return [for (final r in res) (r.read<int>('id'), r.read<String>('name'))];
    } catch (e) {
      _logger.fine('unit table unavailable (${e.runtimeType})');
      return const [];
    }
  }

  return WatchUnits.fromRows(await rows('core_repetitionunit'), await rows('core_weightunit'));
}

enum _Act { none, insert, update }

/// Pure-Dart import (no platform channel: the watch=off janitor runs the same code, plan §14).
class WatchImporter {
  WatchImporter({
    required this.paths,
    required this.ledger,
    required this.db,
    DateTime Function()? now,
    @visibleForTesting this.debugBeforeLogWrite,
  }) : _now = now ?? clock.now;

  final WatchPaths paths;
  final WatchLedger ledger;
  final DriftPowersyncDatabase db;
  final DateTime Function() _now;

  /// Runs inside the drift transaction right before the log write (tests: a throwing hook proves the rollback).
  final Future<void> Function()? debugBeforeLogWrite;

  DateTime get now => _now().toUtc();

  // --- small DB helpers -----------------------------------------------------------------------------------------

  Future<bool> _exists(String table, Object id) async {
    try {
      final r = await db
          .customSelect('SELECT 1 FROM $table WHERE id = ? LIMIT 1', variables: [Variable(id)])
          .getSingleOrNull();
      return r != null;
    } catch (e) {
      _logger.fine('lookup in $table failed (${e.runtimeType})');
      return false;
    }
  }

  Future<bool> sessionExists(String id) => _exists('manager_workoutsession', id);

  Future<bool> logExists(String id) => _exists('manager_workoutlog', id);

  /// True when PowerSync still holds an upload for [id] (or the queue can't be read: undecided).
  Future<bool> _inUploadQueue(String id) async {
    try {
      final r = await db
          .customSelect(
            r"SELECT 1 FROM ps_crud WHERE json_extract(data, '$.id') = ? LIMIT 1",
            variables: [Variable(id)],
          )
          .getSingleOrNull();
      return r != null;
    } catch (e) {
      _logger.fine('upload queue unreadable (${e.runtimeType})');
      return true;
    }
  }

  // --- file moves ---------------------------------------------------------------------------------------------

  Future<File?> _moveTo(File f, Directory dir) async {
    try {
      await dir.create(recursive: true);
      return await f.rename(p.join(dir.path, p.basename(f.path)));
    } on FileSystemException catch (e) {
      _logger.fine('move failed (${e.osError?.errorCode})');
      return null;
    }
  }

  Future<void> _deleteFile(File f) async {
    try {
      if (f.existsSync()) {
        await f.delete();
      }
    } on FileSystemException catch (e) {
      _logger.fine('delete failed (${e.osError?.errorCode})');
    }
  }

  Future<void> _deletePayload(String? name) async {
    if (name != null) {
      await _deleteFile(File(p.join(paths.imported.path, name)));
    }
  }

  bool _expired(String name, DateTime now) {
    final ms = watchFileMillis(name);
    return ms != null &&
        DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).isBefore(now.subtract(watchHoldFiles));
  }

  // --- scan -----------------------------------------------------------------------------------------------------

  /// One pass over the inbox, oldest receivedAt first (plan §3.3 import). [owner] null (logged out) leaves every
  /// file where it is. Never throws for one bad file.
  Future<WatchImportReport> scan({required String? owner, required bool optedIn}) async {
    await paths.ensure();
    final now = this.now;
    var report = const WatchImportReport();
    await _recoverPending(now);
    await _sweepHeld(owner, now);
    for (final f in await watchEventFiles(paths.inbox)) {
      final name = p.basename(f.path);
      final String text;
      try {
        text = await f.readAsString();
      } on FileSystemException catch (e) {
        _logger.fine('inbox file unreadable now (${e.osError?.errorCode})');
        continue; // locked or gone: the next scan retries; not a parse failure
      }
      final parsed = parseWatchEvent(text);
      final e = parsed.event;
      if (e == null) {
        final n = await ledger.addFailure(name, now);
        _logger.info('watch event failed the strict parse (${parsed.error!.name}, attempt $n)');
        if (n >= watchMaxParseFailures && await _moveTo(f, paths.quarantine) != null) {
          await ledger.clearFailure(name);
          report += const WatchImportReport(quarantined: 1);
        }
        continue;
      }
      await ledger.clearFailure(name);
      if (owner == null) {
        report += const WatchImportReport(waiting: 1);
        continue;
      }
      if (e.owner != owner) {
        if (await _moveTo(f, paths.mismatch) != null) {
          report += const WatchImportReport(mismatched: 1);
        }
        continue;
      }
      try {
        report += await _importOne(f, e, optedIn: optedIn, now: now);
      } catch (err) {
        _logger.warning('watch import of a ${e.kind.wire} failed (${err.runtimeType})');
        report += const WatchImportReport(failed: 1);
      }
    }
    await ledger.prune(now);
    if (report.changed || report.failed > 0) {
      _logger.info(
        'watch import: ${report.imported} imported, ${report.review} to review, ${report.skipped} skipped, '
        '${report.quarantined} quarantined, ${report.mismatched} other account, ${report.failed} failed',
      );
    }
    return report;
  }

  /// A crash between the drift commit and the ledger update (W-F3): a `pending` row whose file already sits in
  /// `imported/` is finished (row present) or re-queued (row absent). A pending row whose file is still in the
  /// inbox is handled by the scan (pending counts as ours).
  Future<void> _recoverPending(DateTime now) async {
    for (final row in await ledger.rows(states: {WatchLedgerState.pending})) {
      final name = row.payload;
      final held = name == null ? null : File(p.join(paths.imported.path, name));
      if (held == null || !held.existsSync()) {
        if (name == null) {
          // No file of its own (an embedded session record): finished if the row exists, else forgotten.
          final present = row.subject == WatchSubject.log
              ? await logExists(row.id)
              : await sessionExists(row.id);
          if (present) {
            await ledger.put(
              row.copyWith(state: WatchLedgerState.imported, importedAt: now, updatedAt: now),
            );
          } else {
            await ledger.delete(row.id);
          }
        }
        continue;
      }
      final present = row.subject == WatchSubject.log
          ? await logExists(row.id)
          : await sessionExists(row.id);
      if (present) {
        await ledger.put(
          row.copyWith(state: WatchLedgerState.imported, importedAt: now, updatedAt: now),
        );
      } else {
        await ledger.delete(row.id);
        await _moveTo(held, paths.inbox);
      }
    }
  }

  /// Owner-mismatch files: back to the inbox when their account is logged in again, deleted after 30 days.
  /// Quarantined files: deleted after 30 days.
  Future<void> _sweepHeld(String? owner, DateTime now) async {
    for (final f in await watchEventFiles(paths.mismatch)) {
      final name = p.basename(f.path);
      if (_expired(name, now)) {
        await _deleteFile(f);
        continue;
      }
      if (owner == null) {
        continue;
      }
      try {
        if (watchEventOwner(await f.readAsString()) == owner) {
          await _moveTo(f, paths.inbox);
        }
      } on FileSystemException {
        continue;
      }
    }
    for (final f in await watchEventFiles(paths.quarantine)) {
      if (_expired(p.basename(f.path), now)) {
        await _deleteFile(f);
      }
    }
  }

  Future<WatchImportReport> _importOne(
    File file,
    WatchEvent e, {
    required bool optedIn,
    required DateTime now,
  }) async {
    final name = p.basename(file.path);
    final isLog = e.kind == WatchEventKind.logUpsert;
    final main = await ledger.get(e.id);

    // 1. Ledger decision for ids it already knows (plan §3.3 step 3): a resend never re-inserts.
    if (main != null && main.state != WatchLedgerState.pending) {
      final skip = switch (main.state) {
        WatchLedgerState.tombstone ||
        WatchLedgerState.resolved ||
        WatchLedgerState.rejected => true,
        WatchLedgerState.uploaded ||
        WatchLedgerState.imported ||
        WatchLedgerState.review => e.rev <= main.rev,
        WatchLedgerState.pending => false,
      };
      if (skip) {
        if (main.state.isFinal) {
          // Re-ack: the watch re-sent it, so it missed the earlier ack.
          await ledger.put(main.copyWith(updatedAt: now));
        }
        await _deleteFile(file);
        return const WatchImportReport(skipped: 1);
      }
    }

    // 2. W-F5: no opt-in → Revisar, never silently imported.
    if (!optedIn) {
      return _hold(file, e, main, WatchReason.notOptedIn, now);
    }

    // 3. Checks (plan §3.3 step 2, W-F3 referential).
    final reason = await _check(e, now);
    if (reason != null) {
      return _hold(file, e, main, reason, now);
    }

    // 4. Subjects: the session (own event or a log's embedded record) and the log.
    final sRow = isLog ? await ledger.get(e.session.id) : main;
    if (isLog && sRow != null && !_sessionUsable(sRow)) {
      return _hold(file, e, main, WatchReason.session, now);
    }
    final sDecision = await _decide(sRow, e.session.rev, await sessionExists(e.session.id));
    if (sDecision == null) {
      return _hold(file, e, main, WatchReason.idCollision, now);
    }
    if (sDecision == _Gone.gone) {
      await ledger.put(sRow!.copyWith(state: WatchLedgerState.tombstone, updatedAt: now));
      if (!isLog) {
        await _deleteFile(file);
        return const WatchImportReport(skipped: 1);
      }
      return _hold(file, e, main, WatchReason.session, now);
    }
    var lAct = _Act.none;
    if (isLog) {
      final lDecision = await _decide(main, e.log!.rev, await logExists(e.log!.id));
      if (lDecision == null) {
        return _hold(file, e, main, WatchReason.idCollision, now);
      }
      if (lDecision == _Gone.gone) {
        // Ours, then deleted on the phone/web: a tombstone; the resend is acked and skipped (plan §3.3.7).
        await ledger.put(main!.copyWith(state: WatchLedgerState.tombstone, updatedAt: now));
        await _deleteFile(file);
        return const WatchImportReport(skipped: 1);
      }
      lAct = lDecision.act;
    }
    final sAct = sDecision.act;
    if (sAct == _Act.none && lAct == _Act.none) {
      await _deleteFile(file);
      return const WatchImportReport(skipped: 1);
    }

    // 5. W-F3: `pending` rows BEFORE the drift transaction.
    final before = <String, WatchLedgerRow?>{};
    WatchLedgerRow pendingOf(
      WatchLedgerRow? row,
      WatchSubject subject,
      String id,
      int rev,
      String? payload,
    ) =>
        (row ??
                WatchLedgerRow(
                  id: id,
                  subject: subject,
                  owner: e.owner,
                  rev: rev,
                  state: WatchLedgerState.pending,
                  sessionId: subject == WatchSubject.log ? e.session.id : null,
                  firstSeen: now,
                  updatedAt: now,
                ))
            .copyWith(
              state: WatchLedgerState.pending,
              rev: rev,
              payload: payload,
              updatedAt: now,
            );
    final pendings = <WatchLedgerRow>[];
    if (sAct != _Act.none) {
      before[e.session.id] = sRow;
      pendings.add(
        pendingOf(sRow, WatchSubject.session, e.session.id, e.session.rev, isLog ? null : name),
      );
    }
    if (lAct != _Act.none) {
      before[e.id] = main;
      pendings.add(pendingOf(main, WatchSubject.log, e.id, e.log!.rev, name));
    }
    for (final r in pendings) {
      await ledger.put(r);
    }

    // 6. One drift transaction: session first, then the log, with the watch's ids (not addLocalDrift).
    try {
      await db.transaction(() async {
        await _writeSession(e.session, sAct);
        if (lAct != _Act.none) {
          await debugBeforeLogWrite?.call();
          await _writeLog(e.log!, lAct);
        }
      });
    } catch (err) {
      for (final entry in before.entries) {
        final old = entry.value;
        if (old == null) {
          await ledger.delete(entry.key);
        } else {
          await ledger.put(old);
        }
      }
      rethrow;
    }

    // 7. File → imported/, rows → imported.
    final moved = await _moveTo(file, paths.imported);
    final oldPayload = main?.payload;
    if (oldPayload != null && oldPayload != name) {
      await _deletePayload(oldPayload);
    }
    final at = this.now;
    for (final r in pendings) {
      await ledger.put(
        r.copyWith(
          state: WatchLedgerState.imported,
          importedAt: at,
          updatedAt: at,
          clearReason: true,
          clearPayload: moved == null && r.payload == name,
        ),
      );
    }
    return const WatchImportReport(imported: 1);
  }

  bool _sessionUsable(WatchLedgerRow s) =>
      s.state == WatchLedgerState.pending ||
      s.state == WatchLedgerState.imported ||
      s.state == WatchLedgerState.uploaded ||
      (s.state == WatchLedgerState.review && s.importedAt != null);

  /// "Ours" = pending (a crash mid-import) or written by an earlier import (W-F3).
  static bool _ours(WatchLedgerRow? r) =>
      r != null && (r.state == WatchLedgerState.pending || r.importedAt != null);

  /// null = id collision (W-F3: a row the watch didn't create, or a final/held id); [_Gone.gone] = ours but
  /// deleted since.
  Future<_Decision?> _decide(WatchLedgerRow? row, int rev, bool exists) async {
    if (row == null) {
      return exists ? null : const _Decision(_Act.insert);
    }
    if (row.state == WatchLedgerState.tombstone ||
        row.state == WatchLedgerState.resolved ||
        row.state == WatchLedgerState.rejected) {
      return const _Decision(_Act.none);
    }
    if (exists) {
      if (!_ours(row)) {
        return null;
      }
      final newer =
          rev > row.rev ||
          row.state == WatchLedgerState.pending ||
          row.state == WatchLedgerState.review;
      return _Decision(newer ? _Act.update : _Act.none);
    }
    if (row.importedAt != null && row.state != WatchLedgerState.pending) {
      return _Gone.gone;
    }
    return const _Decision(_Act.insert);
  }

  Future<WatchImportReport> _hold(
    File file,
    WatchEvent e,
    WatchLedgerRow? main,
    WatchReason reason,
    DateTime now,
  ) async {
    final name = p.basename(file.path);
    final moved = await _moveTo(file, paths.imported);
    if (main?.payload != null && main!.payload != name) {
      await _deletePayload(main.payload);
    }
    final row =
        (main ??
                WatchLedgerRow(
                  id: e.id,
                  subject: e.kind == WatchEventKind.logUpsert
                      ? WatchSubject.log
                      : WatchSubject.session,
                  owner: e.owner,
                  rev: e.rev,
                  state: WatchLedgerState.review,
                  sessionId: e.kind == WatchEventKind.logUpsert ? e.session.id : null,
                  firstSeen: now,
                  updatedAt: now,
                ))
            .copyWith(
              state: WatchLedgerState.review,
              rev: e.rev,
              payload: moved == null ? null : name,
              clearPayload: moved == null,
              updatedAt: now,
              reason: reason,
            );
    await ledger.put(row);
    _logger.info('watch ${e.kind.wire} held for review (${reason.name})');
    return const WatchImportReport(review: 1);
  }

  Future<WatchReason?> _check(WatchEvent e, DateTime now) async {
    final dates = [e.session.start, ?e.session.end, ?e.log?.date];
    for (final d in dates) {
      if (d.isAfter(now.add(watchFutureSlack))) {
        return WatchReason.dateFuture;
      }
      if (d.isBefore(now.subtract(watchMaxAge))) {
        return WatchReason.dateOld;
      }
    }
    final log = e.log;
    if (log != null) {
      final units = await loadWatchUnits(db);
      final repsType = units.repsType(log.repetitionsUnitId);
      final weightType = units.weightType(log.weightUnitId);
      if (repsType == null || weightType == null) {
        return WatchReason.unit;
      }
      bool inRange(num? v, num max) => v == null || (v >= 0 && v <= max);
      final repsMax = watchRepsMax(repsType);
      if (!inRange(log.repetitions, repsMax) ||
          !inRange(log.repetitionsTarget, repsMax) ||
          !inRange(log.weight, watchWeightMax) ||
          !inRange(log.weightTarget, watchWeightMax) ||
          !inRange(log.rir, watchRirMax) ||
          !inRange(log.rirTarget, watchRirMax)) {
        return WatchReason.bounds;
      }
    }
    // W-F3: routine, day and slot entry must be ones this phone exported to this owner and still synced locally;
    // the exercise must be known (exported, or in the local catalogue).
    final owner = e.owner;
    final s = e.session;
    if (!await _exists('manager_routine', s.routineId) ||
        !await ledger.hasRef(owner, WatchRefKind.routine, s.routineId) ||
        !await ledger.hasRef(owner, WatchRefKind.day, s.dayId)) {
      return WatchReason.unknownRef;
    }
    if (log != null &&
        (!await ledger.hasRef(owner, WatchRefKind.slot, log.slotEntryId) ||
            !(await ledger.hasRef(owner, WatchRefKind.exercise, log.exerciseId) ||
                await _exists('exercises_exercise', log.exerciseId)))) {
      return WatchReason.unknownRef;
    }
    return null;
  }

  Future<void> _writeSession(WatchSessionRec s, _Act act) async {
    switch (act) {
      case _Act.none:
        return;
      case _Act.insert:
        final row = WorkoutSession(
          id: s.id,
          routineId: s.routineId,
          dayId: s.dayId,
          datetimeStart: s.start,
          datetimeEnd: s.end,
          impression: s.impression == null
              ? WorkoutImpression.neutral
              : WorkoutImpression.fromWire(s.impression!),
        );
        await db.into(db.workoutSessionTable).insert(row.toCompanion());
      case _Act.update:
        // W-F3: an existing session only changes its end and impression; never routine, day or start.
        if (s.end == null && s.impression == null) {
          return;
        }
        await (db.update(db.workoutSessionTable)..where((t) => t.id.equals(s.id))).write(
          WorkoutSessionTableCompanion(
            datetimeEnd: s.end == null ? const Value.absent() : Value(s.end),
            impression: s.impression == null
                ? const Value.absent()
                : Value(WorkoutImpression.fromWire(s.impression!)),
          ),
        );
    }
  }

  Future<void> _writeLog(WatchLogRec l, _Act act) async {
    final log = Log(
      id: l.id,
      exerciseId: l.exerciseId,
      routineId: l.routineId,
      sessionId: l.sessionId,
      iteration: l.iteration,
      slotEntryId: l.slotEntryId,
      repetitions: l.repetitions,
      repetitionsTarget: l.repetitionsTarget,
      repetitionsUnitId: l.repetitionsUnitId,
      weight: l.weight,
      weightTarget: l.weightTarget,
      weightUnitId: l.weightUnitId,
      rir: l.rir,
      rirTarget: l.rirTarget,
      date: l.date,
    );
    switch (act) {
      case _Act.none:
        return;
      case _Act.insert:
        await db.into(db.workoutLogTable).insert(log.toCompanion());
      case _Act.update:
        await (db.update(
          db.workoutLogTable,
        )..where((t) => t.id.equals(l.id))).write(
          log.toCompanion().copyWith(id: const Value.absent()),
        );
    }
  }

  // --- server confirmation (plan §3.3.5, R2-1) --------------------------------------------------------------------

  /// Re-checked on every sync status change. `uploaded` = no upload pending for the id, a checkpoint after the
  /// import, the row present; `rejected` = the same but the row absent (a permanent refusal completes the upload
  /// and the row leaves at the next checkpoint). An uploaded row that disappears later becomes a tombstone.
  /// Returns true when a state changed.
  Future<bool> confirm({required String owner, required DateTime? lastSyncedAt}) async {
    if (lastSyncedAt == null) {
      return false;
    }
    final synced = lastSyncedAt.toUtc();
    var changed = false;
    final rows = await ledger.rows(
      owner: owner,
      states: {WatchLedgerState.imported, WatchLedgerState.uploaded},
    );
    for (final row in rows) {
      final present = row.subject == WatchSubject.log
          ? await logExists(row.id)
          : await sessionExists(row.id);
      if (row.state == WatchLedgerState.uploaded) {
        if (!present && synced.isAfter(row.updatedAt) && !await _inUploadQueue(row.id)) {
          await ledger.put(row.copyWith(state: WatchLedgerState.tombstone, updatedAt: now));
          changed = true;
        }
        continue;
      }
      final at = row.importedAt;
      if (at == null || !synced.isAfter(at) || await _inUploadQueue(row.id)) {
        continue;
      }
      if (present) {
        await ledger.put(
          row.copyWith(state: WatchLedgerState.uploaded, updatedAt: now, clearPayload: true),
        );
        await _deletePayload(row.payload);
      } else {
        await ledger.put(
          row.copyWith(
            state: WatchLedgerState.rejected,
            updatedAt: now,
            reason: WatchReason.server,
          ),
        );
        _logger.info('watch ${row.subject.name} refused by the server (held for review)');
      }
      changed = true;
    }
    return changed;
  }

  // --- ack and counts (plan §3.3.6) ------------------------------------------------------------------------------

  /// Final ids changed in the last 14 days (the copy replaces the previous one, so the list is cumulative).
  /// Rejected ids are never acked until resolved.
  Future<List<WatchAck>> acked(String owner) async {
    final cut = now.subtract(watchAckWindow);
    return [
      for (final r in await ledger.rows(
        owner: owner,
        states: {
          WatchLedgerState.uploaded,
          WatchLedgerState.resolved,
          WatchLedgerState.tombstone,
        },
      ))
        if (!r.updatedAt.isBefore(cut)) WatchAck(r.id, r.rev),
    ];
  }

  /// The newest server-confirmed ack (the watch's `Sincronizado …`).
  Future<DateTime?> lastAckAt(String owner) async {
    DateTime? last;
    for (final r in await ledger.rows(owner: owner, states: {WatchLedgerState.uploaded})) {
      if (last == null || r.updatedAt.isAfter(last)) {
        last = r.updatedAt;
      }
    }
    return last;
  }

  /// Items of [owner] waiting in Revisar, plus quarantined files (their owner is unknown).
  Future<int> reviewCount(String owner) async {
    final held = await ledger.rows(
      owner: owner,
      states: {WatchLedgerState.rejected, WatchLedgerState.review},
    );
    return held.length + (await watchEventFiles(paths.quarantine)).length;
  }

  /// `Desligar relógio` (plan §14): everything not yet confirmed, any account — non-final ledger rows plus event
  /// files still in the inbox, quarantine or the owner-mismatch folder.
  Future<int> unconfirmedCount() async {
    final rows = await ledger.rows(
      states: WatchLedgerState.values.where((s) => !s.isFinal).toSet(),
    );
    var files = 0;
    for (final d in [paths.inbox, paths.quarantine, paths.mismatch]) {
      files += (await watchEventFiles(d)).length;
    }
    return rows.length + files;
  }

  /// The logout warning's count (W-D11): this owner's sets not yet server-confirmed — non-final log rows plus log
  /// events still in the inbox — and quarantined files (unreadable, they would be deleted too).
  Future<int> unsyncedSetCount(String owner) async {
    final ids = <String>{
      for (final r in await ledger.rows(owner: owner, subject: WatchSubject.log))
        if (!r.state.isFinal) r.id,
    };
    for (final f in await watchEventFiles(paths.inbox)) {
      try {
        final e = parseWatchEvent(await f.readAsString()).event;
        if (e != null && e.owner == owner && e.kind == WatchEventKind.logUpsert) {
          final known = await ledger.get(e.id);
          if (known == null || !known.state.isFinal) {
            ids.add(e.id);
          }
        }
      } on FileSystemException {
        continue;
      }
    }
    return ids.length + (await watchEventFiles(paths.quarantine)).length;
  }

  /// `Treino em andamento no relógio` (plan §3.5): a watch session of [owner] in drift with no end, started less
  /// than 5 h ago.
  Future<bool> sessionOpen(String owner) async {
    final cut = now.subtract(sessionMaxDuration);
    for (final r in await ledger.rows(
      owner: owner,
      subject: WatchSubject.session,
      states: {WatchLedgerState.imported, WatchLedgerState.uploaded},
    )) {
      final s = await (db.select(
        db.workoutSessionTable,
      )..where((t) => t.id.equals(r.id))).getSingleOrNull();
      if (s != null && s.datetimeEnd == null && s.datetimeStart.isAfter(cut)) {
        return true;
      }
    }
    return false;
  }

  /// Mismatched files per owner tag (settings: `Dados do relógio de outra conta: sincronize como <nome>`).
  Future<Map<String, int>> mismatchedOwners() async {
    final out = <String, int>{};
    for (final f in await watchEventFiles(paths.mismatch)) {
      try {
        final o = watchEventOwner(await f.readAsString());
        if (o != null) {
          out.update(o, (n) => n + 1, ifAbsent: () => 1);
        }
      } on FileSystemException {
        continue;
      }
    }
    return out;
  }

  // --- logout (W-D11, W-F4) and opt-in ----------------------------------------------------------------------------

  /// The confirmed logout (`Sair e apagar`): every watch file goes (inbox, imported, quarantine, other accounts),
  /// and every non-final ledger row becomes a `logout` tombstone (ids only), so nothing is re-imported even if a
  /// resend races the wipe.
  Future<void> wipeForLogout() async {
    final now = this.now;
    for (final d in [paths.inbox, paths.imported, paths.quarantine, paths.mismatch]) {
      if (d.existsSync()) {
        await d.delete(recursive: true);
      }
    }
    await paths.ensure();
    for (final r in await ledger.rows(
      states: WatchLedgerState.values.where((s) => !s.isFinal).toSet(),
    )) {
      await ledger.put(
        r.copyWith(
          state: WatchLedgerState.tombstone,
          reason: WatchReason.logout,
          clearPayload: true,
          updatedAt: now,
        ),
      );
    }
  }

  /// After the opt-in is turned on: events held only for `notOptedIn` (never written) go back to the inbox.
  Future<int> requeueNotOptedIn(String owner) async {
    var n = 0;
    for (final r in await ledger.rows(owner: owner, states: {WatchLedgerState.review})) {
      if (r.reason != WatchReason.notOptedIn || r.importedAt != null) {
        continue;
      }
      final name = r.payload;
      if (name != null) {
        final f = File(p.join(paths.imported.path, name));
        if (f.existsSync()) {
          await _moveTo(f, paths.inbox);
        }
      }
      await ledger.delete(r.id);
      n++;
    }
    return n;
  }

  /// Revisar `Descartar` (and the duplicate "delete the watch row"): final, acked, payload deleted.
  Future<void> resolve(String id, {bool tombstone = false}) async {
    final row = await ledger.get(id);
    if (row == null) {
      return;
    }
    await _deletePayload(row.payload);
    await ledger.put(
      row.copyWith(
        state: tombstone ? WatchLedgerState.tombstone : WatchLedgerState.resolved,
        clearPayload: true,
        updatedAt: now,
      ),
    );
  }
}

class _Decision {
  const _Decision(this.act);

  final _Act act;
}

/// Ours, but the drift row is gone (deleted on the phone/web).
class _Gone extends _Decision {
  const _Gone() : super(_Act.none);

  static const gone = _Gone();
}

/// The watch=off janitor (plan §14, contract item 11): drain the inbox with the same pure-Dart import, then delete
/// `freya_watch/`. No platform channel. Returns what was left unimported (counts only, W-F9).
Future<WatchImportReport> watchDrainAndDelete({
  required WatchPaths paths,
  required DriftPowersyncDatabase db,
  required String? owner,
  required bool optedIn,
  DateTime Function()? now,
}) async {
  if (!paths.root.existsSync()) {
    return const WatchImportReport();
  }
  var report = const WatchImportReport();
  WatchLedger? ledger;
  try {
    if (owner != null && optedIn) {
      ledger = await WatchLedger.openFile(paths.ledger);
      report = await WatchImporter(paths: paths, ledger: ledger, db: db, now: now).scan(
        owner: owner,
        optedIn: true,
      );
    }
  } catch (e) {
    _logger.warning('watch janitor: drain failed (${e.runtimeType})');
  } finally {
    await ledger?.close();
    var left = 0;
    for (final d in [paths.inbox, paths.quarantine, paths.mismatch]) {
      left += (await watchEventFiles(d)).length;
    }
    if (left > 0) {
      _logger.info('watch janitor: $left watch file(s) could not be imported and are deleted');
    }
    await paths.root.delete(recursive: true);
  }
  return report;
}
