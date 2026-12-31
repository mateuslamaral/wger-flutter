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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §12 (ledger_test); SECURITY-REVIEW
// W-F1, W-F9

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/paths.dart';

import 'helpers.dart';

WatchLedgerRow row(String id, WatchLedgerState state, DateTime at, {int rev = 1}) => WatchLedgerRow(
  id: id,
  subject: WatchSubject.log,
  owner: fixtureOwner,
  rev: rev,
  state: state,
  firstSeen: at,
  updatedAt: at,
  reason: state == WatchLedgerState.rejected ? WatchReason.server : null,
);

void main() {
  test('rows round-trip with every state and fixed reason codes', () async {
    final l = await WatchLedger.memory();
    for (final (i, s) in WatchLedgerState.values.indexed) {
      await l.put(row(uuid(i), s, testNow, rev: i + 1));
    }
    final all = await l.rows(owner: fixtureOwner);
    expect(all.map((r) => r.state), WatchLedgerState.values);
    expect((await l.get(uuid(3)))!.reason, WatchReason.server);
    expect(
      (await l.rows(states: {WatchLedgerState.uploaded, WatchLedgerState.tombstone})).length,
      2,
    );
    expect(await l.rows(owner: 'other@00000000'), isEmpty);
    expect(WatchLedgerState.values.where((s) => s.isFinal), [
      WatchLedgerState.uploaded,
      WatchLedgerState.resolved,
      WatchLedgerState.tombstone,
    ]);
    await l.close();
  });

  test('pruning: final rows untouched for 180 days go; non-final rows never', () async {
    final l = await WatchLedger.memory();
    final old = testNow.subtract(const Duration(days: 181));
    await l.put(row(uuid(1), WatchLedgerState.uploaded, old));
    await l.put(row(uuid(2), WatchLedgerState.tombstone, old));
    await l.put(row(uuid(3), WatchLedgerState.rejected, old));
    await l.put(row(uuid(4), WatchLedgerState.imported, old));
    await l.put(row(uuid(5), WatchLedgerState.uploaded, testNow));
    await l.addRefs(fixtureOwner, {
      WatchRefKind.slot: [1],
    }, old);
    expect(await l.prune(testNow), 2);
    expect((await l.rows()).map((r) => r.id), [uuid(3), uuid(4), uuid(5)]);
    expect(await l.hasRef(fixtureOwner, WatchRefKind.slot, 1), isFalse);
    await l.close();
  });

  test('parse failure counter and refs', () async {
    final l = await WatchLedger.memory();
    expect(await l.addFailure('a.json', testNow), 1);
    expect(await l.addFailure('a.json', testNow), 2);
    await l.clearFailure('a.json');
    expect(await l.addFailure('a.json', testNow), 1);
    await l.addRefs(fixtureOwner, {
      WatchRefKind.routine: [3],
      WatchRefKind.day: [11],
    }, testNow);
    expect(await l.hasRef(fixtureOwner, WatchRefKind.routine, 3), isTrue);
    expect(await l.hasRef(fixtureOwner, WatchRefKind.day, 3), isFalse);
    expect(await l.hasRef('8@00000000', WatchRefKind.routine, 3), isFalse, reason: 'per owner');
    await l.setOwnerName(fixtureOwner, 'Ana', testNow);
    expect(await l.ownerName(fixtureOwner), 'Ana');
    await l.close();
  });

  test('survives a disconnectAndClear: its own file, outside the PowerSync DB', () async {
    final env = await WatchTestEnv.create(seed: false);
    final file = env.paths.ledger;
    final l = await WatchLedger.openFile(file);
    await l.put(row(uuid(1), WatchLedgerState.tombstone, testNow));
    // The local DB is wiped and replaced (PowerSync's disconnectAndClear).
    await env.db.close();
    env.db = await openWatchDb();
    await l.close();
    final again = await WatchLedger.openFile(file);
    expect((await again.get(uuid(1)))!.state, WatchLedgerState.tombstone);
    await again.close();
    await env.dispose();
  });

  test('W-F1: every phone-side watch path is under the one freya_watch/ root', () {
    final paths = WatchPaths(Directory('/support/$watchDirName'));
    for (final e in paths.all) {
      expect(e.path, startsWith('/support/freya_watch/'), reason: e.path);
    }
    expect(paths.inbox.path, '/support/freya_watch/inbox');
    expect(paths.ledger.path, '/support/freya_watch/ledger.sqlite');
    // No other watch directory names anywhere in the Dart side.
    for (final f in Directory('lib/lamaral/watch').listSync().whereType<File>()) {
      expect(f.readAsStringSync(), isNot(contains('freya_watch_inbox')), reason: f.path);
    }
  });

  test('W-F9: the ledger schema has no column for reps, weights or names of exercises', () {
    final src = File('lib/lamaral/watch/ledger.dart').readAsStringSync();
    for (final name in ['_schema', '_linkSchema']) {
      final schema = RegExp('const $name = \\[(.*?)\\];', dotAll: true).firstMatch(src)!.group(1)!;
      for (final word in [
        'weight',
        'repetition',
        'reps',
        'rir',
        'values',
        'exercise',
        'payload_json',
        'body',
      ]) {
        expect(schema.toLowerCase(), isNot(contains(word)), reason: '$name: $word');
      }
    }
  });

  group('the Together link (v2)', () {
    const sid = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';

    test('the last applied seq per session never goes down', () async {
      final l = await WatchLedger.memory();
      expect(await l.linkSeq(sid), isNull);
      await l.setLinkSeq(sid, 5, testNow);
      await l.setLinkSeq(sid, 3, testNow);
      expect(await l.linkSeq(sid), 5);
      await l.setLinkSeq(sid, 6, testNow);
      expect(await l.linkSeq(sid), 6);
      await l.close();
    });

    test('held commands: once per (session, seq), listed per owner, dropped by id', () async {
      final l = await WatchLedger.memory();
      final c = WatchHeldCommand(
        sessionId: sid,
        seq: 4,
        owner: fixtureOwner,
        payload: 'cmd-$sid-4.json',
        firstSeen: testNow,
      );
      expect(await l.holdCommand(c), isTrue);
      expect(await l.holdCommand(c), isFalse);
      expect(await l.isHeld(sid, 4), isTrue);
      expect((await l.heldCommands(fixtureOwner)).map((h) => (h.sessionId, h.seq, h.payload)), [
        (sid, 4, 'cmd-$sid-4.json'),
      ]);
      expect(await l.heldCommands('other@00000000'), isEmpty);
      await l.dropHeldCommand(sid, 4);
      expect(await l.heldCommands(fixtureOwner), isEmpty);
      await l.close();
    });

    test(
      'pruning: link seqs and rows untouched for 180 days go; held commands wait for the user',
      () async {
        final l = await WatchLedger.memory();
        final old = testNow.subtract(const Duration(days: 181));
        await l.setLinkSeq(sid, 2, old);
        await l.setLinkRow(sid, '102:1', uuid(1), old);
        await l.holdCommand(
          WatchHeldCommand(
            sessionId: sid,
            seq: 3,
            owner: fixtureOwner,
            payload: 'x',
            firstSeen: old,
          ),
        );
        await l.prune(testNow);
        expect(await l.linkSeq(sid), isNull);
        expect(await l.linkRow(sid, '102:1'), isNull);
        expect(await l.heldCommands(fixtureOwner), hasLength(1));
        await l.close();
      },
    );

    test('a v1 ledger upgrades: the link tables are added, every v1 row stays', () async {
      // The v1 schema with one row and user_version 1, set up before drift opens it.
      final l = await WatchLedger.open(
        NativeDatabase.memory(
          setup: (raw) {
            raw.execute(
              '''
              CREATE TABLE subjects (id TEXT NOT NULL PRIMARY KEY, subject TEXT NOT NULL, owner TEXT NOT NULL,
                rev INTEGER NOT NULL, state TEXT NOT NULL, session_id TEXT, payload TEXT, first_seen INTEGER NOT NULL,
                updated_at INTEGER NOT NULL, imported_at INTEGER, queue_clear_at INTEGER, reason TEXT)''',
            );
            raw.execute(
              "INSERT INTO subjects VALUES ('${uuid(1)}', 'log', '$fixtureOwner', 1, 'imported', NULL, NULL, 1, 1, "
              'NULL, NULL, NULL)',
            );
            raw.execute('PRAGMA user_version = 1');
          },
        ),
      );
      expect((await l.get(uuid(1)))!.state, WatchLedgerState.imported);
      await l.setLinkSeq(sid, 1, testNow);
      expect(await l.linkSeq(sid), 1);
      await l.close();
    });
  });

  test('a v2 ledger upgrades: the phone saves are recorded, the latest kept', () async {
    final l = await WatchLedger.open(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute(
            'CREATE TABLE link_seq (session_id TEXT NOT NULL PRIMARY KEY, last_seq INTEGER NOT NULL, '
            'updated_at INTEGER NOT NULL)',
          );
          raw.execute("INSERT INTO link_seq VALUES ('${uuid(1)}', 4, 1)");
          raw.execute('PRAGMA user_version = 2');
        },
      ),
    );
    expect(await l.linkSeq(uuid(1)), 4);
    final at = DateTime.utc(2026, 12, 29, 19);
    await l.notePhoneSaved(uuid(1), at);
    await l.notePhoneSaved(uuid(1), at.subtract(const Duration(minutes: 1)));
    expect((await l.phoneSavedAt(uuid(1)))!.isAtSameMomentAs(at), isTrue);
    expect(await l.phoneSavedAt(uuid(2)), isNull);
    await l.close();
  });

  test("a v3 ledger upgrades: each set's phone save is recorded, the latest kept", () async {
    final l = await WatchLedger.open(
      NativeDatabase.memory(
        setup: (raw) {
          raw.execute(
            'CREATE TABLE link_phone_saved (session_id TEXT NOT NULL PRIMARY KEY, saved_at INTEGER NOT NULL)',
          );
          raw.execute("INSERT INTO link_phone_saved VALUES ('${uuid(1)}', 5)");
          raw.execute('PRAGMA user_version = 3');
        },
      ),
    );
    expect((await l.phoneSavedAt(uuid(1)))!.millisecondsSinceEpoch, 5);
    final at = DateTime.utc(2026, 12, 31, 9);
    await l.notePhoneSetSaved(uuid(1), '1:1', at);
    await l.notePhoneSetSaved(uuid(1), '1:1', at.subtract(const Duration(minutes: 1)));
    await l.notePhoneSetSaved(uuid(1), '1:2', at.subtract(const Duration(minutes: 2)));
    expect((await l.phoneSetSavedAt(uuid(1), '1:1'))!.isAtSameMomentAs(at), isTrue);
    expect(
      (await l.phoneSetSavedAt(
        uuid(1),
        '1:2',
      ))!.isAtSameMomentAs(at.subtract(const Duration(minutes: 2))),
      isTrue,
    );
    expect(await l.phoneSetSavedAt(uuid(2), '1:1'), isNull);
    await l.close();
  });

  test('event files: only native names, oldest receivedAt first', () async {
    final env = await WatchTestEnv.create(seed: false);
    File('${env.paths.inbox.path}/200-b.json').writeAsStringSync('{}');
    File('${env.paths.inbox.path}/100-z.json').writeAsStringSync('{}');
    File('${env.paths.inbox.path}/.100-a.json.tmp').writeAsStringSync('{}');
    File('${env.paths.inbox.path}/notes.txt').writeAsStringSync('x');
    final names = (await watchEventFiles(env.paths.inbox)).map((f) => f.path.split('/').last);
    expect(names, ['100-z.json', '200-b.json']);
    await env.dispose();
  });
}
