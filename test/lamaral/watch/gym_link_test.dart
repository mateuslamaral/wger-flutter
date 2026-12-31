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

// Freya (lamaral fork) — gym mode drives the watch (lib/lamaral/watch/gym_link.dart, step 3b), on the patched tree.
// The native side is the method channel, mocked. Synthetic data only (W-F10).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_stored_workout.dart';
import 'package:wger/lamaral/gym_ui/freya_end_page.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/commands.dart' show WatchCommandHandler;
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/gym_link.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart' show watchOwnerTag;
import 'package:wger/lamaral/watch/stored_rest.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../helpers/in_memory_drift.dart';
import '../../helpers/pump_app.dart';
import '../reminders/helpers.dart' show SettableAuth, loggedIn, loggedOut;

const _owner = '7@3f2a9c1e';

SetConfigData _config(int entry, Exercise exercise) => SetConfigData(
  exerciseId: exercise.id,
  exercise: exercise,
  slotEntryId: entry,
  nrOfSets: 1,
  repetitions: 8,
  repetitionsUnit: testRepetitionUnits.first,
  weight: 40,
  weightUnit: testWeightUnits.first,
  restTime: 90,
  textRepr: '8x40kg',
);

Routine _routine(List<SetConfigData> configs) => getTestRoutine()
  ..dayDataGym = [
    DayData(
      iteration: 1,
      date: DateTime(2024, 11, 1),
      day: Day(id: 1, routineId: 1, name: 'Push'),
      slots: [
        SlotData(
          isSuperset: false,
          exerciseIds: configs.map((c) => c.exerciseId).toSet().toList(),
          setConfigs: configs,
        ),
      ],
    ),
  ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(freyaWatchChannelName);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final exercises = getTestExercises();
  final workoutStart = DateTime.utc(2026, 12, 29, 18);

  late DriftPowersyncDatabase db;
  late WatchLedger ledger;
  late WatchPaths paths;
  late Directory dir;
  late List<(String, Object?)> sent;
  late List<WorkoutSession> ensured;
  late String startReply;

  /// The account WatchSync reports; tests change it and announce it with a new WatchStatus.
  late FreyaLinkAccount account;

  /// When set, the link's backend waits for it (the link is "opening" meanwhile).
  late Completer<void>? backendGate;

  /// What the watch's `sendLink` does: by default it answers [watchReply]; null throws as a missing bridge.
  late bool watchReachable;

  /// What the watch answers a `live` with; by default the same `live` (a watch that follows this session).
  late String? Function(String live) watchReply;

  /// What the watch's end did outside gym state: `leave` (gym mode closed), `ask` (the phone asked).
  late List<String> ui;

  /// The phone's "Encerrar" of the last ask.
  late VoidCallback? endHere;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    db = await openTestDatabase();
    ledger = await WatchLedger.memory();
    dir = await Directory.systemTemp.createTemp('freya-gym-link-');
    paths = WatchPaths(Directory('${dir.path}/$watchDirName'));
    await paths.ensure();
    sent = [];
    ensured = [];
    startReply = 'started';
    watchReply = (live) => live;
    account = (owner: _owner, optedIn: true, signedOut: false);
    backendGate = null;
    watchReachable = true;
    ui = [];
    endHere = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments;
      sent.add((call.method, args is Map ? Map<String, Object?>.from(args) : args));
      return switch (call.method) {
        'startWatchApp' => startReply,
        'sendLink' when !watchReachable => throw MissingPluginException(),
        'sendLink' => watchReply(args! as String),
        _ => null,
      };
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await db.close();
    await ledger.close();
    await dir.delete(recursive: true);
  });

  ProviderContainer containerWith({bool together = true}) {
    final c = ProviderContainer.test(
      overrides: [
        freyaTogetherProvider.overrideWithValue(together),
        driftPowerSyncDatabase.overrideWithValue(db),
        freyaLinkAccountProvider.overrideWithValue(() => account),
        freyaLinkUiProvider.overrideWithValue((
          leaveGymMode: () => ui.add('leave'),
          askToEnd: (pt, onEnd) {
            ui.add('ask');
            endHere = onEnd;
          },
        )),
        freyaLinkBackendProvider.overrideWithValue(() async {
          await backendGate?.future;
          return FreyaLinkBackend(
            owner: _owner,
            ledger: ledger,
            paths: paths,
            repo: WorkoutLogRepository(db),
            ensureSession: (s) async => ensured.add(s),
            openSession: (routineId, at) =>
                freyaOpenWorkoutSession(db, routineId: routineId, at: at),
          );
        }),
      ],
    );
    c.read(freyaGymLinkProvider);
    return c;
  }

  /// Gym mode open on its first set ([led]: past the start page, so the phone leads), or on its start page.
  void startGym(ProviderContainer c, {int sets = 2, bool led = true}) {
    final n = c.read(gymStateProvider.notifier);
    n.state = GymModeState(
      showExercisePages: false,
      showTimerPages: true,
      dayId: 1,
      iteration: 1,
      routine: _routine([for (var i = 0; i < sets; i++) _config(1, exercises[0])]),
      isInitialized: true,
      workoutStart: workoutStart,
    );
    n.calculatePages();
    if (led) {
      n.state = n.state.copyWith(currentPage: 1);
    }
    c.read(gymModeVisibleProvider.notifier).set(true);
  }

  List<String> methods() => [for (final (m, _) in sent) m];

  /// Waits (real time: the link's database work isn't microtasks only) until [done], at most 10 s: a loaded machine
  /// (the whole suite's files at once) took longer than 2 s to open a link.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue, reason: 'timed out');
  }

  /// Lets any pending link work run, where nothing is expected to happen.
  Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 200));

  /// The messages sent that the watch side's parser reads (`live`; the phone's `end` is checked raw).
  List<WatchLinkMessage> sentLinks() => [
    for (final (m, a) in sent)
      if (m == 'sendLink') ?parseWatchLink(a! as String).message,
  ];

  /// Native calling into Dart, as the bridge does.
  Future<Object?> fromNative(String method, [Object? args]) async {
    final done = Completer<Object?>();
    await messenger.handlePlatformMessage(
      freyaWatchChannelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (data) =>
          done.complete(data == null ? null : const StandardMethodCodec().decodeEnvelope(data)),
    );
    return done.future;
  }

  WatchLinkLive lastLive() => sentLinks().whereType<WatchLinkLive>().last;

  group('Together is off until the watch follows (a later step)', () {
    test('the switch is off by default', () {
      final c = ProviderContainer.test();
      addTearDown(c.dispose);
      expect(c.read(freyaTogetherProvider), isFalse);
    });

    test(
      'switched off, gym mode never reaches the watch; the link keys leave its context',
      () async {
        final c = containerWith(together: false);
        addTearDown(c.dispose);
        startGym(c);
        await idle();
        expect(methods(), [
          'updateLinkContext',
        ], reason: 'only the cleanup of what a build with Together on left');
        expect(sent.single.$2, {'live': null, 'end': null});
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
        expect(c.read(freyaLinkQueueProvider), isNull);
      },
    );
  });

  group('gym mode drives the watch', () {
    test(
      'at the start: the watch app opens and gets the live, by message and in the context',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
        expect(methods().take(1), ['startWatchApp']);
        final live = lastLive();
        expect((live.owner, live.routineId, live.dayId, live.iteration), (_owner, 1, 1, 1));
        expect(live.setKey, '1:1');
        expect((live.draft?.reps, live.draft?.weight), (8, 40));
        expect(live.phase, WatchLinkPhase.active);
        final context =
            sent.lastWhere((s) => s.$1 == 'updateLinkContext').$2! as Map<String, Object?>;
        expect(parseWatchLink(context['live']! as String).message, isA<WatchLinkLive>());
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.following);
      },
    );

    test('a watch that did not start leaves the phone alone: nothing is sent to it', () async {
      startReply = 'notInstalled';
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.alone);
      await idle();
      expect(methods(), ['startWatchApp']);
      expect(c.read(freyaLinkStateProvider), FreyaLinkState.alone);
    });

    test(
      'a watch with its own workout answers with its session: the phone stops sending',
      () async {
        watchReply = (live) {
          final m = jsonDecode(live) as Map<String, Object?>;
          return jsonEncode({...m, 'sessionId': '0193f1a2-7b00-7c3d-8e4f-00000000beef'});
        };
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchBusy);
        final before = sent.length;
        c.read(gymStateProvider.notifier).setCurrentPage(2);
        await idle();
        expect(sent.length, before, reason: 'no live to a watch that runs its own workout');
      },
    );

    test('a change in gym mode sends a new live; an unchanged state sends nothing', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final n = c.read(gymStateProvider.notifier);
      final count = sentLinks().length;
      n.setShowExercisePages(false);
      await idle();
      expect(sentLinks().length, count, reason: 'same live');
      final key = n.state.pages[1].slotPages.first.key;
      withClock(
        Clock.fixed(DateTime.now()),
        () => n.markSlotPageAsDone(
          key,
          isDone: true,
          log: Log(id: 'r1', exerciseId: 1, date: DateTime.now()),
        ),
      );
      await until(() => lastLive().done.isNotEmpty);
      expect(lastLive().done, ['1:1']);
      expect(lastLive().rest, isNotNull, reason: 'the rest after the set');
    });

    test("the watch's status and commands are answered with this session's live", () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final id = lastLive().sessionId;
      final log = encodeWatchLink(
        WatchLinkCommand.log(
          owner: _owner,
          at: DateTime.now().millisecondsSinceEpoch,
          sessionId: id,
          seq: 1,
          setKey: '1:1',
          values: const WatchLinkValues(reps: 9, weight: 42.5, rir: 1),
        ),
      );
      final answer = await fromNative('linkMessage', log);
      final live = parseWatchLink(answer! as String).message! as WatchLinkLive;
      expect((live.sessionId, live.lastSeq), (id, 1));
      expect(live.done, ['1:1']);
      final rows = await db.select(db.workoutLogTable).get();
      expect((rows.single.sessionId, rows.single.repetitions), (id, 9));
      expect(ensured.single.id, id, reason: 'the session row before its first set');
      expect(c.read(gymStateProvider).progressOf('log:1:1').done, isTrue);
      final status = await fromNative('linkMessage', '{"v":2,"kind":"status"}');
      expect((parseWatchLink(status! as String).message! as WatchLinkLive).sessionId, id);
    });

    test("gym mode's own log goes through the link's queue: one row with the watch's", () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final id = lastLive().sessionId;
      final n = c.read(gymStateProvider.notifier);
      n.setCurrentPage(n.state.pageIndexOf('log:1:2')!);
      c
          .read(gymLogProvider.notifier)
          .setLog(Log.fromSetConfigData(_config(1, exercises[0]))..repetitions = 6);
      // The tap and the watch's log of the same set at once: whichever the queue takes first, one row.
      final tap = n.logCurrentSet();
      await fromNative(
        'linkMessage',
        encodeWatchLink(
          WatchLinkCommand.log(
            owner: _owner,
            at: DateTime.now().millisecondsSinceEpoch,
            sessionId: id,
            seq: 1,
            setKey: '1:2',
            values: const WatchLinkValues(reps: 9, weight: 40, rir: null),
          ),
        ),
      );
      await tap;
      final rows = await db.select(db.workoutLogTable).get();
      expect(rows, hasLength(1));
      expect(rows.single.sessionId, id);
    });

    test('at the finish: the end goes by message, by queue and in the context', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final id = lastLive().sessionId;
      sent.clear();
      c.read(gymStateProvider.notifier).clear();
      await until(() => methods().contains('sendLink'));
      final context =
          sent.firstWhere((s) => s.$1 == 'updateLinkContext').$2! as Map<String, Object?>;
      final queued = sent.firstWhere((s) => s.$1 == 'transferEnd').$2! as String;
      final message = sent.firstWhere((s) => s.$1 == 'sendLink').$2! as String;
      for (final end in [context['end']! as String, queued, message]) {
        final m = jsonDecode(end) as Map<String, Object?>;
        expect((m['kind'], m['sessionId'], m['save']), ('end', id, true));
      }
      expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
      expect(c.read(freyaLinkQueueProvider), isNull);
    });

    test('a workout with sets already logged keeps their session as the link session', () async {
      const logged = '0193f1a2-7b00-7c3d-8e4f-0000000000aa';
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      c
          .read(gymStateProvider.notifier)
          .markSlotPageAsDone(
            'log:1:1',
            isDone: true,
            log: Log(id: 'r1', exerciseId: 1, sessionId: logged, date: DateTime.now()),
          );
      await until(() => sentLinks().isNotEmpty);
      expect(lastLive().sessionId, logged);
    });

    test('the phone app restarted mid-workout keeps naming the session the same', () async {
      final first = containerWith();
      startGym(first);
      await until(() => first.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final id = lastLive().sessionId;
      first.dispose();
      sent.clear();
      final second = containerWith();
      addTearDown(second.dispose);
      startGym(second);
      await until(() => sentLinks().isNotEmpty);
      expect(lastLive().sessionId, id);
    });
  });

  group("step 3c: the reviewer's points", () {
    Future<String> following(ProviderContainer c) async {
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      return lastLive().sessionId;
    }

    List<Map<String, Object?>> ends() => [
      for (final (m, a) in sent)
        if (m == 'transferEnd') jsonDecode(a! as String) as Map<String, Object?>,
    ];

    Map<String, Object?> lastContext() =>
        sent.lastWhere((s) => s.$1 == 'updateLinkContext').$2! as Map<String, Object?>;

    test(
      '1. "Começar treino" moves the start: the same session, no end, kept after a restart',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        sent.clear();
        withClock(
          Clock.fixed(workoutStart.add(const Duration(minutes: 3))),
          () => c.read(gymStateProvider.notifier).startWorkout(),
        );
        c.read(gymStateProvider.notifier).setCurrentPage(2);
        await until(() => sentLinks().isNotEmpty);
        await idle();
        expect(ends(), isEmpty, reason: 'the watch is not told to save');
        expect(sentLinks().whereType<WatchLinkLive>().map((l) => l.sessionId).toSet(), {id});
        final saved = await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);
        expect(saved, contains(id), reason: 'saved under the new start');
        expect(saved, contains(workoutStart.add(const Duration(minutes: 3)).toIso8601String()));
      },
    );

    test(
      '1. the start moved while the link opened (Dashboard, restore): it opens anyway',
      () async {
        backendGate = Completer<void>();
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await idle();
        c.read(gymStateProvider.notifier).startWorkout();
        backendGate!.complete();
        await following(c);
        expect(ends(), isEmpty);
      },
    );

    test('1. another day is another workout: the old session ends, a new one opens', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      final n = c.read(gymStateProvider.notifier);
      n.state = n.state.copyWith(
        dayId: 2,
        workoutStart: workoutStart.add(const Duration(hours: 1)),
      );
      await until(() => ends().isNotEmpty && lastLive().sessionId != id);
      expect(ends().single['sessionId'], id);
    });

    test('2. "Adicionar série" on a logged set adds a row, the first one stays', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await following(c);
      final n = c.read(gymStateProvider.notifier);
      final page = n.state.pageIndexOf('log:1:1')!;
      n.setCurrentPage(page);
      c
          .read(gymLogProvider.notifier)
          .setLog(Log.fromSetConfigData(_config(1, exercises[0]))..repetitions = 8);
      await n.logCurrentSet();
      n.setCurrentPage(page);
      c
          .read(gymLogProvider.notifier)
          .setLog(Log.fromSetConfigData(_config(1, exercises[0]))..repetitions = 5);
      await n.logCurrentSet();
      final rows = await db.select(db.workoutLogTable).get();
      expect(rows.map((r) => r.repetitions).toList()..sort(), [5, 8]);
    });

    test('3. a set logged while the link opens waits for it: one row, one session', () async {
      backendGate = Completer<void>();
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await idle();
      final n = c.read(gymStateProvider.notifier);
      n.setCurrentPage(n.state.pageIndexOf('log:1:1')!);
      c
          .read(gymLogProvider.notifier)
          .setLog(Log.fromSetConfigData(_config(1, exercises[0]))..repetitions = 8);
      final tap = n.logCurrentSet();
      await idle();
      expect(await db.select(db.workoutLogTable).get(), isEmpty, reason: 'waits for the opening');
      backendGate!.complete();
      await tap;
      final id = await following(c);
      await fromNative(
        'linkMessage',
        encodeWatchLink(
          WatchLinkCommand.log(
            owner: _owner,
            at: DateTime.now().millisecondsSinceEpoch,
            sessionId: id,
            seq: 1,
            setKey: '1:1',
            values: const WatchLinkValues(reps: 9, weight: 40, rir: null),
          ),
        ),
      );
      final rows = await db.select(db.workoutLogTable).get();
      expect(rows, hasLength(1));
      expect((rows.single.sessionId, rows.single.repetitions), (id, 9));
      expect(
        await db.select(db.workoutSessionTable).get(),
        isEmpty,
        reason: 'no session of its own',
      );
    });

    for (final (what, after) in [
      ('logout', (owner: null, optedIn: false, signedOut: true)),
      ('Desligar relógio', (owner: _owner, optedIn: false, signedOut: false)),
    ]) {
      test('5. $what closes the link and clears its live, end and saved session', () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await following(c);
        sent.clear();
        account = after;
        c.read(freyaWatchStatusProvider.notifier).set(const WatchStatus(loggedIn: true));
        await until(() => methods().contains('updateLinkContext'));
        await idle();
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
        expect(c.read(freyaLinkQueueProvider), isNull);
        expect(methods(), ['updateLinkContext'], reason: 'no end to the watch');
        expect(lastContext(), {'live': null, 'end': null});
        final saved = await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);
        expect(saved, isNull);
        c.read(gymStateProvider.notifier).setCurrentPage(2);
        await idle();
        expect(methods(), ['updateLinkContext'], reason: 'gym mode no longer reaches the watch');
      });
    }

    test('6. a late watch log keeps the newer rest running on the phone', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      final now = DateTime.now();
      c
          .read(gymStateProvider.notifier)
          .markSlotPageAsDone(
            'log:1:2',
            isDone: true,
            log: Log(id: 'r2', exerciseId: 1, date: now),
          );
      expect(c.read(gymStateProvider).freyaRest?.setKey, '1:2');
      await fromNative(
        'linkMessage',
        encodeWatchLink(
          WatchLinkCommand.log(
            owner: _owner,
            at: now.subtract(const Duration(minutes: 1)).millisecondsSinceEpoch,
            sessionId: id,
            seq: 1,
            setKey: '1:1',
            values: const WatchLinkValues(reps: 9, weight: 40, rir: null),
          ),
        ),
      );
      expect(c.read(gymStateProvider).progressOf('log:1:1').done, isTrue);
      expect(c.read(gymStateProvider).freyaRest?.setKey, '1:2');
    });

    test('7. a busy watch: at the finish no end, and the live leaves its context', () async {
      watchReply = (live) {
        final m = jsonDecode(live) as Map<String, Object?>;
        return jsonEncode({...m, 'sessionId': '0193f1a2-7b00-7c3d-8e4f-00000000beef'});
      };
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchBusy);
      sent.clear();
      c.read(gymStateProvider.notifier).clear();
      await until(() => methods().isNotEmpty);
      await idle();
      expect(methods(), ['updateLinkContext']);
      expect(lastContext(), {'live': null, 'end': null});
    });

    test(
      '7. a watch that never answered: at the finish the end replaces the live in its context',
      () async {
        watchReachable = false;
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.alone);
        expect(lastContext()['live'], isNotNull);
        sent.clear();
        c.read(gymStateProvider.notifier).clear();
        await until(() => methods().contains('transferEnd'));
        expect(lastContext()['live'], isNull);
        expect(lastContext()['end'], isNotNull);
      },
    );

    test('9. left without saving: the watch is told not to save', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await following(c);
      sent.clear();
      // freya_end_page: "Sair sem salvar" hides gym mode, then clears it.
      c.read(gymModeVisibleProvider.notifier).set(false);
      c.read(gymStateProvider.notifier).clear();
      await until(() => ends().isNotEmpty);
      expect(ends().single['save'], false);
    });

    test('a workout session already open is joined, as the app does', () async {
      final open = WorkoutSession(
        id: '0193f1a2-7b00-7c3d-8e4f-0000000000cc',
        routineId: 1,
        dayId: 1,
        datetimeStart: DateTime.now().subtract(const Duration(minutes: 20)),
      );
      await db.into(db.workoutSessionTable).insert(open.toCompanion());
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      expect(await following(c), open.id);
    });
  });

  group('step 3c: the second review', () {
    Future<String> following(ProviderContainer c) async {
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      return lastLive().sessionId;
    }

    List<Map<String, Object?>> ends() => [
      for (final (m, a) in sent)
        if (m == 'transferEnd') jsonDecode(a! as String) as Map<String, Object?>,
    ];

    Future<String?> savedSession() => PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);

    String watchLog(
      String id,
      int seq,
      String setKey, {
      DateTime? at,
      num reps = 9,
      String owner = _owner,
    }) => encodeWatchLink(
      WatchLinkCommand.log(
        owner: owner,
        at: (at ?? DateTime.now()).millisecondsSinceEpoch,
        sessionId: id,
        seq: seq,
        setKey: setKey,
        values: WatchLinkValues(reps: reps, weight: 40, rir: null),
      ),
    );

    test('1. a watch set kept from before a restart applies when the link opens again', () async {
      const id = '0193f1a2-7b00-7c3d-8e4f-0000000000dd';
      await PreferenceHelper.asyncPref.setString(
        freyaLinkSessionKey,
        jsonEncode({'workoutStart': workoutStart.toIso8601String(), 'sessionId': id}),
      );
      await paths.commands.create(recursive: true);
      await File('${paths.commands.path}/ahead-$id-1.json').writeAsString(watchLog(id, 1, '1:1'));
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      expect(await following(c), id);
      final rows = await db.select(db.workoutLogTable).get();
      expect((rows.single.sessionId, rows.single.repetitions), (id, 9));
      expect(ensured.single.id, id, reason: 'the session row, from the session being opened');
      expect(c.read(gymStateProvider).progressOf('log:1:1').done, isTrue);
    });

    test('3. another day logged into the same workout session keeps the link running', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      await db
          .into(db.workoutSessionTable)
          .insert(
            WorkoutSession(
              id: id,
              routineId: 1,
              dayId: 1,
              datetimeStart: DateTime.now().subtract(const Duration(minutes: 30)),
            ).toCompanion(),
          );
      final n = c.read(gymStateProvider.notifier);
      n.state = n.state.copyWith(dayId: 2, workoutStart: DateTime.now());
      await until(() => lastLive().dayId == 2);
      await idle();
      expect(ends(), isEmpty, reason: 'no end for a session that goes on');
      expect(lastLive().sessionId, id);
      expect(await savedSession(), contains(id));
    });

    test(
      '4. a set the link learns about late (saved without it, restored) stays one row',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        final phone = Log(
          id: '0193f1a2-7b00-7c3d-8e4f-00000000ab01',
          exerciseId: exercises[0].id,
          slotEntryId: 1,
          repetitions: 8,
          date: DateTime.now(),
        );
        await WorkoutLogRepository(db).addLocalDrift(phone);
        c.read(gymStateProvider.notifier).markSlotPageAsDone('log:1:1', isDone: true, log: phone);
        await idle();
        await fromNative('linkMessage', watchLog(id, 1, '1:1', reps: 11));
        final rows = await db.select(db.workoutLogTable).get();
        expect(rows, hasLength(1));
        expect((rows.single.id, rows.single.repetitions), (phone.id, 11));
      },
    );

    test('a late watch log after Pular brings no old rest back', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      final n = c.read(gymStateProvider.notifier);
      // The phone is past set 1 (on set 2, which it logs): the watch's late set 1 doesn't move it.
      n.state = n.state.copyWith(currentPage: n.state.pageIndexOf('log:1:2'));
      final now = DateTime.now();
      n.markSlotPageAsDone(
        'log:1:2',
        isDone: true,
        log: Log(id: 'r2', exerciseId: 1, date: now),
      );
      n.skipRest();
      expect(c.read(gymStateProvider).freyaRest, isNull);
      await fromNative(
        'linkMessage',
        watchLog(id, 1, '1:1', at: now.subtract(const Duration(seconds: 30))),
      );
      expect(c.read(gymStateProvider).progressOf('log:1:1').done, isTrue);
      expect(c.read(gymStateProvider).freyaRest, isNull);
    });

    test('an app that starts signed out clears the old live, end and saved session', () async {
      await PreferenceHelper.asyncPref.setString(freyaLinkSessionKey, '{"sessionId":"x"}');
      account = (owner: null, optedIn: false, signedOut: true);
      final c = containerWith();
      addTearDown(c.dispose);
      await until(() => methods().contains('updateLinkContext'));
      expect(sent.single.$2, {'live': null, 'end': null});
      await idle();
      expect(await savedSession(), isNull);
    });

    test("closing the old session keeps the new one's saved id", () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final old = await following(c);
      // The old session's queue is busy with a write when it closes.
      final gate = Completer<void>();
      final ref = c.read(Provider((ref) => ref));
      final write = freyaLinkWrite(
        ref,
        'log:1:1',
        Log(exerciseId: 1, date: DateTime.now()),
        wasDone: false,
        add: () => gate.future,
        update: () async {},
      );
      await idle();
      final n = c.read(gymStateProvider.notifier);
      n.state = n.state.copyWith(dayId: 2, workoutStart: DateTime.now());
      await until(() => lastLive().sessionId != old);
      final fresh = lastLive().sessionId;
      expect(await savedSession(), contains(fresh));
      gate.complete();
      await write;
      await until(() => ends().isNotEmpty);
      await idle();
      expect(await savedSession(), contains(fresh));
    });

    group('2. sign-out, through the real login and WatchSync', () {
      final owner7 = watchOwnerTag('https://a.example', '7')!;
      late SettableAuth auth;

      Future<(ProviderContainer, WatchSync)> boot() async {
        auth = SettableAuth(loggedIn(user: '7'));
        final c = ProviderContainer.test(
          overrides: [
            authProvider.overrideWith(() => auth),
            freyaTogetherProvider.overrideWithValue(true),
            driftPowerSyncDatabase.overrideWithValue(db),
            freyaWatchPathsProvider.overrideWith((_) async => paths),
            freyaWatchLedgerProvider.overrideWith((_) async => ledger),
            freyaWatchSyncProvider.overrideWith((ref) {
              final s = WatchSync(
                ref,
                listenSources: false,
                debounce: Duration.zero,
                platformSupported: true,
                readInputs: (owner, name, units) async => null,
              );
              ref.onDispose(s.dispose);
              s.start();
              return s;
            }),
            freyaLinkBackendProvider.overrideWithValue(
              () async => FreyaLinkBackend(
                owner: owner7,
                ledger: ledger,
                paths: paths,
                repo: WorkoutLogRepository(db),
                ensureSession: (s) async => ensured.add(s),
                openSession: (routineId, at) async => null,
              ),
            ),
          ],
        );
        await c.read(authProvider.future);
        final s = c.read(freyaWatchSyncProvider);
        await s.idle();
        await s.setOptIn(true);
        await s.idle();
        c.read(freyaGymLinkProvider);
        return (c, s);
      }

      /// A watch set waiting for an earlier one (seq 2 before 1).
      Future<void> waitingSet(ProviderContainer c) async {
        final id = await following(c);
        await fromNative('linkMessage', watchLog(id, 2, '1:2', owner: owner7));
        expect(await db.select(db.workoutLogTable).get(), isEmpty, reason: 'waits for seq 1');
      }

      test('an expired login keeps the waiting set for Revisar', () async {
        final (c, s) = await boot();
        addTearDown(c.dispose);
        startGym(c);
        await waitingSet(c);
        auth.set(loggedOut);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.off);
        await s.idle();
        await idle();
        expect(await ledger.heldCommands(owner7), hasLength(1));
      });

      test('the confirmed logout closes the link first and keeps nothing', () async {
        final (c, s) = await boot();
        addTearDown(c.dispose);
        startGym(c);
        await waitingSet(c);
        await s.onLogoutConfirmed(wipeAll: false);
        auth.set(loggedOut);
        await s.idle();
        await idle();
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
        expect(await ledger.heldCommands(owner7), isEmpty);
        expect(
          paths.commands
              .listSync()
              .map((f) => f.path.split('/').last)
              .where((n) => n.startsWith('ahead-')),
          isEmpty,
        );
      });
    });
  });

  group('step 4: the phone side of follow mode', () {
    Future<String> following(ProviderContainer c) async {
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      return lastLive().sessionId;
    }

    String watchLog(String id, int seq, String setKey, {num reps = 9}) => encodeWatchLink(
      WatchLinkCommand.log(
        owner: _owner,
        at: DateTime.now().millisecondsSinceEpoch,
        sessionId: id,
        seq: seq,
        setKey: setKey,
        values: WatchLinkValues(reps: reps, weight: 40, rir: null),
      ),
    );

    test('freyaLinkLeads: past the start page, or a set done', () {
      final c = ProviderContainer.test(overrides: [driftPowerSyncDatabase.overrideWithValue(db)]);
      addTearDown(c.dispose);
      startGym(c, led: false);
      final s = c.read(gymStateProvider);
      expect(freyaLinkLeads(s), isFalse, reason: 'the start page, nothing done');
      expect(freyaLinkLeads(s.copyWith(currentPage: 1)), isTrue);
      expect(
        freyaLinkLeads(
          s.copyWith(progress: {'log:1:1': const PageProgress(done: true)}),
        ),
        isTrue,
        reason: 'a set done, back on the start page',
      );
    });

    test(
      'on the start page with nothing done the watch is left alone; past it the link opens, led',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c, led: false);
        await idle();
        expect(sent, isEmpty, reason: 'no live, no context, no startWatchApp');
        expect(c.read(freyaLinkQueueProvider), isNull);
        final n = c.read(gymStateProvider.notifier);
        n.startWorkout(); // "Começar treino": the start moves, then the first set shows
        n.state = n.state.copyWith(currentPage: 1);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
        expect(sent.where((x) => x.$1 == 'startWatchApp').map((x) => x.$2), [
          {'led': true},
        ]);
        expect(
          lastLive().workoutStart,
          c.read(gymStateProvider).workoutStart.millisecondsSinceEpoch,
        );
        // Once it leads it keeps leading: back on the start page the link stays.
        n.state = n.state.copyWith(currentPage: 0);
        await idle();
        expect(methods(), isNot(contains('transferEnd')));
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.following);
      },
    );

    test('after a restart the link opens once the restore ran, under the saved session id', () async {
      const id = '0193f1a2-7b00-7c3d-8e4f-0000000000ee';
      await PreferenceHelper.asyncPref.setString(
        freyaLinkSessionKey,
        jsonEncode({'workoutStart': workoutStart.toIso8601String(), 'sessionId': id}),
      );
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c, led: false);
      final n = c.read(gymStateProvider.notifier);
      // Gym mode opened fresh (its own start), then the restore puts back the page and the saved start.
      n.state = n.state.copyWith(workoutStart: workoutStart.add(const Duration(minutes: 40)));
      await idle();
      expect(sent, isEmpty);
      n.state = n.state.copyWith(currentPage: 2, workoutStart: workoutStart);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      expect(lastLive().sessionId, id);
      expect(methods().where((m) => m == 'startWatchApp'), hasLength(1));
    });

    test("live carries the exercise's name and a send time that always moves on", () async {
      await withClock(Clock.fixed(DateTime.utc(2026, 12, 30, 10)), () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
        final n = c.read(gymStateProvider.notifier);
        n.state = n.state.copyWith(currentPage: 2);
        n.state = n.state.copyWith(currentPage: 1);
        await idle();
        final lives = sentLinks().whereType<WatchLinkLive>().toList();
        final stamps = [for (final l in lives) l.sentAt];
        expect(lives.length, greaterThanOrEqualTo(3));
        for (var k = 1; k < stamps.length; k++) {
          expect(stamps[k], greaterThan(stamps[k - 1]), reason: 'a frozen clock still moves on');
        }
        expect(stamps.first, DateTime.utc(2026, 12, 30, 10).millisecondsSinceEpoch);
        expect(lives.last.exercise, exercises[0].getTranslation('en').name);
      });
    });

    test('freyaLinkExerciseName: no control characters, at most 120 runes, null when empty', () {
      expect(freyaLinkExerciseName('Supino\nreto'), 'Supino reto');
      expect(freyaLinkExerciseName('a' * 130)?.runes.length, 120);
      expect(freyaLinkExerciseName('  '), isNull);
      expect(freyaLinkExerciseName(null), isNull);
    });

    test('a set new to the plan, saved in the same change, is registered after the plan', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      // The same workout with a third set (added), already logged on the phone, in one change.
      final other = ProviderContainer.test(
        overrides: [driftPowerSyncDatabase.overrideWithValue(db)],
      );
      addTearDown(other.dispose);
      startGym(other, sets: 3);
      final three = other.read(gymStateProvider);
      final p3 = Log(
        id: '0193f1a2-7b00-7c3d-8e4f-00000000ab03',
        exerciseId: exercises[0].id,
        slotEntryId: 1,
        repetitions: 8,
        date: DateTime.now(),
      );
      await WorkoutLogRepository(db).addLocalDrift(p3);
      c.read(gymStateProvider.notifier).state = three.copyWith(
        progress: {'log:1:3': PageProgress(done: true, loggedEntry: p3)},
      );
      await idle();
      await fromNative('linkMessage', watchLog(id, 1, '1:3', reps: 11));
      final rows = await db.select(db.workoutLogTable).get();
      expect(rows, hasLength(1));
      expect((rows.single.id, rows.single.repetitions), (p3.id, 11));
    });

    test('the session id is published while the link opens, then withdrawn', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      final seen = <String?>[];
      FreyaLinkChosen? published;
      c.listen(freyaLinkChosenProvider, (_, v) {
        seen.add(v?.id);
        published ??= v;
      });
      startGym(c);
      final id = await following(c);
      expect(seen, [id, null]);
      await published!.ensureSession();
      expect((ensured.last.id, ensured.last.dayId, ensured.last.routineId), (id, 1, 1));
    });

    test('a set saved because the link took too long joins the session the link chose', () async {
      final c = ProviderContainer.test();
      addTearDown(c.dispose);
      const id = '0193f1a2-7b00-7c3d-8e4f-0000000000ff';
      var created = 0;
      c.read(freyaLinkQueueProvider.notifier).set(Completer<WatchCommandHandler?>().future);
      c.read(freyaLinkChosenProvider.notifier).set((id: id, ensureSession: () async => created++));
      final ref = c.read(Provider((ref) => ref));
      final log = Log(exerciseId: 1, date: DateTime.now());
      String? savedIn;
      await freyaLinkWrite(
        ref,
        'log:1:1',
        log,
        wasDone: false,
        add: () async => savedIn = log.sessionId,
        update: () async {},
        wait: const Duration(milliseconds: 20),
      );
      expect(savedIn, id);
      expect(created, 1, reason: 'its workout session row exists first');
    });
  });

  group('freyaLive', () {
    GymModeState state({FreyaStoredRest? rest, int page = 1}) {
      final c = ProviderContainer.test();
      addTearDown(c.dispose);
      final n = c.read(gymStateProvider.notifier);
      n.state = GymModeState(
        showExercisePages: false,
        showTimerPages: true,
        dayId: 1,
        iteration: 1,
        routine: _routine([_config(1, exercises[0]), _config(1, exercises[0])]),
        isInitialized: true,
        workoutStart: workoutStart,
      );
      n.calculatePages();
      n.state = n.state.copyWith(currentPage: page, freyaRest: rest);
      return n.state;
    }

    test('a rest longer than an hour is sent as an hour (the watch takes 0…3600)', () {
      final live = freyaLive(
        state(
          rest: FreyaStoredRest(
            setKey: '1:1',
            startedAt: DateTime.utc(2026, 12, 29, 18),
            total: const Duration(hours: 2),
          ),
        ),
        owner: _owner,
        sessionId: '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f',
        lastSeq: 0,
        sentAt: 1797509160000,
      );
      expect(live?.rest?.total, 3600);
      expect(
        parseWatchLink(encodeWatchLink(live!)).message,
        isA<WatchLinkLive>(),
        reason: 'the watch accepts it',
      );
    });

    test("on the workout's last page the watch is told the end is near", () {
      final s = state();
      final last = s.pages.firstWhere((p) => p.type == PageType.session).pageIndex;
      final live = freyaLive(
        state(page: last),
        owner: _owner,
        sessionId: '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f',
        lastSeq: 0,
        sentAt: 1797509160000,
      );
      expect(live?.phase, WatchLinkPhase.endPrompt);
    });
  });

  group("step 4: the watch's end, and the same session opening again", () {
    Future<String> following(ProviderContainer c) async {
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      return lastLive().sessionId;
    }

    /// The watch's tap on its end: an hour into the workout.
    final tap = workoutStart.add(const Duration(hours: 1));

    String watchEnd(String id, {int seq = 1}) => encodeWatchLink(
      WatchLinkCommand.watchEnd(
        owner: _owner,
        sessionId: id,
        seq: seq,
        at: tap.millisecondsSinceEpoch,
      ),
    );

    void phoneSet(ProviderContainer c, String id, DateTime at) => c
        .read(gymStateProvider.notifier)
        .markSlotPageAsDone(
          'log:1:1',
          isDone: true,
          log: Log(id: 'r1', exerciseId: 1, sessionId: id, date: at),
        );

    Future<WorkoutSession> sessionRow() async =>
        (await db.select(db.workoutSessionTable).get()).single;

    Map<String, Object?> endSent() =>
        jsonDecode(sent.firstWhere((s) => s.$1 == 'transferEnd').$2! as String)
            as Map<String, Object?>;

    test('the same session opening again with nothing changed sends its live again', () async {
      const id = '0193f1a2-7b00-7c3d-8e4f-0000000000aa';
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      phoneSet(c, id, DateTime.now());
      expect(await following(c), id);
      // Desligar relógio closes the link; turned on again, gym mode shown again opens the same session.
      account = (owner: _owner, optedIn: false, signedOut: false);
      c.read(freyaWatchStatusProvider.notifier).set(const WatchStatus(loggedIn: true));
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.off);
      account = (owner: _owner, optedIn: true, signedOut: false);
      sent.clear();
      c.read(gymModeVisibleProvider.notifier).set(false);
      c.read(gymModeVisibleProvider.notifier).set(true);
      expect(await following(c), id);
      expect(sentLinks().whereType<WatchLinkLive>(), isNotEmpty);
    });

    test('nothing logged on the phone after it: the workout ends at the tap as Salvar ends it, '
        'and the watch gets end (save: true)', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      phoneSet(c, id, tap.subtract(const Duration(minutes: 5)));
      await WorkoutSessionRepository(db).addLocalDrift(
        WorkoutSession(id: id, routineId: 1, dayId: 1, datetimeStart: workoutStart),
      );
      c
          .read(freyaEndEditsProvider.notifier)
          .set(workoutStart, const FreyaEndEdits(notes: 'Pesado'));
      sent.clear();
      await fromNative('linkMessage', watchEnd(id));
      await until(() => methods().contains('transferEnd'));
      final row = await sessionRow();
      expect(row.datetimeEnd?.isAtSameMomentAs(tap), isTrue);
      expect(row.notes, 'Pesado', reason: "the end page's edits are saved with it");
      expect(c.read(gymStateProvider).isInitialized, isFalse);
      expect(c.read(freyaEndEditsProvider), isNull);
      expect(await c.read(freyaEndedWorkoutsProvider.future), contains(id));
      expect(ui, ['leave']);
      expect((endSent()['sessionId'], endSent()['save']), (id, true));
      expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
    });

    test(
      'a set logged on the phone after it: the phone asks; Encerrar ends it at that tap',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        phoneSet(c, id, tap.add(const Duration(minutes: 2)));
        await fromNative('linkMessage', watchEnd(id));
        await until(() => ui.isNotEmpty);
        await idle();
        expect(ui, ['ask']);
        expect(c.read(gymStateProvider).isInitialized, isTrue, reason: 'the workout goes on');
        expect(await db.select(db.workoutSessionTable).get(), isEmpty);
        expect(methods(), isNot(contains('transferEnd')));
        final pressed = tap.add(const Duration(minutes: 10));
        withClock(Clock.fixed(pressed), endHere!);
        await until(() => methods().contains('transferEnd'));
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(pressed), isTrue);
        expect((await sessionRow()).id, id);
        expect(c.read(gymStateProvider).isInitialized, isFalse);
        expect(ui, ['ask', 'leave']);
      },
    );

    test(
      'a late end (gym mode closed) is kept, and ends the workout when its session opens again',
      () async {
        final first = containerWith();
        startGym(first);
        final id = await following(first);
        first.dispose(); // the app stopped mid-workout
        final c = containerWith();
        addTearDown(c.dispose);
        File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
        await c.read(freyaGymLinkProvider).drain();
        expect(File('${paths.commands.path}/end-$id.json').existsSync(), isTrue);
        expect(await ledger.heldCommands(_owner), isEmpty, reason: 'not in Revisar');
        startGym(c);
        await until(() => !c.read(gymStateProvider).isInitialized);
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(tap), isTrue);
        expect(ui, ['leave']);
        expect(File('${paths.commands.path}/end-$id.json').existsSync(), isFalse);
        await idle();
        expect(c.read(freyaLinkQueueProvider), isNull, reason: 'the link closed');
      },
    );

    /// Gym mode's own tap on the set 1:1, its form opened at [opened], saved at [saved].
    Future<void> phoneTap(
      ProviderContainer c, {
      required DateTime opened,
      required DateTime saved,
    }) {
      final n = c.read(gymStateProvider.notifier);
      n.setCurrentPage(n.state.pageIndexOf('log:1:1')!);
      // The form dates its set when it opens.
      withClock(
        Clock.fixed(opened),
        () =>
            c.read(gymLogProvider.notifier).setLog(Log.fromSetConfigData(_config(1, exercises[0]))),
      );
      expect(c.read(gymLogProvider)!.date, opened);
      return withClock(Clock.fixed(saved), n.logCurrentSet);
    }

    test(
      'a set saved on the phone after the tap, its form opened before it: the phone asks',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        await phoneTap(
          c,
          opened: tap.subtract(const Duration(minutes: 5)),
          saved: tap.add(const Duration(minutes: 2)),
        );
        await fromNative('linkMessage', watchEnd(id));
        await until(() => ui.isNotEmpty);
        expect(ui, ['ask']);
        expect(c.read(gymStateProvider).isInitialized, isTrue, reason: 'the workout goes on');
      },
    );

    group('a late end of a workout gym mode does not open again', () {
      /// The app stopped mid-workout ([phoneAfter]: after a set saved on the phone after the tap); its workout
      /// session row is stored, and gym mode saved its progress.
      Future<String> stopped({bool phoneAfter = false}) async {
        final first = containerWith();
        startGym(first);
        final id = await following(first);
        if (phoneAfter) {
          await phoneTap(
            first,
            opened: tap.subtract(const Duration(minutes: 5)),
            saved: tap.add(const Duration(minutes: 2)),
          );
        }
        first.dispose();
        await WorkoutSessionRepository(db).addLocalDrift(
          WorkoutSession(id: id, routineId: 1, dayId: 1, datetimeStart: workoutStart),
        );
        await PreferenceHelper.asyncPref.setString(
          PREFS_WORKOUT_PROGRESS,
          jsonEncode(
            WorkoutProgress(
              dayId: 1,
              iteration: 1,
              currentPageKey: 'log:1:2',
              workoutStart: workoutStart,
              validUntil: workoutStart.add(const Duration(days: 2)),
            ).toJson(),
          ),
        );
        sent.clear();
        return id;
      }

      test('it ends the stored workout at the tap, and gym mode will not bring it back', () async {
        final id = await stopped();
        final c = containerWith();
        addTearDown(c.dispose);
        File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
        await c.read(freyaGymLinkProvider).drain();
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(tap), isTrue);
        expect(File('${paths.commands.path}/end-$id.json').existsSync(), isFalse);
        expect(await ledger.linkDone(id), {1}, reason: 'a later copy of it is a replay');
        expect(await c.read(freyaEndedWorkoutsProvider.future), contains(id));
        expect(await PreferenceHelper.asyncPref.getString(PREFS_WORKOUT_PROGRESS), isNull);
        expect(await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey), isNull);
        expect(ui, isEmpty);
        expect(c.read(freyaLinkQueueProvider), isNull, reason: 'no handler opened');
      });

      test('kept before the app stopped, it applies at the start', () async {
        final id = await stopped();
        File('${paths.commands.path}/end-$id.json').writeAsStringSync(watchEnd(id));
        final c = containerWith();
        addTearDown(c.dispose);
        await until(() => !File('${paths.commands.path}/end-$id.json').existsSync());
        await idle();
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(tap), isTrue);
      });

      test(
        'a set saved on the phone after the tap: the phone asks; Encerrar ends it then',
        () async {
          final id = await stopped(phoneAfter: true);
          final c = containerWith();
          addTearDown(c.dispose);
          File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
          await c.read(freyaGymLinkProvider).drain();
          await until(() => ui.isNotEmpty);
          expect(ui, ['ask']);
          expect((await sessionRow()).datetimeEnd, isNull);
          final pressed = tap.add(const Duration(minutes: 10));
          withClock(Clock.fixed(pressed), endHere!);
          for (var i = 0; i < 1000 && (await sessionRow()).datetimeEnd == null; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(pressed), isTrue);
        },
      );

      test('a workout the phone already ended stays as it is', () async {
        final id = await stopped();
        final ended = workoutStart.add(const Duration(minutes: 30));
        await WorkoutSessionRepository(db).editLocalDrift(
          (await sessionRow()).copyWith(datetimeEnd: ended),
        );
        final c = containerWith();
        addTearDown(c.dispose);
        File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
        await c.read(freyaGymLinkProvider).drain();
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(ended), isTrue);
        expect(File('${paths.commands.path}/end-$id.json').existsSync(), isFalse);
        expect(ui, isEmpty);
      });
    });
  });

  testWidgets('leaving gym mode pops the gym screen and what is above it, nothing below', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await pumpApp(
      tester,
      const Text('home'),
      navigatorKey: nav,
      routes: {
        GymModeScreen.routeName: (_) => const Text('gym'),
        '/other': (_) => const Text('other'),
      },
    );
    unawaited(nav.currentState!.pushNamed('/other'));
    unawaited(nav.currentState!.pushNamed(GymModeScreen.routeName));
    await tester.pumpAndSettle();
    unawaited(showDialog<void>(context: nav.currentContext!, builder: (_) => const Text('dialog')));
    await tester.pumpAndSettle();
    freyaLeaveGymMode(nav.currentState);
    await tester.pumpAndSettle();
    expect(find.text('other'), findsOneWidget);
    expect(find.text('gym'), findsNothing);
    expect(find.text('dialog'), findsNothing);
  });

  testWidgets('the phone asks in Portuguese whether to end the workout too', (tester) async {
    final messenger = GlobalKey<ScaffoldMessengerState>();
    var ended = 0;
    await pumpApp(
      tester,
      const Scaffold(body: SizedBox()),
      scaffoldMessengerKey: messenger,
      locale: const Locale('pt'),
    );
    freyaAskEndHere(messenger.currentState, pt: true, onEnd: () => ended++);
    await tester.pumpAndSettle();
    expect(find.text('O relógio encerrou o treino. Encerrar aqui também?'), findsOneWidget);
    await tester.tap(find.text('Encerrar'));
    await tester.pumpAndSettle();
    expect(ended, 1);
  });

  test('without a link, a gym mode write is the plain write', () async {
    final c = ProviderContainer.test();
    addTearDown(c.dispose);
    var writes = 0;
    final ref = c.read(Provider((ref) => ref));
    await freyaLinkWrite(
      ref,
      'log:1:1',
      Log(exerciseId: 1, date: DateTime.now()),
      wasDone: false,
      add: () async => writes++,
      update: () async => fail('a new set is added'),
    );
    expect(writes, 1);
  });

  testWidgets("gym mode's chip names what the watch does", (tester) async {
    final c = ProviderContainer.test();
    addTearDown(c.dispose);
    await pumpApp(
      tester,
      Scaffold(body: freyaLinkChip(const SizedBox(width: 300, height: 300))),
      container: c,
      locale: const Locale('pt'),
      size: const Size(400, 400),
    );
    expect(find.byKey(const ValueKey('freya-link-chip')), findsNothing);
    c.read(freyaLinkStateProvider.notifier).set(FreyaLinkState.following);
    await tester.pump();
    expect(find.text('Relógio acompanhando'), findsOneWidget);
    c.read(freyaLinkStateProvider.notifier).set(FreyaLinkState.watchBusy);
    await tester.pump();
    expect(find.text('Treino em andamento no relógio'), findsOneWidget);
    c.read(freyaLinkStateProvider.notifier).set(FreyaLinkState.alone);
    await tester.pump();
    expect(find.byKey(const ValueKey('freya-link-chip')), findsNothing);
  });
}
