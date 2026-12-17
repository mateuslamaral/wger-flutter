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
    final schema = RegExp(r'const _schema = \[(.*?)\];', dotAll: true).firstMatch(src)!.group(1)!;
    for (final word in ['weight', 'repetition', 'reps', 'exercise', 'payload_json', 'body']) {
      expect(schema.toLowerCase(), isNot(contains(word)), reason: word);
    }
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
