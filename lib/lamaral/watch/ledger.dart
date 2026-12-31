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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.3 (ledger); SECURITY-REVIEW W-F3,
// W-F9

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/watch/paths.dart';

/// A ledger row's state (plan §3.3, W-F3 `pending`; `review` = held in Revisar by a phone-side check, `resolved` =
/// the user decided in Revisar).
enum WatchLedgerState {
  pending,
  imported,
  uploaded,
  rejected,
  review,
  resolved,
  tombstone;

  /// Final states are acked to the watch (plan §3.3.6).
  bool get isFinal => this == uploaded || this == resolved || this == tombstone;

  /// Waiting in Revisar.
  bool get inReview => this == rejected || this == review;

  static WatchLedgerState? byName(String s) =>
      WatchLedgerState.values.where((v) => v.name == s).firstOrNull;
}

enum WatchSubject {
  session,
  log;

  static WatchSubject? byName(String s) =>
      WatchSubject.values.where((v) => v.name == s).firstOrNull;
}

/// The ledger `reason`: a FIXED code, never a server body or payload fragment (W-F9).
enum WatchReason {
  /// Refused by the server (row gone after a later checkpoint).
  server,

  /// W-F3: the id is already used by a row the watch didn't create.
  idCollision,
  dateFuture,
  dateOld,
  bounds,
  unit,

  /// W-F3: routine/day/slot entry/exercise not known locally.
  unknownRef,

  /// W-F5: the account has not turned on `Usar o Apple Watch`.
  notOptedIn,

  /// The log's session is held in Revisar (or gone).
  session,

  /// W-D11: wiped by the confirmed logout (kept as a tombstone so nothing is re-imported).
  logout;

  static WatchReason? byName(String? s) =>
      s == null ? null : WatchReason.values.where((v) => v.name == s).firstOrNull;
}

@immutable
class WatchLedgerRow {
  const WatchLedgerRow({
    required this.id,
    required this.subject,
    required this.owner,
    required this.rev,
    required this.state,
    required this.firstSeen,
    required this.updatedAt,
    this.sessionId,
    this.payload,
    this.importedAt,
    this.queueClearAt,
    this.reason,
  });

  /// The session or log UUID.
  final String id;
  final WatchSubject subject;
  final String owner;
  final int rev;
  final WatchLedgerState state;

  /// The log's session (logs only).
  final String? sessionId;

  /// File name in `imported/` holding the latest event for this id (null for a session known only from a log's
  /// embedded record).
  final String? payload;
  final DateTime firstSeen;
  final DateTime updatedAt;

  /// The last drift commit for this id (server confirmation needs a checkpoint after it).
  final DateTime? importedAt;

  /// When the upload queue was first seen without this id after [importedAt] (R2-1): confirmation needs a
  /// checkpoint strictly after it. Reset when the id is queued again.
  final DateTime? queueClearAt;
  final WatchReason? reason;

  WatchLedgerRow copyWith({
    int? rev,
    WatchLedgerState? state,
    String? payload,
    bool clearPayload = false,
    DateTime? updatedAt,
    DateTime? importedAt,
    DateTime? queueClearAt,
    bool clearQueueClear = false,
    WatchReason? reason,
    bool clearReason = false,
  }) => WatchLedgerRow(
    id: id,
    subject: subject,
    owner: owner,
    rev: rev ?? this.rev,
    state: state ?? this.state,
    sessionId: sessionId,
    payload: clearPayload ? null : (payload ?? this.payload),
    firstSeen: firstSeen,
    updatedAt: updatedAt ?? this.updatedAt,
    importedAt: importedAt ?? this.importedAt,
    queueClearAt: clearQueueClear ? null : (queueClearAt ?? this.queueClearAt),
    reason: clearReason ? null : (reason ?? this.reason),
  );
}

