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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.1–§3.2, §12 (export_test);
// SECURITY-REVIEW W-F4, W-F5. Synthetic data only (W-F10).

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/export.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/watch/strings.dart';

import '../../../test_data/exercises.dart' show testCategoryArms;
import '../reminders/helpers.dart' show SettableAuth, freshPrefs, initTz, loggedIn, loggedOut;
import 'helpers.dart';

Exercise ex(int id) => Exercise(id: id, uuid: 'uuid-$id', category: testCategoryArms);

SetConfigData set(
  int exercise,
  int entry, {
  SlotEntryType type = SlotEntryType.normal,
  num? reps = 8,
  num? weight = 60,
  int repsUnit = 1,
  int? weightUnit = 1,
  num? rest = 90,
}) => SetConfigData(
  exerciseId: exercise,
  exercise: ex(exercise),
  slotEntryId: entry,
  type: type,
  repetitions: reps,
  repetitionsUnitId: repsUnit,
  weight: weight,
  weightUnitId: weightUnit,
  restTime: rest,
  rir: 2,
);

final dayA = Day(id: 11, routineId: 3, name: 'Treino A', order: 1);
final dayRest = Day(id: 12, routineId: 3, name: 'Descanso', isRest: true, order: 2);

/// Warm-up + 3 sets, a superset of two exercises × 2 rounds, a timed hold, and entry 102 again in a later slot (keys
/// are counted over the whole day).
List<SlotData> get gymSlots => [
  SlotData(
    comment: '',
    isSuperset: false,
    exerciseIds: [45],
    setConfigs: [
      set(45, 101, type: SlotEntryType.warmup, reps: 12, weight: 40),
      set(45, 102),
      set(45, 102),
      set(45, 102),
    ],
  ),
  SlotData(
    comment: '',
    isSuperset: true,
    exerciseIds: [81, 82],
    setConfigs: [set(81, 103, rest: null), set(82, 104), set(81, 103, rest: null), set(82, 104)],
  ),
  SlotData(
    comment: '',
    isSuperset: false,
    exerciseIds: [12],
    setConfigs: [set(12, 105, reps: 45, repsUnit: 3, weight: null, weightUnit: null)],
  ),
  SlotData(comment: '', isSuperset: false, exerciseIds: [45], setConfigs: [set(45, 102)]),
];

Routine fixtureRoutine() => Routine(
  id: 3,
  name: 'Hipertrofia',
  start: DateTime(2026, 12, 1),
  end: DateTime(2027, 2, 1),
  created: DateTime(2026, 11, 30),
  days: [dayA, dayRest],
  dayData: [
    DayData(iteration: 2, date: DateTime(2026, 12, 17), day: dayA),
    DayData(iteration: 2, date: DateTime(2026, 12, 18), day: dayRest),
  ],
  dayDataGym: [
    DayData(iteration: 2, date: DateTime(2026, 12, 17), day: dayA, slots: gymSlots),
    DayData(iteration: 2, date: DateTime(2026, 12, 18), day: dayRest),
  ],
  isHydrated: true,
);

WatchExportInputs inputs({
  List<Routine>? routines,
  List<WatchAck> acked = const [WatchAck('0193f0aa-1111-7222-8333-444455556666', 1)],
  int? defaultRestSeconds,
}) => WatchExportInputs(
  now: testNow,
  zone: 'America/Sao_Paulo',
  locale: 'pt',
  owner: fixtureOwner,
  ownerName: 'Ana',
  routines: routines ?? [fixtureRoutine()],
  sessions: [
    WorkoutSession(routineId: 3, datetimeStart: DateTime.utc(2026, 12, 14, 12)),
    WorkoutSession(routineId: 3, datetimeStart: DateTime.utc(2026, 12, 16, 12)),
  ],
  exerciseName: (id) => {45: 'Supino reto', 81: 'Rosca direta', 82: 'Tríceps corda'}[id],
  acked: acked,
  lastAckAt: DateTime.utc(2026, 12, 16, 21, 2),
  defaultRestSeconds: defaultRestSeconds,
);

