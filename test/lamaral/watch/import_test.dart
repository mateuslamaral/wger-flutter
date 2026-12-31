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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §12 (import_test, the 7 named
// cases) + SECURITY-REVIEW W-F2, W-F3, W-F4, W-F5

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/watch/review.dart';

import 'helpers.dart';

Future<Map<String, Object?>?> logRow(DriftPowersyncDatabase db, String id) async {
  final r = await db
      .customSelect('SELECT * FROM manager_workoutlog WHERE id = ?', variables: [Variable(id)])
      .getSingleOrNull();
  return r?.data;
}

Future<WorkoutSession?> sessionRow(DriftPowersyncDatabase db, String id) =>
    (db.select(db.workoutSessionTable)..where((t) => t.id.equals(id))).getSingleOrNull();

void main() {
  late WatchTestEnv env;

  setUp(() async => env = await WatchTestEnv.create());
  tearDown(() async => env.dispose());

  group('strict parse (W-F2)', () {
    test('every event fixture parses', () {
      for (final name in ['event_session_open', 'event_log_upsert', 'event_session_close']) {
        final r = parseWatchEvent(jsonEncode(fixture(name)));
        expect(r.event, isNotNull, reason: name);
      }
      final log = parseWatchEvent(jsonEncode(fixture('event_log_upsert'))).event!;
      expect(log.kind, WatchEventKind.logUpsert);
      expect(log.log!.weight, 62.5);
      expect(log.log!.pageKey, '102:1');
    });

    final cases = <String, void Function(Map<String, Object?> e)>{
      'extra top-level key': (e) => e['x'] = 1,
      'extra key in session': (e) => sub(e, 'session')['notes'] = 'x',
      'extra key in log': (e) => sub(e, 'log')['comment'] = 'x',
      'missing key in log': (e) => sub(e, 'log').remove('rirTarget'),
      'id not a UUID v7': (e) => e['id'] = 'abc',
      'weight as a string': (e) => sub(e, 'log')['weight'] = '62.5',
      'integer id as a double': (e) => sub(e, 'log')['slotEntryId'] = 102.5,
      'unknown version': (e) => e['v'] = 2,
      'unknown kind': (e) => e['kind'] = 'log_delete',
      'page key of another slot entry': (e) => sub(e, 'log')['pageKey'] = '999:1',
      'log of another session': (e) => sub(e, 'log')['sessionId'] = uuid(77),
      'date without millis': (e) => sub(e, 'log')['date'] = '2026-12-17T12:05:00Z',
      'impression out of set': (e) => sub(e, 'session')['impression'] = '4',
      'session as a list': (e) => e['session'] = [1],
      'owner malformed': (e) => e['owner'] = 'someone',
    };
    for (final c in cases.entries) {
      test('rejects: ${c.key}', () {
        final e = fixture('event_log_upsert');
        c.value(e);
        expect(parseWatchEvent(jsonEncode(e)).event, isNull);
      });
    }

    test('rejects non-finite numbers and non-JSON', () {
      final text = jsonEncode(
        fixture('event_log_upsert'),
      ).replaceFirst('"weight":62.5', '"weight":1e400');
      expect(text, contains('1e400'));
      expect(parseWatchEvent(text).error, WatchParseError.value);
      expect(parseWatchEvent('{not json').error, WatchParseError.json);
      expect(parseWatchEvent('[]').error, WatchParseError.shape);
    });

    test('session_close needs an end; session_open must not carry a log', () {
      final close = fixture('event_session_close');
      sub(close, 'session')['end'] = null;
      expect(parseWatchEvent(jsonEncode(close)).event, isNull);
      final open = fixture('event_session_open')..['log'] = sub(fixture('event_log_upsert'), 'log');
      expect(parseWatchEvent(jsonEncode(open)).event, isNull);
    });
  });

  test('a log_upsert lands with the watch ids, values and session (not addLocalDrift)', () async {
    env.drop(logEvent());
    final r = await env.scan();
    expect(r.imported, 1);
    final log = await logRow(env.db, fixtureLogId);
    expect(log, isNotNull);
    expect(log!['session_id'], fixtureSessionId);
    expect(log['weight'], 62.5);
    expect(log['repetitions'], 10);
    expect(log['slot_entry_id'], 102);
    final s = await sessionRow(env.db, fixtureSessionId);
    expect(s!.routineId, 3);
    expect(s.dayId, 11);
    expect(env.names(env.paths.inbox), isEmpty);
    expect(env.names(env.paths.imported), hasLength(1));
    expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.imported);
    expect((await env.ledger.get(fixtureSessionId))!.state, WatchLedgerState.imported);
  });

  test('1 replay twice: one session, one log, ledger unchanged on the second pass', () async {
    env.drop(logEvent());
    await env.scan();
    final before = await env.ledger.rows();
    env
      ..drop(logEvent())
      ..drop(logEvent());
    final r = await env.scan();
    expect(r.imported, 0);
    expect(r.skipped, 2);
    expect(await env.count('manager_workoutlog'), 1);
    expect(await env.count('manager_workoutsession'), 1);
    final after = await env.ledger.rows();
    expect(
      after.map((x) => (x.id, x.state, x.rev, x.updatedAt)),
      before.map((x) => (x.id, x.state, x.rev, x.updatedAt)),
    );
    expect(env.names(env.paths.inbox), isEmpty, reason: 'duplicates are deleted');
  });

  test('2 tombstone: a deleted watch row is never re-inserted; the resend is acked', () async {
    env.drop(logEvent());
    await env.scan();
    final imp = env.importer();
    // The user deleted the watch row in Revisar ("Apagar a do relógio").
    await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
    await imp.resolve(fixtureLogId, tombstone: true);
    env
      ..drop(logEvent())
      ..drop(logEvent(rev: 2, log: {'repetitions': 12}));
    final r = await env.scan();
    expect(r.skipped, 2);
    expect(await logRow(env.db, fixtureLogId), isNull);
    // Fix 1: the ack carries the highest rev seen, so the watch drops its rev-2 copy too.
    expect(await imp.acked(fixtureOwner), [const WatchAck(fixtureLogId, 2)]);
    expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.tombstone);
  });

  test('1b a rejected id re-sent at a higher rev is acked at that rev once resolved', () async {
    env.drop(logEvent());
    await env.scan();
    final imp = env.importer();
    await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
    await env.checkpoint(imp);
    expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.rejected);
    env.drop(logEvent(rev: 3));
    await env.scan();
    Future<List<WatchAck>> logAcks() async => [
      for (final a in await imp.acked(fixtureOwner))
        if (a.id == fixtureLogId) a,
    ];
    expect(await logAcks(), isEmpty, reason: 'rejected is never acked');
    await imp.resolve(fixtureLogId);
    expect(await logAcks(), [const WatchAck(fixtureLogId, 3)]);
  });

  test(
    '2b an uploaded row deleted later becomes a tombstone; a higher rev is not re-inserted',
    () async {
      env.drop(logEvent());
      await env.scan();
      final imp = env.importer();
      await env.checkpoint(imp);
      expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.uploaded);
      await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
      env.drop(logEvent(rev: 2));
      await env.scan();
      expect(await logRow(env.db, fixtureLogId), isNull);
      final row = (await env.ledger.get(fixtureLogId))!;
      expect(row.state, WatchLedgerState.tombstone);
      expect(row.rev, 2, reason: 'fix 1: the tombstone acks the resend');
      expect(await imp.acked(fixtureOwner), contains(const WatchAck(fixtureLogId, 2)));
    },
  );

  test(
    '3 logs before session_open: session from the embedded record; session_open is a no-op',
    () async {
      env
        ..drop(logEvent())
        ..drop(sessionEvent('session_open'));
      final r = await env.scan();
      expect(r.imported, 1);
      expect(r.skipped, 1);
      expect(await env.count('manager_workoutsession'), 1);
      expect((await sessionRow(env.db, fixtureSessionId))!.datetimeEnd, isNull);
      // The close (rev 2) then sets only the end.
      env.drop(sessionEvent('session_close'));
      await env.scan();
      expect(
        (await sessionRow(env.db, fixtureSessionId))!.datetimeEnd!.toUtc(),
        DateTime.utc(2026, 12, 17, 12, 48),
      );
      expect((await env.ledger.get(fixtureSessionId))!.rev, 2);
    },
  );

  group('step 5 §2.4: a session both devices ended keeps the later end', () {
    // Two out-of-reach workouts of one routine: the phone's sets joined the watch's session (its session_open was
    // imported first), so the phone's end page and the watch's session_close both end it.
    Future<void> phoneEnds(DateTime end) =>
        (env.db.update(
          env.db.workoutSessionTable,
        )..where((t) => t.id.equals(fixtureSessionId))).write(
          WorkoutSessionTableCompanion(datetimeEnd: Value(end)),
        );

    test(
      "the phone ended later: the watch close imported after it keeps the phone's end",
      () async {
        env.drop(sessionEvent('session_open'));
        await env.scan();
        await phoneEnds(DateTime.utc(2026, 12, 17, 13, 10));
        env.drop(sessionEvent('session_close')); // ends 12:48
        await env.scan();
        expect(
          (await sessionRow(env.db, fixtureSessionId))!.datetimeEnd!.toUtc(),
          DateTime.utc(2026, 12, 17, 13, 10),
        );
        expect(
          (await env.ledger.get(fixtureSessionId))!.rev,
          2,
          reason: 'the close is still imported',
        );
      },
    );

    test('the phone ended earlier: the watch close moves the end later', () async {
      env.drop(sessionEvent('session_open'));
      await env.scan();
      await phoneEnds(DateTime.utc(2026, 12, 17, 12, 30));
      env.drop(sessionEvent('session_close'));
      await env.scan();
      expect(
        (await sessionRow(env.db, fixtureSessionId))!.datetimeEnd!.toUtc(),
        DateTime.utc(2026, 12, 17, 12, 48),
      );
    });
  });

  test('4 a lower rev after a higher one is skipped', () async {
    env.drop(logEvent(rev: 2, log: {'repetitions': 12}));
    await env.scan();
    env.drop(logEvent(log: {'repetitions': 6}));
    final r = await env.scan();
    expect(r.skipped, 1);
    expect((await logRow(env.db, fixtureLogId))!['repetitions'], 12);
    expect((await env.ledger.get(fixtureLogId))!.rev, 2);
    // A higher rev updates the same row.
    env.drop(logEvent(rev: 3, log: {'repetitions': 9}));
    await env.scan();
    expect((await logRow(env.db, fixtureLogId))!['repetitions'], 9);
    expect(await env.count('manager_workoutlog'), 1);
  });

  group('5 server confirmation', () {
    test('upload rejection → rejected, Revisar with Copiar, no ack', () async {
      env.drop(logEvent());
      await env.scan();
      final imp = env.importer();
      // The server refused it: the CRUD transaction completed and the row left at the next checkpoint.
      await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
      expect(await env.checkpoint(imp), isTrue);
      final row = (await env.ledger.get(fixtureLogId))!;
      expect(row.state, WatchLedgerState.rejected);
      expect(row.reason, WatchReason.server);
      expect(
        (await imp.acked(fixtureOwner)).map((a) => a.id),
        isNot(contains(fixtureLogId)),
      );
      final items = await loadWatchReview(imp, fixtureOwner);
      final held = items.whereType<WatchHeldItem>().single;
      expect(held.row.id, fixtureLogId);
      expect(held.canCopy, isTrue);
      expect(await imp.reviewCount(fixtureOwner), 1);
      // Never re-inserted on a resend.
      env.drop(logEvent());
      await env.scan();
      expect(await logRow(env.db, fixtureLogId), isNull);
      // Copiar para a rotina de hoje: a new phone log, the watch id resolved and acked.
      await watchActCopyToToday(imp, held);
      final logs = await env.db.select(env.db.workoutLogTable).get();
      expect(logs, hasLength(1));
      expect(logs.single.id, isNot(fixtureLogId));
      expect(logs.single.weight, 62.5);
      expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.resolved);
      expect(await imp.acked(fixtureOwner), contains(const WatchAck(fixtureLogId, 1)));
    });

    test(
      'uploaded only with no pending upload AND a later checkpoint AND the row present',
      () async {
        env.drop(logEvent());
        await env.scan();
        final imp = env.importer();
        final importedAt = (await env.ledger.get(fixtureLogId))!.importedAt!;
        // A checkpoint from before the import decides nothing.
        expect(
          await imp.confirm(
            owner: fixtureOwner,
            lastSyncedAt: importedAt.subtract(const Duration(seconds: 1)),
          ),
          isFalse,
        );
        // A pending upload decides nothing.
        await queueUpload(env.db, fixtureLogId);
        await queueUpload(env.db, fixtureSessionId);
        env.now = env.now.add(const Duration(minutes: 1));
        await imp.confirm(owner: fixtureOwner, lastSyncedAt: env.now);
        expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.imported);
        expect(await imp.acked(fixtureOwner), isEmpty);
        await env.db.customStatement('DELETE FROM ps_crud');
        // Fix 4: the queue just emptied; a checkpoint not AFTER that moment proves nothing.
        await imp.confirm(owner: fixtureOwner, lastSyncedAt: env.now);
        final seen = (await env.ledger.get(fixtureLogId))!;
        expect(seen.state, WatchLedgerState.imported);
        expect(seen.queueClearAt, env.now);
        expect(await imp.confirm(owner: fixtureOwner, lastSyncedAt: env.now), isFalse);
        // Queued again (a later local edit): the recorded moment is reset.
        await queueUpload(env.db, fixtureLogId);
        await imp.confirm(owner: fixtureOwner, lastSyncedAt: env.now);
        expect((await env.ledger.get(fixtureLogId))!.queueClearAt, isNull);
        await env.db.customStatement('DELETE FROM ps_crud');
        expect(await env.checkpoint(imp), isTrue);
        expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.uploaded);
        expect(
          await imp.acked(fixtureOwner),
          containsAll([const WatchAck(fixtureLogId, 1), const WatchAck(fixtureSessionId, 1)]),
        );
        expect(await imp.lastAckAt(fixtureOwner), isNotNull);
        expect(env.names(env.paths.imported), isEmpty, reason: 'deleted once uploaded');
      },
    );

    test(
      'fix 5: a local DELETE before confirmation → tombstone, never "Recusado pelo servidor"',
      () async {
        env.drop(logEvent());
        await env.scan();
        final imp = env.importer();
        await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
        await env.db.customStatement('INSERT INTO ps_crud (data, tx_id) VALUES (?, 2)', [
          jsonEncode({'op': 'DELETE', 'type': 'manager_workoutlog', 'id': fixtureLogId}),
        ]);
        expect(await imp.confirm(owner: fixtureOwner, lastSyncedAt: null), isTrue);
        expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.tombstone);
        expect(await loadWatchReview(imp, fixtureOwner), isEmpty);
        expect(await imp.acked(fixtureOwner), contains(const WatchAck(fixtureLogId, 1)));
      },
    );
  });

  test(
    '6 logout before upload: right count; files and non-final rows go; nothing re-imported',
    () async {
      env
        ..drop(logEvent())
        ..drop(logEvent(logId: uuid(2), log: {'pageKey': '102:2'}));
      await env.scan();
      env.drop(logEvent(logId: uuid(3), log: {'pageKey': '102:3'})); // still in the inbox
      final imp = env.importer();
      final count = await imp.logoutCount(fixtureOwner);
      expect(count.sets, 3);
      expect(count.sessions, 1, reason: 'the unconfirmed workout is deleted too, and said so');
      await imp.wipeForLogout(fixtureOwner);
      for (final d in [env.paths.inbox, env.paths.imported, env.paths.quarantine]) {
        expect(env.names(d), isEmpty);
      }
      final rows = await env.ledger.rows();
      expect(rows.every((r) => r.state == WatchLedgerState.tombstone), isTrue);
      expect(rows.every((r) => r.reason == WatchReason.logout), isTrue);
      // disconnectAndClear: a fresh local DB; then re-login and a racing resend of the same events.
      await env.db.close();
      env.db = await openWatchDb();
      await seedRoutine(env.db, 3);
      env
        ..drop(logEvent())
        ..drop(logEvent(logId: uuid(2), log: {'pageKey': '102:2'}));
      final r = await env.scan();
      expect(r.imported, 0);
      expect(await env.count('manager_workoutlog'), 0);
      expect((await env.importer().logoutCount(fixtureOwner)).isEmpty, isTrue);
    },
  );

  test(
    '7 poison file: 3 parse failures → quarantine/, Revisar item; other files still import',
    () async {
      env
        ..drop(null, raw: '{"v":1,"kind":"log_upsert"')
        ..drop(logEvent());
      final first = await env.scan();
      expect(first.imported, 1);
      expect(env.names(env.paths.inbox), hasLength(1));
      await env.scan();
      expect(env.names(env.paths.quarantine), isEmpty);
      final third = await env.scan();
      expect(third.quarantined, 1);
      expect(env.names(env.paths.inbox), isEmpty);
      expect(env.names(env.paths.quarantine), hasLength(1));
      final items = await loadWatchReview(env.importer(), fixtureOwner);
      expect(items.whereType<WatchQuarantineItem>(), hasLength(1));
      expect(await env.importer().reviewCount(fixtureOwner), 1);
      // Quarantine is kept ≤ 30 days.
      env.now = env.now.add(const Duration(days: 31));
      await env.scan(owner: null);
      expect(env.names(env.paths.quarantine), isEmpty);
    },
  );

  group('owner mismatch (R2-9)', () {
    test('kept ≤ 30 days, imported when that account logs in', () async {
      env.drop(logEvent(owner: '8@3f2a9c1e'));
      final r = await env.scan();
      expect(r.mismatched, 1);
      expect(await env.count('manager_workoutlog'), 0);
      expect(await env.importer().mismatchedOwners(), {'8@3f2a9c1e': 1});
      // Account 8 logs in (its copy recorded the same refs).
      await env.seed(owner: '8@3f2a9c1e');
      final back = await env.scan(owner: '8@3f2a9c1e');
      expect(back.imported, 1);
      expect(env.names(env.paths.mismatch), isEmpty);
    });

    test('deleted after 30 days', () async {
      env.drop(logEvent(owner: '8@3f2a9c1e'));
      await env.scan();
      env.now = env.now.add(const Duration(days: 31));
      await env.scan();
      expect(env.names(env.paths.mismatch), isEmpty);
    });

    test('logged out: files wait in the inbox', () async {
      env.drop(logEvent());
      final r = await env.scan(owner: null);
      expect(r.waiting, 1);
      expect(env.names(env.paths.inbox), hasLength(1));
    });
  });

  group('checks → Revisar, never dropped', () {
    Future<WatchLedgerRow> heldFor(Map<String, Object?> e) async {
      final f = env.drop(e);
      final r = await env.scan();
      expect(r.review, 1);
      expect(await env.count('manager_workoutlog'), 0);
      expect(
        env.names(env.paths.imported),
        contains(f.path.split('/').last),
        reason: 'the file is kept for Revisar',
      );
      return (await env.ledger.get(e['id']! as String))!;
    }

    test('a date later than now + 10 min', () async {
      final row = await heldFor(logEvent(log: {'date': '2026-12-17T13:11:00.000Z'}));
      expect(row.reason, WatchReason.dateFuture);
      expect(row.state, WatchLedgerState.review);
    });

    test('a date older than 30 days', () async {
      final row = await heldFor(
        logEvent(
          log: {'date': '2026-11-10T12:05:00.000Z'},
          session: {'start': '2026-11-10T12:00:00.000Z'},
        ),
      );
      expect(row.reason, WatchReason.dateOld);
    });

    test('bounds and unknown units', () async {
      expect((await heldFor(logEvent(log: {'weight': 501}))).reason, WatchReason.bounds);
      expect(
        (await heldFor(logEvent(logId: uuid(5), log: {'repetitionsUnitId': 99}))).reason,
        WatchReason.unit,
      );
    });

    test('W-F3 unknown slot entry / routine → Revisar', () async {
      expect(
        (await heldFor(logEvent(log: {'slotEntryId': 555, 'pageKey': '555:1'}))).reason,
        WatchReason.unknownRef,
      );
      expect(
        (await heldFor(
          logEvent(logId: uuid(6), log: {'routineId': 9}, session: {'routineId': 9}),
        )).reason,
        WatchReason.unknownRef,
      );
    });

    test('W-F5 no opt-in → Revisar; requeued and imported after the opt-in', () async {
      env.drop(logEvent());
      final r = await env.scan(optedIn: false);
      expect(r.review, 1);
      expect(await env.count('manager_workoutlog'), 0);
      expect((await env.ledger.get(fixtureLogId))!.reason, WatchReason.notOptedIn);
      expect(await env.importer().requeueNotOptedIn(fixtureOwner), 1);
      final again = await env.scan();
      expect(again.imported, 1);
    });

    test('Descartar resolves and acks', () async {
      await heldFor(logEvent(log: {'weight': 900}));
      final imp = env.importer();
      await imp.resolve(fixtureLogId);
      expect(await imp.reviewCount(fixtureOwner), 0);
      expect(await imp.acked(fixtureOwner), [const WatchAck(fixtureLogId, 1)]);
      expect(env.names(env.paths.imported), isEmpty);
    });
  });

  group('W-F3 never overwrites what it did not create', () {
    test('id collides with a phone row → Revisar, phone row unchanged', () async {
      await env.db.customStatement(
        'INSERT INTO manager_workoutlog (id, exercise_id, repetitions, weight, date) '
        "VALUES (?, 45, 5, 10, '2026-12-17T11:00:00.000Z')",
        [fixtureLogId],
      );
      env.drop(logEvent());
      final r = await env.scan();
      expect(r.review, 1);
      expect((await env.ledger.get(fixtureLogId))!.reason, WatchReason.idCollision);
      final row = (await logRow(env.db, fixtureLogId))!;
      expect(row['repetitions'], 5);
      expect(row['weight'], 10);
      expect(await env.count('manager_workoutsession'), 0, reason: 'nothing written');
    });

    test(
      'an embedded session never changes the routine, day or start of an existing one',
      () async {
        env.drop(sessionEvent('session_open'));
        await env.scan();
        env.drop(
          sessionEvent(
            'session_close',
            session: {'routineId': 4, 'dayId': 12, 'start': '2026-12-17T11:00:00.000Z'},
          ),
        );
        await env.scan();
        final s = (await sessionRow(env.db, fixtureSessionId))!;
        expect(s.routineId, 3);
        expect(s.dayId, 11);
        expect(s.datetimeStart.toUtc(), DateTime.utc(2026, 12, 17, 12));
        expect(s.datetimeEnd!.toUtc(), DateTime.utc(2026, 12, 17, 12, 48));
      },
    );

    test('a pending ledger row counts as ours (crash between commit and ledger)', () async {
      env.drop(logEvent());
      await env.scan();
      final row = (await env.ledger.get(fixtureLogId))!;
      // Simulate a crash after the drift commit, before the ledger update: row pending, file back in the inbox.
      await env.ledger.put(row.copyWith(state: WatchLedgerState.pending));
      final held = File('${env.paths.imported.path}/${row.payload}');
      held.renameSync('${env.paths.inbox.path}/${row.payload}');
      final r = await env.scan();
      expect(r.imported, 1);
      expect(await env.count('manager_workoutlog'), 1);
      expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.imported);
    });
  });

  test('one outer transaction: a failing log write rolls back the session insert', () async {
    env.drop(logEvent());
    final failing = env.importer(beforeLogWrite: () async => throw StateError('boom'));
    final r = await failing.scan(owner: fixtureOwner, optedIn: true);
    expect(r.failed, 1);
    expect(await env.count('manager_workoutsession'), 0);
    expect(await env.count('manager_workoutlog'), 0);
    expect(await env.ledger.rows(), isEmpty, reason: 'pending rows removed again');
    expect(env.names(env.paths.inbox), hasLength(1), reason: 'retried on the next scan');
    final ok = await env.scan();
    expect(ok.imported, 1);
  });

  test('ack only for confirmed or resolved ids', () async {
    env
      ..drop(logEvent())
      ..drop(logEvent(logId: uuid(2), log: {'pageKey': '102:2'}))
      ..drop(logEvent(logId: uuid(3), log: {'weight': 999}));
    await env.scan();
    final imp = env.importer();
    expect(await imp.acked(fixtureOwner), isEmpty, reason: 'imported is not confirmed');
    await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(uuid(2)))).go();
    await env.checkpoint(imp);
    final ids = (await imp.acked(fixtureOwner)).map((a) => a.id).toSet();
    expect(ids, contains(fixtureLogId)); // uploaded
    expect(ids, isNot(contains(uuid(2)))); // rejected
    expect(ids, isNot(contains(uuid(3)))); // held for review
    await imp.resolve(uuid(3));
    expect((await imp.acked(fixtureOwner)).map((a) => a.id), contains(uuid(3)));
    // Acks leave the list after 14 days.
    env.now = env.now.add(const Duration(days: 15));
    expect(await imp.acked(fixtureOwner), isEmpty);
  });

  test('session open flag: a watch session without end, < 5 h old', () async {
    env.drop(sessionEvent('session_open'));
    await env.scan();
    expect(await env.importer().sessionOpen(fixtureOwner), isTrue);
    env.drop(sessionEvent('session_close'));
    await env.scan();
    expect(await env.importer().sessionOpen(fixtureOwner), isFalse);
  });

  test(
    'fix 2: a crash before the drift commit redoes the embedded session update (end not lost)',
    () async {
      env.drop(sessionEvent('session_open'));
      await env.scan();
      final open = (await env.ledger.get(fixtureSessionId))!;
      // A log whose embedded session is newer (rev 2, ended): the pending rows were written, then the app died
      // before the drift transaction committed. The file is still in the inbox.
      final e = logEvent(session: {'rev': 2, 'end': '2026-12-17T12:48:00.000Z'});
      final f = env.drop(e);
      final name = f.path.split('/').last;
      await env.ledger.put(
        open.copyWith(state: WatchLedgerState.pending, rev: 2, payload: name, updatedAt: env.now),
      );
      await env.ledger.put(
        WatchLedgerRow(
          id: fixtureLogId,
          subject: WatchSubject.log,
          owner: fixtureOwner,
          rev: 1,
          state: WatchLedgerState.pending,
          sessionId: fixtureSessionId,
          payload: name,
          firstSeen: env.now,
          updatedAt: env.now,
        ),
      );
      final r = await env.scan();
      expect(r.imported, 1);
      expect(
        (await sessionRow(env.db, fixtureSessionId))!.datetimeEnd!.toUtc(),
        DateTime.utc(2026, 12, 17, 12, 48),
      );
      final s = (await env.ledger.get(fixtureSessionId))!;
      expect((s.state, s.rev), (WatchLedgerState.imported, 2));
      expect(s.payload, isNot(name), reason: "the log's file is not the session's");
      expect(await logRow(env.db, fixtureLogId), isNotNull);
    },
  );

  test(
    'fix 2: a pending row whose file sits in imported/ is redone, never marked imported blind',
    () async {
      env.drop(logEvent());
      await env.scan();
      final row = (await env.ledger.get(fixtureLogId))!;
      // Crash after the move, before the ledger update; and the drift write is NOT there.
      await env.ledger.put(row.copyWith(state: WatchLedgerState.pending, rev: 2));
      await (env.db.delete(env.db.workoutLogTable)..where((t) => t.id.equals(fixtureLogId))).go();
      final r = await env.scan();
      expect(r.imported, 1);
      expect(await logRow(env.db, fixtureLogId), isNotNull);
      expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.imported);
    },
  );

  test('fix 3: the logout wipe keeps other accounts (mismatch hold, their rows)', () async {
    env.drop(logEvent(owner: '8@3f2a9c1e', logId: uuid(80)));
    await env.scan(); // → mismatch/
    await env.ledger.put(
      WatchLedgerRow(
        id: uuid(81),
        subject: WatchSubject.log,
        owner: '8@3f2a9c1e',
        rev: 1,
        state: WatchLedgerState.review,
        firstSeen: env.now,
        updatedAt: env.now,
      ),
    );
    env.drop(logEvent());
    await env.scan();
    final imp = env.importer();
    expect(
      (await imp.logoutCount(fixtureOwner)).sets,
      1,
      reason: "account 8's items are not counted",
    );
    await imp.wipeForLogout(fixtureOwner);
    expect(env.names(env.paths.mismatch), hasLength(1));
    expect((await env.ledger.get(uuid(81)))!.state, WatchLedgerState.review);
    expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.tombstone);
  });

  test('fix 7: Copiar is blocked while the watch row is in the diary', () async {
    env.drop(logEvent());
    await env.scan();
    env.drop(logEvent(rev: 2, log: {'weight': 900})); // a newer rev held by the bounds check
    await env.scan();
    final imp = env.importer();
    final held = (await loadWatchReview(imp, fixtureOwner)).whereType<WatchHeldItem>().single;
    expect(held.rowExists, isTrue);
    expect(held.canCopy, isFalse);
    await watchActCopyToToday(imp, held);
    expect(await env.count('manager_workoutlog'), 1, reason: 'no second copy');
    expect(
      File('lib/lamaral/watch/review.dart').readAsStringSync(),
      isNot(contains('sync.importer()')),
      reason: 'Revisar runs through the serial queue',
    );
  });

  group('fix 8: W-F3 pairs and owner', () {
    Future<WatchReason?> reasonFor(Map<String, Object?> e) async {
      env.drop(e);
      await env.scan();
      return (await env.ledger.get(e['id']! as String))?.reason;
    }

    test('an exercise not of that slot entry → Revisar', () async {
      expect(await reasonFor(logEvent(log: {'exerciseId': 81})), WatchReason.unknownRef);
    });

    test('a slot entry of another day → Revisar', () async {
      expect(
        await reasonFor(logEvent(log: {'slotEntryId': 106, 'pageKey': '106:1', 'exerciseId': 31})),
        WatchReason.unknownRef,
      );
    });

    test('a day of another routine → Revisar', () async {
      expect(
        await reasonFor(logEvent(session: {'dayId': 12})),
        WatchReason.unknownRef,
      );
    });

    test(
      'an id the ledger knows under another account is quarantined, its row untouched',
      () async {
        await env.ledger.put(
          WatchLedgerRow(
            id: fixtureLogId,
            subject: WatchSubject.log,
            owner: '8@3f2a9c1e',
            rev: 1,
            state: WatchLedgerState.uploaded,
            firstSeen: env.now,
            updatedAt: env.now,
          ),
        );
        env.drop(logEvent(rev: 5));
        final r = await env.scan();
        expect(r.quarantined, 1);
        final row = (await env.ledger.get(fixtureLogId))!;
        expect((row.owner, row.rev, row.state), ('8@3f2a9c1e', 1, WatchLedgerState.uploaded));
        expect(await env.count('manager_workoutlog'), 0);
      },
    );
  });

  test(
    'fix 9: a newer protocol version waits in the inbox (no strikes, no age limit), listed in Revisar',
    () async {
      final e = logEvent()
        ..['v'] = 2
        ..['extra'] = 'a new field';
      env.drop(e);
      expect(parseWatchEvent(jsonEncode(e)).error, WatchParseError.version);
      for (var i = 0; i < 4; i++) {
        final r = await env.scan();
        expect(r.newer, 1);
      }
      env.now = env.now.add(const Duration(days: 40));
      await env.scan();
      expect(env.names(env.paths.inbox), hasLength(1));
      expect(env.names(env.paths.quarantine), isEmpty);
      final imp = env.importer();
      expect(await imp.newerVersionCount(fixtureOwner), 1);
      expect(await imp.reviewCount(fixtureOwner), 1);
      expect(
        (await loadWatchReview(imp, fixtureOwner)).whereType<WatchNewerVersionItem>().single.count,
        1,
      );
    },
  );

  test('final cross-review 1: a tombstone-only ack has no lastAckAt (null on the wire)', () async {
    env.drop(logEvent());
    await env.scan();
    final imp = env.importer();
    await imp.resolve(fixtureLogId, tombstone: true);
    final acked = await imp.acked(fixtureOwner);
    expect(acked, [const WatchAck(fixtureLogId, 1)]);
    final last = await imp.lastAckAt(fixtureOwner);
    expect(last, isNull, reason: 'lastAckAt counts server-confirmed ids only');
    final m = jsonDecode(encodeWatchAck(acked, last, 0)) as Map;
    expect(m['lastAckAt'], isNull);
    expect(m['acked'], [
      {'id': fixtureLogId, 'rev': 1},
    ]);
  });

  test('W-F9: the import source never logs an event, payload or value', () {
    final src = File('lib/lamaral/watch/import.dart').readAsStringSync();
    for (final m in RegExp(r'_logger\.\w+\(([^;]*)\);', dotAll: true).allMatches(src)) {
      final args = m.group(1)!;
      expect(args, isNot(contains('text')), reason: args);
      expect(
        args,
        isNot(matches(RegExp(r'\$\{?e\b(?!\.(kind|runtimeType|osError))'))),
        reason: args,
      );
      expect(args, isNot(contains('payload')), reason: args);
    }
  });

  group('late Together commands (health review §4.2): counted, wiped at logout, plans pruned', () {
    const sid = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';
    const plan = WatchSetPlan(
      slotEntryId: 102,
      exerciseId: 45,
      routineId: 3,
      iteration: 2,
      repetitionsUnitId: 1,
      weightUnitId: 1,
    );

    Future<void> hold(String owner, String session) async {
      await writeWatchLinkPlan(
        env.paths,
        WatchLinkSession(sessionId: session, owner: owner, sets: const {'102:2': plan}),
      );
      await holdLateWatchCommand(
        ledger: env.ledger,
        paths: env.paths,
        command: WatchLinkCommand.log(
          owner: owner,
          at: 1797509190000,
          sessionId: session,
          seq: 1,
          setKey: '102:2',
          values: const WatchLinkValues(reps: 10, weight: 60, rir: null),
        ),
        now: env.now,
      );
    }

    test('a held set counts in Revisar and in the logout warning', () async {
      await hold(fixtureOwner, sid);
      final imp = env.importer();
      expect(await imp.reviewCount(fixtureOwner), 1);
      expect((await imp.logoutCount(fixtureOwner)).sets, 1);
      expect(await imp.reviewCount('8@3f2a9c1e'), 0);
    });

    test(
      'a scan sends commands kept ahead by a handler that is gone to Revisar; they count at logout',
      () async {
        await writeWatchLinkPlan(
          env.paths,
          const WatchLinkSession(sessionId: sid, owner: fixtureOwner, sets: {'102:2': plan}),
        );
        File('${env.paths.commands.path}/ahead-$sid-4.json').writeAsStringSync(
          encodeWatchLink(
            const WatchLinkCommand.log(
              owner: fixtureOwner,
              at: 1797509190000,
              sessionId: sid,
              seq: 4,
              setKey: '102:2',
              values: WatchLinkValues(reps: 10, weight: 60, rir: null),
            ),
          ),
        );
        expect((await env.importer().logoutCount(fixtureOwner)).sets, 1);
        await env.scan();
        expect((await env.ledger.heldCommands(fixtureOwner)).map((h) => h.seq), [4]);
        expect(env.names(env.paths.commands).where((n) => n.startsWith('ahead-')), isEmpty);
        expect(
          (await env.importer().logoutCount(fixtureOwner)).sets,
          1,
          reason: 'now as a held set, not twice',
        );
      },
    );

    test('logs queued for gym mode and not handled yet count in the logout warning', () async {
      File('${env.paths.cmdInbox.path}/100-a.json').writeAsStringSync(
        encodeWatchLink(
          const WatchLinkCommand.log(
            owner: fixtureOwner,
            at: 1797509190000,
            sessionId: sid,
            seq: 2,
            setKey: '102:2',
            values: WatchLinkValues(reps: 10, weight: 60, rir: null),
          ),
        ),
      );
      File('${env.paths.cmdInbox.path}/200-b.json').writeAsStringSync(
        encodeWatchLink(
          const WatchLinkCommand.pause(owner: fixtureOwner, sessionId: sid, seq: 3, paused: true),
        ),
      );
      expect((await env.importer().logoutCount(fixtureOwner)).sets, 1);
    });

    test("the logout wipe removes that account's held sets and plans, not another's", () async {
      const other = '0193f1a2-7b00-7c3d-8e4f-000000000008';
      await hold(fixtureOwner, sid);
      await hold('8@3f2a9c1e', other);
      await env.importer().wipeForLogout(fixtureOwner);
      expect(await env.ledger.heldCommands(fixtureOwner), isEmpty);
      expect(await env.ledger.heldCommands('8@3f2a9c1e'), hasLength(1));
      expect(env.names(env.paths.commands), ['$other.plan.json', 'cmd-$other-1.json']);
    });

    test('an import scan prunes link plans older than 30 days', () async {
      await writeWatchLinkPlan(
        env.paths,
        const WatchLinkSession(sessionId: sid, owner: fixtureOwner, sets: {}),
      );
      final f = File('${env.paths.commands.path}/$sid.plan.json');
      f.setLastModifiedSync(env.now.subtract(const Duration(days: 31)));
      await env.scan();
      expect(f.existsSync(), isFalse);
      await writeWatchLinkPlan(
        env.paths,
        const WatchLinkSession(sessionId: sid, owner: fixtureOwner, sets: {}),
      );
      await env.scan();
      expect(f.existsSync(), isTrue, reason: 'a recent plan stays');
    });
  });
}