class _LedgerDb extends GeneratedDatabase {
  _LedgerDb(super.executor);

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  Iterable<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      for (final s in [..._schema, ..._linkSchema, ..._phoneSavedSchema, ..._setSavedSchema]) {
        await customStatement(s);
      }
    },
    // v2 (the live link, PROTOCOL §8): only new tables; every v1 row stays as it is.
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        for (final s in _linkSchema) {
          await customStatement(s);
        }
      }
      // v3 (the watch's end): when the phone last saved a set of a link session.
      if (from < 3) {
        for (final s in _phoneSavedSchema) {
          await customStatement(s);
        }
      }
      // v4 (part 2): when the phone last saved each set of a link session.
      if (from < 4) {
        for (final s in _setSavedSchema) {
          await customStatement(s);
        }
      }
    },
  );
}

const _schema = [
  '''
  CREATE TABLE IF NOT EXISTS subjects (
    id TEXT NOT NULL PRIMARY KEY,
    subject TEXT NOT NULL,
    owner TEXT NOT NULL,
    rev INTEGER NOT NULL,
    state TEXT NOT NULL,
    session_id TEXT,
    payload TEXT,
    first_seen INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    imported_at INTEGER,
    queue_clear_at INTEGER,
    reason TEXT)''',
  'CREATE INDEX IF NOT EXISTS subjects_owner_state ON subjects (owner, state)',
  '''
  CREATE TABLE IF NOT EXISTS parse_failures (
    file TEXT NOT NULL PRIMARY KEY,
    count INTEGER NOT NULL,
    first_seen INTEGER NOT NULL)''',
  '''
  CREATE TABLE IF NOT EXISTS refs (
    owner TEXT NOT NULL,
    kind TEXT NOT NULL,
    ref_id INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (owner, kind, ref_id))''',
  '''
  CREATE TABLE IF NOT EXISTS owners (
    owner TEXT NOT NULL PRIMARY KEY,
    name TEXT NOT NULL,
    updated_at INTEGER NOT NULL)''',
  '''
  CREATE TABLE IF NOT EXISTS dup_kept (
    watch_id TEXT NOT NULL,
    phone_id TEXT NOT NULL,
    PRIMARY KEY (watch_id, phone_id))''',
];

/// v2, the Together link (health review §4.2): ids, seqs, set keys and file names only, never values (plan §7.2).
/// The importer never reads these: a command is not a watch event.
const _linkSchema = [
  // The last command applied per link session (survives a phone app restart; late copies at or below it are drops).
  '''
  CREATE TABLE IF NOT EXISTS link_seq (
    session_id TEXT NOT NULL PRIMARY KEY,
    last_seq INTEGER NOT NULL,
    updated_at INTEGER NOT NULL)''',
  // The phone row each set key of a link session wrote (the same set logged twice stays one row).
  '''
  CREATE TABLE IF NOT EXISTS link_rows (
    session_id TEXT NOT NULL,
    set_key TEXT NOT NULL,
    log_id TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (session_id, set_key))''',
  // Seqs the user decided on in Revisar (kept or discarded): a later copy of one is a replay, an earlier seq that
  // arrives after them is still new (only the seqs decided on are done, never everything below them).
  '''
  CREATE TABLE IF NOT EXISTS link_done (
    session_id TEXT NOT NULL,
    seq INTEGER NOT NULL,
    owner TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (session_id, seq))''',
  // Late commands waiting in Revisar; the command and its plan are in freya_watch/commands/<payload>.
  '''
  CREATE TABLE IF NOT EXISTS link_held (
    session_id TEXT NOT NULL,
    seq INTEGER NOT NULL,
    owner TEXT NOT NULL,
    payload TEXT NOT NULL,
    first_seen INTEGER NOT NULL,
    PRIMARY KEY (session_id, seq))''',
];

/// v3: when gym mode last saved a set of a link session through the link (the watch's own sets never count). The
/// watch's end ends the workout here at a set saved after its tap, if any; a set's own date is when its form opened.
const _phoneSavedSchema = [
  '''
  CREATE TABLE IF NOT EXISTS link_phone_saved (
    session_id TEXT NOT NULL PRIMARY KEY,
    saved_at INTEGER NOT NULL)''',
];

