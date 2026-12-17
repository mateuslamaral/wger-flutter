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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.5, §12 (duplicate_test)

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/review.dart';

import 'helpers.dart';

WatchLogLite lite(String id, DateTime at, {int exercise = 45, int? slot = 102}) =>
    WatchLogLite(id: id, exerciseId: exercise, slotEntryId: slot, date: at);

void main() {
  final t = DateTime.utc(2026, 12, 17, 12, 5);

  test('same exercise and slot entry within ±10 min → a pair', () {
    final w = lite('w', t);
    for (final m in [-10, -3, 0, 7, 10]) {
      final pairs = findWatchDuplicates([w], [lite('p', t.add(Duration(minutes: m)))]);
      expect(pairs, hasLength(1), reason: '$m min');
    }
  });

  test('outside the window, another exercise or another slot entry → none', () {
    final w = lite('w', t);
    expect(findWatchDuplicates([w], [lite('p', t.add(const Duration(minutes: 11)))]), isEmpty);
    expect(findWatchDuplicates([w], [lite('p', t, exercise: 46)]), isEmpty);
    expect(findWatchDuplicates([w], [lite('p', t, slot: 103)]), isEmpty);
    // A phone log without a slot entry (added exercise) still matches by exercise and time.
    expect(findWatchDuplicates([w], [lite('p', t, slot: null)]), hasLength(1));
  });

  test('a pair the user kept is not listed again; the same row is never paired with itself', () {
    final w = lite('w', t);
    expect(findWatchDuplicates([w], [lite('p', t)], kept: {('w', 'p')}), isEmpty);
    expect(findWatchDuplicates([w], [lite('w', t)]), isEmpty);
  });

  test('never merges: inputs untouched, both rows stay in the DB', () async {
    final env = await WatchTestEnv.create();
    env.drop(logEvent());
    await env.scan();
    await env.db.customStatement(
      'INSERT INTO manager_workoutlog (id, exercise_id, slot_entry_id, repetitions, weight, date) '
      "VALUES (?, 45, 102, 10, 62.5, '2026-12-17T12:09:00.000Z')",
      [uuid(900)],
    );
    final imp = env.importer();
    final dups = await loadWatchDuplicates(imp, fixtureOwner);
    expect(dups, hasLength(1));
    expect(dups.single.watch.id, fixtureLogId);
    expect(dups.single.phone.id, uuid(900));
    expect(await env.count('manager_workoutlog'), 2);
    // Keep both → gone from Revisar, both rows stay.
    await watchActKeepBoth(imp, dups.single);
    expect(await loadWatchDuplicates(imp, fixtureOwner), isEmpty);
    expect(await env.count('manager_workoutlog'), 2);
    await env.dispose();
  });

  test('delete the watch row → tombstone (a resend is skipped); delete the phone row', () async {
    final env = await WatchTestEnv.create();
    env.drop(logEvent());
    await env.scan();
    await env.db.customStatement(
      'INSERT INTO manager_workoutlog (id, exercise_id, slot_entry_id, date) '
      "VALUES (?, 45, 102, '2026-12-17T12:06:00.000Z')",
      [uuid(901)],
    );
    final imp = env.importer();
    final d = (await loadWatchDuplicates(imp, fixtureOwner)).single;
    await watchActDeleteWatch(imp, d);
    expect((await env.ledger.get(fixtureLogId))!.state, WatchLedgerState.tombstone);
    env.drop(logEvent(rev: 2));
    await env.scan();
    expect(await env.count('manager_workoutlog'), 1);
    await watchActDeletePhone(imp, d);
    expect(await env.count('manager_workoutlog'), 0);
    await env.dispose();
  });
}