/// Recursive key-shape comparison: maps by key set, lists by their first element.
void expectSameShape(Object? mine, Object? golden, String path) {
  if (golden is Map && mine is Map) {
    expect(mine.keys.toSet(), golden.keys.toSet(), reason: path);
    for (final k in golden.keys) {
      expectSameShape(mine[k], golden[k], '$path.$k');
    }
  } else if (golden is List && mine is List && golden.isNotEmpty && mine.isNotEmpty) {
    expectSameShape(mine.first, golden.first, '$path[0]');
  }
}

/// The log page keys of the real gym mode for [r]'s day 11, iteration 2 (initData → calculatePages).
List<String> gymLogKeys(Routine r) {
  freshPrefs();
  final c = ProviderContainer.test();
  final n = c.read(gymStateProvider.notifier);
  n.initData(r, 11, 2);
  return [
    for (final p in n.state.pages.expand((p) => p.slotPages))
      if (p.type == SlotPageType.log) p.key.replaceFirst('log:', ''),
  ];
}

void main() {
  setUpAll(initTz);

  group('builder (pure)', () {
    test('page keys equal calculatePages log pages; no timer pages', () {
      final r = fixtureRoutine();
      final copy = buildWatchCopy(inputs(routines: [r]));
      final day = (copy['days']! as List).first as Map;
      final keys = [for (final p in day['pages'] as List) (p as Map)['key']];
      expect(keys, gymLogKeys(r));
      expect(keys, contains('102:4'), reason: 'an entry in two slots is counted over the day');
      expect(keys.where((k) => '$k'.contains('timer')), isEmpty);
      expect(keys, hasLength(10));
    });

    test('planned values = Log.fromSetConfigData; rest from restTime; set numbers', () {
      final copy = buildWatchCopy(inputs());
      final pages = ((copy['days']! as List).first as Map)['pages'] as List;
      final configs = gymSlots.expand((s) => s.setConfigs).toList();
      for (final (i, pg) in pages.indexed) {
        final page = pg as Map;
        final draft = Log.fromSetConfigData(configs[i], routineId: 3, iteration: 2);
        expect(page['reps'], draft.repetitions);
        expect(page['weight'], draft.weight);
        expect(page['weightUnitId'], draft.weightUnitId);
        expect(page['repsUnitId'], draft.repetitionsUnitId);
        expect(page['rir'], draft.rir);
        expect(page['restSeconds'], configs[i].restTime?.round());
      }
      final p102 = pages.cast<Map>().where((p) => p['slotEntryId'] == 102).toList();
      expect(p102.map((p) => p['setNr']), [1, 2, 3, 4]);
      expect(p102.map((p) => p['setsTotal']).toSet(), {4});
      expect(pages.cast<Map>().firstWhere((p) => p['slotEntryId'] == 103)['isSuperset'], isTrue);
      expect(pages.cast<Map>().first['type'], 'warmup');
      expect(pages.cast<Map>().first['exerciseName'], 'Supino reto');
      expect(pages.cast<Map>().firstWhere((p) => p['exerciseId'] == 12)['exerciseName'], '#12');
    });

    test('key shape == copy_basic.json (recursive)', () {
      final copy = jsonDecode(encodeWatchCopy(buildWatchCopy(inputs()))) as Map<String, Object?>;
      expect(copy['routine'], isNotNull);
      expect(copy['today'], isNotNull);
      expectSameShape(copy, fixture('copy_basic'), r'$');
    });

    test('today, week, days7 and the rest day', () {
      final copy = buildWatchCopy(inputs());
      expect(copy['today'], {'dayId': 11, 'iteration': 2});
      expect(copy['week'], {'done': 2, 'target': 1});
      final days7 = (copy['days7']! as List).cast<Map>();
      expect(days7, hasLength(7));
      expect(days7.first, {'date': '2026-12-17', 'dayName': 'Treino A', 'isRest': false});
      expect(days7[1], {'date': '2026-12-18', 'dayName': null, 'isRest': true});
      final rest = (copy['days']! as List).cast<Map>().last;
      expect(rest['isRest'], isTrue);
      expect(rest['pages'], isEmpty);
    });

    test('a routine not hydrated yet exports no days (never an empty plan for a real one)', () {
      final r = fixtureRoutine()..isHydrated = false;
      final copy = buildWatchCopy(inputs(routines: [r]));
      expect(copy['days'], isEmpty);
      expect(copy['today'], isNull);
    });

    test('size guard: over the cap only today stays; under it everything', () {
      final copy = buildWatchCopy(inputs());
      final full = jsonDecode(encodeWatchCopy(copy)) as Map;
      expect((full['days'] as List).length, 2);
      final cut = jsonDecode(encodeWatchCopy(copy, maxBytes: 1500)) as Map;
      expect((cut['days'] as List).map((d) => (d as Map)['dayId']), [11]);
      expect(utf8.encode(encodeWatchCopy(copy)).length, lessThan(watchCopyMaxBytes));
    });

    test('names are capped; refs list what the copy references', () {
      final r = fixtureRoutine()..name = 'x' * 500;
      final copy = buildWatchCopy(inputs(routines: [r]));
      expect(((copy['routine']! as Map)['name'] as String).length, watchNameMax);
      final refs = watchCopyRefs(copy);
      expect(refs[WatchRefKind.routine], {3});
      expect(refs[WatchRefKind.day], {11, 12});
      expect(refs[WatchRefKind.slot], {101, 102, 103, 104, 105});
      expect(refs[WatchRefKind.exercise], {45, 81, 82, 12});
    });

    test('owner tag: "<id>@<8 hex of sha256(url without trailing slash)>"', () {
      expect(
        debugSha256Hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(debugSha256Hex(''), startsWith('e3b0c442'));
      final tag = watchOwnerTag('https://example.invalid/', '7')!;
      expect(tag, '7@${debugSha256Hex('https://example.invalid').substring(0, 8)}');
      expect(watchOwnerTag('https://example.invalid', '7'), tag);
      expect(watchOwnerTag('https://example.invalid', null), isNull);
    });

    test(
      'a set with no rest of its own gets the default countdown; 0 stays 0 (shared rest rule)',
      () {
        List<Object?> rests(int? fallback) => [
          for (final p in watchPagesFor(
            DayData(
              iteration: 1,
              date: DateTime(2026, 12, 17),
              day: dayA,
              slots: [
                SlotData(
                  comment: '',
                  isSuperset: false,
                  exerciseIds: [45],
                  setConfigs: [set(45, 101, rest: null), set(45, 101, rest: 0), set(45, 101)],
                ),
              ],
            ),
            (_) => 'Supino',
            defaultRestSeconds: fallback,
          ))
            p.json['restSeconds'],
        ];
        expect(rests(120), [120, 0, 90]);
        expect(rests(null), [null, 0, 90], reason: 'countdown off: no rest set means no rest');
        final copy = buildWatchCopy(inputs(defaultRestSeconds: 150));
        final pages = ((copy['days']! as List).first as Map)['pages'] as List;
        expect(
          pages.cast<Map>().where((p) => p['slotEntryId'] == 103).map((p) => p['restSeconds']),
          [150, 150],
          reason: 'the copy passes it on',
        );
        expect(watchDefaultRestSeconds(countdownOn: true, seconds: 180), 180);
        expect(watchDefaultRestSeconds(countdownOn: false, seconds: 180), isNull);
        expect(
          watchDefaultRestSeconds(countdownOn: true, seconds: 7200),
          isNull,
          reason: 'over an hour',
        );
      },
    );

    test("the default rest is gym mode's saved countdown, only when it is on", () async {
      freshPrefs();
      expect(await watchSavedDefaultRest(), isNull, reason: 'never set: off, as in gym mode');
      final prefs = PreferenceHelper.asyncPref;
      await prefs.setBool(PREFS_USE_COUNTDOWN_BETWEEN_SETS, true);
      expect(await watchSavedDefaultRest(), DEFAULT_COUNTDOWN_DURATION);
      await prefs.setInt(PREFS_COUNTDOWN_DURATION, 75);
      expect(await watchSavedDefaultRest(), 75);
      await prefs.setBool(PREFS_USE_COUNTDOWN_BETWEEN_SETS, false);
      expect(await watchSavedDefaultRest(), isNull);
    });

    test('fix 4: restSeconds is 0..3600, else null', () {
      expect(
        [
          for (final v in [null, -1, 0, 90.4, 3600, 3601, double.nan]) watchRestSeconds(v),
        ],
        [
          null,
          null,
          0,
          90,
          3600,
          null,
          null,
        ],
      );
    });

    test('fix 3: the copy zone is never empty; UTC only when the device lookup failed', () {
      expect(
        watchExportZone(owned: 'America/Sao_Paulo', device: 'UTC', deviceFailed: false),
        'America/Sao_Paulo',
      );
      expect(
        watchExportZone(owned: '', device: 'Europe/Lisbon', deviceFailed: false),
        'Europe/Lisbon',
      );
      expect(watchExportZone(owned: null, device: null, deviceFailed: false), isNull);
      expect(watchExportZone(owned: '', device: '', deviceFailed: true), 'UTC');
    });

    test('fix 1: an ack with only resolved/tombstone ids encodes lastAckAt as null', () {
      final m = jsonDecode(encodeWatchAck([const WatchAck(fixtureLogId, 2)], null, 0)) as Map;
      expect(m.containsKey('lastAckAt'), isTrue);
      expect(m['lastAckAt'], isNull);
      expect(m.keys.toSet(), fixture('ack').keys.toSet());
      expect(m['acked'], [
        {'id': fixtureLogId, 'rev': 2},
      ]);
    });

    test("the watch's queue report: only its exact shape is read", () {
      final report = jsonEncode(fixture('queue_report'));
      expect(parseWatchQueueReport(report), 2);
      expect(parseWatchQueueReport(null), isNull);
      for (final bad in [
        '{"v":1,"kind":"queue","count":2.0}',
        '{"v":1,"kind":"queue","count":-1}',
        '{"v":1,"kind":"queue","count":100001}',
        '{"v":1,"kind":"queue","count":"2"}',
        '{"v":1,"kind":"queue"}',
        '{"v":1,"kind":"queue","count":2,"x":1}',
        '{"v":2,"kind":"queue","count":2}',
        '{"v":1,"kind":"copy","count":2}',
        '[2]',
        'not json',
      ]) {
        expect(parseWatchQueueReport(bad), isNull, reason: bad);
      }
    });

    test('wipe and ack encodings match their fixtures', () {
      expect(
        jsonDecode(encodeWatchWipe(WatchWipeScope.all, notOptedIn: true, unsent: 0)),
        fixture('wipe_all_optin_unsent'),
      );
      expect(jsonDecode(encodeWatchWipe(WatchWipeScope.all)), fixture('wipe_all'));
      expect(jsonDecode(encodeWatchWipe(WatchWipeScope.routine)), fixture('wipe_routine'));
      expect(
        jsonDecode(
          encodeWatchAck(
            [const WatchAck('0193f1a2-7b40-7a11-9b22-0c0d0e0f1011', 1)],
            DateTime.utc(2026, 12, 17, 13),
            0,
          ),
        ),
        fixture('ack'),
      );
    });
  });

  group('sync: opt-in (W-F5) and wipes (W-F4)', () {
    late WatchTestEnv env;
    late FakeWatchChannel channel;
    late ProviderContainer c;
    late SettableAuth auth;

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await c.read(freyaWatchSyncProvider).idle();
    }

    Future<WatchSync> boot({bool loggedInAtStart = true}) async {
      auth = SettableAuth(loggedInAtStart ? loggedIn(user: '7') : loggedOut);
      c = ProviderContainer.test(
        overrides: [
          authProvider.overrideWith(() => auth),
          driftPowerSyncDatabase.overrideWithValue(env.db),
          freyaWatchPathsProvider.overrideWith((_) async => env.paths),
          freyaWatchLedgerProvider.overrideWith((_) async => env.ledger),
          freyaWatchChannelProvider.overrideWithValue(channel),
          freyaWatchSyncProvider.overrideWith((ref) {
            final s = WatchSync(
              ref,
              listenSources: false,
              debounce: Duration.zero,
              platformSupported: true,
              readInputs: (owner, name, units) async => inputs(),
            );
            ref.onDispose(s.dispose);
            s.start();
            return s;
          }),
        ],
      );
      await c.read(authProvider.future);
      final s = c.read(freyaWatchSyncProvider);
      await settle();
      return s;
    }

    final owner7 = watchOwnerTag('https://a.example', '7');

    setUp(() async {
      freshPrefs();
      env = await WatchTestEnv.create(seed: false);
      channel = FakeWatchChannel();
    });
    tearDown(() async {
      c.dispose();
      await env.dispose();
    });

    test('opt-in off (default) → nothing exported, the routine wipe says "not opted in"', () async {
      // Build 2026122802 (device check): the watch showed `Entre na Freya no iPhone` to a signed-in user whose
      // opt-in was off, because this wipe was the same as the logout's. It now carries optIn:false.
      final s = await boot();
      await s.exportNow();
      await settle();
      expect(channel.contexts.where((m) => m['kind'] == 'copy'), isEmpty);
      expect(channel.contexts.last, fixture('wipe_routine_optin'));
    });

    test(
      'turning the opt-in off sends the "not opted in" wipe, even right after a plain one',
      () async {
        final s = await boot();
        await s.setOptIn(true);
        await settle();
        await s.setOptIn(false);
        await settle();
        expect(channel.contexts.last, fixture('wipe_routine_optin'));
        // A forced logout afterwards still sends the plain routine wipe (the watch must say "sign in").
        auth.set(loggedOut);
        await settle();
        expect(channel.contexts.last, fixture('wipe_routine'));
      },
    );

    test('opt-in off by default, then on: the copy follows the "not opted in" wipe', () async {
      final s = await boot();
      await s.exportNow();
      await settle();
      expect(channel.contexts.last, fixture('wipe_routine_optin'));
      await s.setOptIn(true);
      await settle();
      expect(channel.contexts.last['kind'], 'copy');
    });

    test('after a full wipe, later wipes stay full and carry the new reason', () async {
      // A routine wipe must not replace a full one the watch may not have received; the reason must still change.
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      expect((await s.turnOff()).done, isTrue);
      expect(channel.contexts.last, fixture('wipe_all_optin'));
      final mark = channel.contexts.length;
      await s.exportNow(); // still not opted in: nothing new to say
      await settle();
      expect(channel.contexts.skip(mark), isEmpty);
      auth.set(loggedOut); // a forced logout: now the watch must say "sign in"
      await settle();
      expect(channel.contexts.last, fixture('wipe_all'));
      auth.set(loggedIn(user: '7')); // signed in again, opt-in cleared by Desligar relógio
      await settle();
      await s.exportNow();
      await settle();
      expect(channel.contexts.last, fixture('wipe_all_optin'));
    });

    test('opt-in on → the copy goes, with its refs recorded first', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      final copy = channel.contexts.last;
      expect(copy['kind'], 'copy');
      expect(copy['owner'], owner7);
      expect(await env.ledger.hasRef(owner7!, WatchRefKind.slot, 102), isTrue);
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.key), owner7);
      // Identical content is not re-sent.
      final n = channel.calls.length;
      await s.exportNow();
      expect(channel.calls.length, n);
    });

    test('a second account on the same phone: no export, routine wipe', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      auth.set(loggedIn(user: '8'));
      await settle();
      await s.exportNow();
      await settle();
      final owner8 = watchOwnerTag('https://a.example', '8');
      expect(channel.contexts.where((m) => m['owner'] == owner8), isEmpty);
      expect(
        channel.contexts.last,
        fixture('wipe_routine_optin'),
        reason: 'account 8 is signed in, not opted in',
      );
      expect(s.optedIn, isFalse);
    });

    test('fix 6: a forced logout sends the routine wipe but keeps the opt-in', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      auth.set(loggedOut);
      await settle();
      expect(channel.contexts.last, fixture('wipe_routine'));
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.key), owner7);
    });

    test('the explicit logout clears the opt-in', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      await s.onLogoutConfirmed(wipeAll: false);
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.key), isNull);
    });

    test('fix 10: no inbox scan between the logout confirm and the auth change', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      await s.onLogoutConfirmed(wipeAll: true);
      final e = logEvent(owner: owner7!, logId: uuid(50));
      env.drop(e);
      s.scanNow();
      await settle();
      expect(await env.ledger.get(uuid(50)), isNull, reason: 'blocked: not even held');
      expect(env.names(env.paths.inbox), hasLength(1));
      auth.set(loggedOut); // the auth change lands; then the same account logs in again
      await settle();
      auth.set(loggedIn(user: '7'));
      await settle();
      expect(await env.ledger.get(uuid(50)), isNotNull, reason: 'scans run again');
    });

    test('a cold start in loggedOut sends the routine wipe once', () async {
      await boot(loggedInAtStart: false);
      expect(channel.contexts, [fixture('wipe_routine')]);
      auth.set(loggedOut);
      await settle();
      expect(channel.contexts, hasLength(1));
    });

    test('confirmed logout → wipe all; a later routine wipe never replaces it', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      await s.onLogoutConfirmed(wipeAll: true);
      auth.set(loggedOut);
      await settle();
      expect(channel.contexts.last, fixture('wipe_all'));
    });

    test('Desligar relógio: refused while items are unconfirmed, wipe all at 0', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      env.drop(logEvent(owner: owner7!));
      final mark = channel.contexts.length;
      expect((await s.turnOff()).unconfirmed, 1);
      expect(channel.contexts.skip(mark).where((m) => m['kind'] == 'wipe'), isEmpty);
      env.paths.inbox.deleteSync(recursive: true);
      expect((await s.turnOff()).done, isTrue);
      // Still signed in: the full wipe says "not opted in", not "sign in" (review of the device fix).
      expect(channel.contexts.last, fixture('wipe_all_optin'));
      expect(s.optedIn, isFalse);
    });

    test(
      'Desligar relógio counts the sets still on the watch; at 0 the wipe says so, so the watch keeps newer ones',
      () async {
        final s = await boot();
        await s.setOptIn(true);
        await settle();
        // Nothing reached the phone, but the watch reports 2 events waiting (logged away from the phone).
        channel.watchQueueReport = jsonEncode(fixture('queue_report'));
        final mark = channel.contexts.length;
        expect((await s.turnOff()).unconfirmed, 2);
        expect(channel.contexts.skip(mark).where((m) => m['kind'] == 'wipe'), isEmpty);
        await s.refresh(export: false);
        await settle();
        expect(c.read(freyaWatchStatusProvider).unconfirmed, 2, reason: 'the settings count too');
        channel.watchQueueReport = '{"v":1,"kind":"queue","count":0}';
        expect((await s.turnOff()).done, isTrue);
        expect(channel.contexts.last, fixture('wipe_all_optin_unsent'));
        // Signing out later (no full wipe confirmed): the routine wipe merges into the full one and keeps `unsent`.
        auth.set(loggedOut);
        await settle();
        expect(channel.contexts.last['unsent'], 0);
      },
    );

    test('a turn-off wipe kept for a later send keeps its unsent across a restart', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      channel.watchQueueReport = '{"v":1,"kind":"queue","count":0}';
      channel.fail = true;
      expect((await s.turnOff()).done, isTrue);
      // One value: a kill can't separate the scope from its unsent.
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), 'all:0');
      c.dispose();
      channel = FakeWatchChannel();
      await boot();
      expect(channel.contexts.first, {...fixture('wipe_all'), 'unsent': 0});
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), isNull);
    });

    test(
      'a wipe saved by the first turn-off build (unsent in its own key) still goes with it',
      () async {
        await SharedPreferencesAsync().setString(WatchOptInStore.wipeDueKey, 'all');
        await SharedPreferencesAsync().setInt(WatchOptInStore.legacyWipeDueUnsentKey, 0);
        await boot();
        expect(channel.contexts.first, {...fixture('wipe_all'), 'unsent': 0});
        expect(
          await SharedPreferencesAsync().getInt(WatchOptInStore.legacyWipeDueUnsentKey),
          isNull,
        );
      },
    );

    test(
      'an unreadable watch report is an unknown count: the turn-off wipe keeps the queue',
      () async {
        final s = await boot();
        await s.setOptIn(true);
        await settle();
        channel.watchQueueReport = '{"v":1,"kind":"queue","count":"lots"}';
        expect((await s.turnOff()).done, isTrue);
        expect(channel.contexts.last, fixture('wipe_all_optin_unsent'));
      },
    );

    test("the logout count shows the watch's report, or that it can't be read", () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      channel.watchQueueReport = jsonEncode(fixture('queue_report'));
      var n = await s.logoutCount();
      expect((n.watchUnsent, n.watchUnknown, n.isEmpty), (2, false, false));
      channel.watchQueueReport = 'not json';
      n = await s.logoutCount();
      expect((n.watchUnsent, n.watchUnknown, n.isEmpty), (0, true, false));
      channel.watchQueueReport = null;
      expect((await s.logoutCount()).isEmpty, isTrue, reason: 'an older watch: as before');
    });

    test('a confirmed logout still wipes everything, whatever the watch reported', () async {
      final s = await boot();
      await s.setOptIn(true);
      await settle();
      channel.watchQueueReport = jsonEncode(fixture('queue_report'));
      await s.onLogoutConfirmed(wipeAll: true);
      auth.set(loggedOut);
      await settle();
      expect(channel.contexts.last, fixture('wipe_all'));
    });

    /// A watch workout running for owner 7: imported session, no end, started now.
    Future<void> openWatchSession() async {
      await env.db
          .into(env.db.workoutSessionTable)
          .insert(
            WorkoutSession(
              id: fixtureSessionId,
              routineId: 3,
              dayId: 11,
              datetimeStart: DateTime.now().toUtc(),
            ).toCompanion(),
          );
      final now = DateTime.now().toUtc();
      await env.ledger.put(
        WatchLedgerRow(
          id: fixtureSessionId,
          subject: WatchSubject.session,
          owner: owner7!,
          rev: 1,
          state: WatchLedgerState.uploaded,
          firstSeen: now,
          updatedAt: now,
        ),
      );
    }

    test('fix 2: Desligar relógio refuses while a watch workout runs (no wipe)', () async {
      final s = await boot();
      await openWatchSession();
      final mark = channel.contexts.length;
      final r = await s.turnOff();
      expect(r.sessionOpen, isTrue);
      expect(r.done, isFalse);
      expect(channel.contexts.skip(mark).where((m) => m['kind'] == 'wipe'), isEmpty);
      expect(watchTurnOffSessionOpen(true), 'Encerre o treino no relógio primeiro');
    });

    test('fix 2: the logout count reports the running workout', () async {
      final s = await boot();
      await openWatchSession();
      final n = await s.logoutCount();
      expect(n.sessionOpen, isTrue);
      expect(n.isEmpty, isFalse, reason: 'the dialog shows, logout still allowed');
    });

    test(
      'fix 5: a failed wipe is kept, never overtaken by a copy, resent and then cleared',
      () async {
        final s = await boot();
        await s.setOptIn(true);
        await settle();
        channel.fail = true;
        expect((await s.turnOff()).done, isTrue);
        expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), 'all');
        // Still failing: no copy goes out ahead of it.
        await s.setOptIn(true);
        await settle();
        expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), 'all');
        channel.fail = false;
        final mark = channel.calls.length;
        s.resendWipeDue();
        await settle();
        final sent = [
          for (final (m, a) in channel.calls.skip(mark))
            if (m == 'updateContext') jsonDecode(a!),
        ];
        // Desligar relógio while signed in: the full wipe carries optIn:false.
        expect(sent.first, fixture('wipe_all_optin'), reason: 'the wipe goes before any copy');
        expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), isNull);
      },
    );

    test('fix 5: the wipe flag survives a restart and is sent on start', () async {
      final s = await boot();
      channel.fail = true;
      await s.onLogoutConfirmed(wipeAll: true);
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), 'all');
      c.dispose();
      channel = FakeWatchChannel();
      final s2 = await boot();
      expect(channel.contexts.first, fixture('wipe_all'));
      expect(await SharedPreferencesAsync().getString(WatchOptInStore.wipeDueKey), isNull);
      // The reason is memory-only: signed in and not opted in, the next export restores it (re-check finding 3).
      await s2.exportNow();
      await settle();
      expect(channel.contexts.last, fixture('wipe_all_optin'));
    });

    test('Iniciar no relógio calls startWatchApp', () async {
      final s = await boot();
      expect(await s.startOnWatch(), WatchStartResult.started);
      expect(channel.calls.last.$1, 'startWatchApp');
    });
  });
}