const _setSavedSchema = [
  '''
  CREATE TABLE IF NOT EXISTS link_set_saved (
    session_id TEXT NOT NULL,
    set_key TEXT NOT NULL,
    saved_at INTEGER NOT NULL,
    PRIMARY KEY (session_id, set_key))''',
];

/// A late Together command held for Revisar (health review §4.2, "Needs").
@immutable
class WatchHeldCommand {
  const WatchHeldCommand({
    required this.sessionId,
    required this.seq,
    required this.owner,
    required this.payload,
    required this.firstSeen,
  });

  final String sessionId;
  final int seq;
  final String owner;

  /// File name in `freya_watch/commands/`.
  final String payload;
  final DateTime firstSeen;
}

/// Ids the phone exported to the watch for an owner (W-F3 referential check: the watch can only reference these).
enum WatchRefKind {
  routine,
  day,
  slot,
  exercise,

  /// Pairs (W-F3): [watchRefPair] of routine↔day, day↔slot entry and slot entry↔exercise as exported.
  routineDay,
  daySlot,
  slotExercise,
}

/// One int for an (a, b) pair of server ids (both < 2³¹), stored like a single ref.
int watchRefPair(int a, int b) => a * 0x100000000 + b;

/// Final rows are pruned after this (plan §3.3.7).
const Duration watchLedgerRetention = Duration(days: 180);

int _ms(DateTime d) => d.toUtc().millisecondsSinceEpoch;

DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

/// The phone-side, local-only ledger: `freya_watch/ledger.sqlite`, outside PowerSync (it survives
/// `disconnectAndClear`) and never uploaded. Ids, states, fixed reason codes, file names and ref ids only: no reps,
/// weights or names of exercises (plan §7.2). The owners table keeps the account display names for the mismatch
/// message.
class WatchLedger {
  WatchLedger._(this._db);

  final _LedgerDb _db;

  static Future<WatchLedger> open(QueryExecutor executor) async {
    final l = WatchLedger._(_LedgerDb(executor));
    // Runs the migration (creates the tables) on first use.
    await l._db.customSelect('SELECT 1').get();
    return l;
  }

  static Future<WatchLedger> openFile(File file) async {
    await file.parent.create(recursive: true);
    return open(NativeDatabase.createInBackground(file));
  }

  @visibleForTesting
  static Future<WatchLedger> memory() => open(NativeDatabase.memory());

  Future<void> close() => _db.close();

  WatchLedgerRow _row(QueryRow r) => WatchLedgerRow(
    id: r.read<String>('id'),
    subject: WatchSubject.byName(r.read<String>('subject')) ?? WatchSubject.log,
    owner: r.read<String>('owner'),
    rev: r.read<int>('rev'),
    state: WatchLedgerState.byName(r.read<String>('state')) ?? WatchLedgerState.review,
    sessionId: r.readNullable<String>('session_id'),
    payload: r.readNullable<String>('payload'),
    firstSeen: _at(r.read<int>('first_seen')),
    updatedAt: _at(r.read<int>('updated_at')),
    importedAt: r.readNullable<int>('imported_at') == null ? null : _at(r.read<int>('imported_at')),
    queueClearAt: r.readNullable<int>('queue_clear_at') == null
        ? null
        : _at(r.read<int>('queue_clear_at')),
    reason: WatchReason.byName(r.readNullable<String>('reason')),
  );

  Future<WatchLedgerRow?> get(String id) async {
    final r = await _db
        .customSelect('SELECT * FROM subjects WHERE id = ?', variables: [Variable(id)])
        .getSingleOrNull();
    return r == null ? null : _row(r);
  }

  Future<void> put(WatchLedgerRow row) => _db.customStatement(
    'INSERT OR REPLACE INTO subjects (id, subject, owner, rev, state, session_id, payload, first_seen, '
    'updated_at, imported_at, queue_clear_at, reason) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      row.id,
      row.subject.name,
      row.owner,
      row.rev,
      row.state.name,
      row.sessionId,
      row.payload,
      _ms(row.firstSeen),
      _ms(row.updatedAt),
      if (row.importedAt == null) null else _ms(row.importedAt!),
      if (row.queueClearAt == null) null else _ms(row.queueClearAt!),
      row.reason?.name,
    ],
  );

  Future<void> delete(String id) => _db.customStatement('DELETE FROM subjects WHERE id = ?', [id]);

  Future<List<WatchLedgerRow>> rows({
    String? owner,
    Set<WatchLedgerState>? states,
    WatchSubject? subject,
  }) async {
    final where = <String>[];
    final vars = <Variable<Object>>[];
    if (owner != null) {
      where.add('owner = ?');
      vars.add(Variable(owner));
    }
    if (subject != null) {
      where.add('subject = ?');
      vars.add(Variable(subject.name));
    }
    if (states != null) {
      if (states.isEmpty) {
        return const [];
      }
      where.add('state IN (${List.filled(states.length, '?').join(', ')})');
      vars.addAll(states.map((s) => Variable(s.name)));
    }
    final sql =
        'SELECT * FROM subjects${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'} '
        'ORDER BY first_seen, id';
    final res = await _db.customSelect(sql, variables: vars).get();
    return res.map(_row).toList();
  }

  // --- parse failures (plan §3.3 import step 1) ---------------------------------------------------------------

  /// Increments and returns the failure count of [file].
  Future<int> addFailure(String file, DateTime now) async {
    await _db.customStatement(
      'INSERT INTO parse_failures (file, count, first_seen) VALUES (?, 1, ?) '
      'ON CONFLICT(file) DO UPDATE SET count = count + 1',
      [file, _ms(now)],
    );
    final r = await _db
        .customSelect(
          'SELECT count FROM parse_failures WHERE file = ?',
          variables: [Variable(file)],
        )
        .getSingle();
    return r.read<int>('count');
  }

  Future<void> clearFailure(String file) =>
      _db.customStatement('DELETE FROM parse_failures WHERE file = ?', [file]);

  // --- refs (W-F3) ---------------------------------------------------------------------------------------------

  Future<void> addRefs(String owner, Map<WatchRefKind, Iterable<int>> refs, DateTime now) =>
      _db.transaction(() async {
        for (final e in refs.entries) {
          for (final id in e.value) {
            await _db.customStatement(
              'INSERT OR REPLACE INTO refs (owner, kind, ref_id, updated_at) VALUES (?, ?, ?, ?)',
              [owner, e.key.name, id, _ms(now)],
            );
          }
        }
      });

  Future<bool> hasRef(String owner, WatchRefKind kind, int id) async {
    final r = await _db
        .customSelect(
          'SELECT 1 FROM refs WHERE owner = ? AND kind = ? AND ref_id = ?',
          variables: [Variable(owner), Variable(kind.name), Variable(id)],
        )
        .getSingleOrNull();
    return r != null;
  }

  // --- owner display names (mismatch message) -----------------------------------------------------------------

  Future<void> setOwnerName(String owner, String name, DateTime now) => _db.customStatement(
    'INSERT OR REPLACE INTO owners (owner, name, updated_at) VALUES (?, ?, ?)',
    [owner, name, _ms(now)],
  );

  Future<String?> ownerName(String owner) async {
    final r = await _db
        .customSelect('SELECT name FROM owners WHERE owner = ?', variables: [Variable(owner)])
        .getSingleOrNull();
    return r?.read<String>('name');
  }

  // --- duplicates kept by the user (Revisar "Manter as duas") ---------------------------------------------------

  Future<void> keepPair(String watchId, String phoneId) => _db.customStatement(
    'INSERT OR IGNORE INTO dup_kept (watch_id, phone_id) VALUES (?, ?)',
    [watchId, phoneId],
  );

  Future<Set<(String, String)>> keptPairs() async {
    final res = await _db.customSelect('SELECT watch_id, phone_id FROM dup_kept').get();
    return {for (final r in res) (r.read<String>('watch_id'), r.read<String>('phone_id'))};
  }

  // --- the Together link (v2) ---------------------------------------------------------------------------------

  /// The last command applied for a link session; null when none was.
  Future<int?> linkSeq(String sessionId) async {
    final r = await _db
        .customSelect(
          'SELECT last_seq FROM link_seq WHERE session_id = ?',
          variables: [Variable(sessionId)],
        )
        .getSingleOrNull();
    return r?.read<int>('last_seq');
  }

  /// Never lowers it.
  Future<void> setLinkSeq(String sessionId, int seq, DateTime now) => _db.customStatement(
    'INSERT INTO link_seq (session_id, last_seq, updated_at) VALUES (?, ?, ?) '
    'ON CONFLICT(session_id) DO UPDATE SET last_seq = MAX(last_seq, excluded.last_seq), updated_at = excluded.updated_at',
    [sessionId, seq, _ms(now)],
  );

  Future<String?> linkRow(String sessionId, String setKey) async {
    final r = await _db
        .customSelect(
          'SELECT log_id FROM link_rows WHERE session_id = ? AND set_key = ?',
          variables: [Variable(sessionId), Variable(setKey)],
        )
        .getSingleOrNull();
    return r?.read<String>('log_id');
  }

  Future<void> setLinkRow(
    String sessionId,
    String setKey,
    String logId,
    DateTime now,
  ) => _db.customStatement(
    'INSERT OR REPLACE INTO link_rows (session_id, set_key, log_id, updated_at) VALUES (?, ?, ?, ?)',
    [sessionId, setKey, logId, _ms(now)],
  );

  /// Gym mode saved a set of [sessionId] at [at] (the latest one is kept).
  Future<void> notePhoneSaved(String sessionId, DateTime at) => _db.customStatement(
    'INSERT INTO link_phone_saved (session_id, saved_at) VALUES (?, ?) '
    'ON CONFLICT(session_id) DO UPDATE SET saved_at = MAX(saved_at, excluded.saved_at)',
    [sessionId, _ms(at)],
  );

  /// When gym mode last saved a set of [sessionId] through the link; null when it never did.
  Future<DateTime?> phoneSavedAt(String sessionId) async {
    final r = await _db
        .customSelect(
          'SELECT saved_at FROM link_phone_saved WHERE session_id = ?',
          variables: [Variable(sessionId)],
        )
        .getSingleOrNull();
    final ms = r?.read<int>('saved_at');
    return ms == null ? null : _at(ms);
  }

  /// Gym mode saved the set [setKey] of [sessionId] at [at] (the latest one is kept).
  Future<void> notePhoneSetSaved(
    String sessionId,
    String setKey,
    DateTime at,
  ) => _db.customStatement(
    'INSERT INTO link_set_saved (session_id, set_key, saved_at) VALUES (?, ?, ?) '
    'ON CONFLICT(session_id, set_key) DO UPDATE SET saved_at = MAX(saved_at, excluded.saved_at)',
    [sessionId, setKey, _ms(at)],
  );

  /// When gym mode last saved the set [setKey] of [sessionId]; null when it never did.
  Future<DateTime?> phoneSetSavedAt(String sessionId, String setKey) async {
    final r = await _db
        .customSelect(
          'SELECT saved_at FROM link_set_saved WHERE session_id = ? AND set_key = ?',
          variables: [Variable(sessionId), Variable(setKey)],
        )
        .getSingleOrNull();
    final ms = r?.read<int>('saved_at');
    return ms == null ? null : _at(ms);
  }

  /// Whether it was new (a second copy of a held command is not held twice).
  Future<bool> holdCommand(WatchHeldCommand c) async {
    final known = await _db
        .customSelect(
          'SELECT 1 FROM link_held WHERE session_id = ? AND seq = ?',
          variables: [Variable(c.sessionId), Variable(c.seq)],
        )
        .getSingleOrNull();
    if (known != null) {
      return false;
    }
    await _db.customStatement(
      'INSERT INTO link_held (session_id, seq, owner, payload, first_seen) VALUES (?, ?, ?, ?, ?)',
      [c.sessionId, c.seq, c.owner, c.payload, _ms(c.firstSeen)],
    );
    return true;
  }

  Future<bool> isHeld(String sessionId, int seq) async =>
      await _db
          .customSelect(
            'SELECT 1 FROM link_held WHERE session_id = ? AND seq = ?',
            variables: [Variable(sessionId), Variable(seq)],
          )
          .getSingleOrNull() !=
      null;

  Future<List<WatchHeldCommand>> heldCommands(String owner) async {
    final res = await _db
        .customSelect(
          'SELECT * FROM link_held WHERE owner = ? ORDER BY first_seen, session_id, seq',
          variables: [Variable(owner)],
        )
        .get();
    return [
      for (final r in res)
        WatchHeldCommand(
          sessionId: r.read<String>('session_id'),
          seq: r.read<int>('seq'),
          owner: r.read<String>('owner'),
          payload: r.read<String>('payload'),
          firstSeen: _at(r.read<int>('first_seen')),
        ),
    ];
  }

  /// [seqs] of [sessionId] were decided on in Revisar.
  Future<void> markLinkDone(
    String sessionId,
    Iterable<int> seqs,
    String owner,
    DateTime now,
  ) async {
    for (final s in seqs) {
      await _db.customStatement(
        'INSERT OR REPLACE INTO link_done (session_id, seq, owner, updated_at) VALUES (?, ?, ?, ?)',
        [sessionId, s, owner, _ms(now)],
      );
    }
  }

  Future<Set<int>> linkDone(String sessionId) async {
    final res = await _db
        .customSelect(
          'SELECT seq FROM link_done WHERE session_id = ?',
          variables: [Variable(sessionId)],
        )
        .get();
    return {for (final r in res) r.read<int>('seq')};
  }

  /// Logout: the account's decided seqs go with its held commands.
  Future<void> dropLinkDoneFor(String owner) =>
      _db.customStatement('DELETE FROM link_done WHERE owner = ?', [owner]);

  Future<void> dropHeldCommand(String sessionId, int seq) => _db.customStatement(
    'DELETE FROM link_held WHERE session_id = ? AND seq = ?',
    [sessionId, seq],
  );

  // --- maintenance ----------------------------------------------------------------------------------------------

  /// Final rows (and refs/owners) untouched for 180 days are pruned (plan §3.3.7). Non-final rows are never
  /// pruned: they wait for confirmation or the user.
  Future<int> prune(DateTime now) async {
    final cut = _ms(now.subtract(watchLedgerRetention));
    final finals = WatchLedgerState.values.where((s) => s.isFinal).map((s) => "'${s.name}'");
    final gone = await _db
        .customSelect(
          'SELECT id FROM subjects WHERE updated_at < ? AND state IN (${finals.join(', ')})',
          variables: [Variable(cut)],
        )
        .get();
    for (final r in gone) {
      final id = r.read<String>('id');
      await delete(id);
      await _db.customStatement('DELETE FROM dup_kept WHERE watch_id = ?', [id]);
    }
    await _db.customStatement('DELETE FROM refs WHERE updated_at < ?', [cut]);
    await _db.customStatement('DELETE FROM link_seq WHERE updated_at < ?', [cut]);
    await _db.customStatement('DELETE FROM link_rows WHERE updated_at < ?', [cut]);
    await _db.customStatement('DELETE FROM link_phone_saved WHERE saved_at < ?', [cut]);
    await _db.customStatement('DELETE FROM link_set_saved WHERE saved_at < ?', [cut]);
    await _db.customStatement('DELETE FROM owners WHERE updated_at < ?', [cut]);
    return gone.length;
  }
}

/// The ledger of this process (opened lazily under [freyaWatchPathsProvider]; closed with the container).
final freyaWatchLedgerProvider = FutureProvider<WatchLedger>((ref) async {
  final paths = await ref.watch(freyaWatchPathsProvider.future);
  final ledger = await WatchLedger.openFile(paths.ledger);
  ref.onDispose(() => ledger.close());
  return ledger;
});
