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
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/added_exercise.dart';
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
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_stored_workout.dart';
import 'package:wger/lamaral/gym_ui/freya_end_page.dart';
import 'package:wger/lamaral/surfaces.dart' show freyaGymQuietProvider;
import 'package:wger/lamaral/watch/added_exercises.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/commands.dart' show WatchCommandHandler, holdLateWatchCommand;
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/gym_link.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart' show watchOwnerTag;
import 'package:wger/lamaral/watch/stored_rest.dart';
import 'package:wger/lamaral/watch/watch_follow.dart';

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

  /// The watch app's `freya_follow` answer (`watchFollows`): false for an older watch app.
  late bool follows;

  /// The watch app's `freya_led` answer (`watchLed`, step 5): false for one that doesn't apply the phone's commands.
  late bool led;

  /// Runs while the watch is asked `watchLed` (the moment between the status answer and the follow).
  void Function()? whileLedAsked;

  /// The account WatchSync reports; tests change it and announce it with a new WatchStatus.
  late FreyaLinkAccount account;

  /// When set, the link's backend waits for it (the link is "opening" meanwhile).
  late Completer<void>? backendGate;

  /// What the watch's `sendLink` does: by default it answers [watchReply]; null throws as a missing bridge.
  late bool watchReachable;

  /// What the watch answers a `live` with; by default the same `live` (a watch that follows this session).
  late String? Function(String live) watchReply;

  /// What the watch's end did outside gym state: `leave` (gym mode closed).
  late List<String> ui;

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
    follows = true;
    led = true;
    whileLedAsked = null;
    watchReply = (live) => live;
    account = (owner: _owner, optedIn: true, signedOut: false);
    backendGate = null;
    watchReachable = true;
    ui = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments;
      sent.add((call.method, args is Map ? Map<String, Object?>.from(args) : args));
      return switch (call.method) {
        'startWatchApp' => startReply,
        'watchFollows' => follows,
        'watchLed' => _answer(whileLedAsked, led),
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
        freyaLinkUiProvider.overrideWithValue((leaveGymMode: () => ui.add('leave'))),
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

  /// What reached the native side, without `watchFollows` (a read of the watch's context, asked before each start).
  List<String> methods() => [
    for (final (m, _) in sent)
      if (m != 'watchFollows') m,
  ];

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

  /// The late watch sets waiting in Revisar.
  Future<List<WatchHeldCommand>> held() => ledger.heldCommands(_owner);

  group('the switch: on in this build, and off still keeps gym mode from the watch', () {
    test('the switch is on by default', () {
      final c = ProviderContainer.test();
      addTearDown(c.dispose);
      expect(c.read(freyaTogetherProvider), isTrue);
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
        expect(methods().take(2), ['sendLink', 'startWatchApp']);
        expect(
          jsonDecode(sent.firstWhere((s) => s.$1 == 'sendLink').$2! as String),
          {'v': 2, 'kind': 'status'},
          reason: "step 5: the watch's own workout is asked about before the phone starts one",
        );
        final live = lastLive();
        expect((live.owner, live.routineId, live.dayId, live.iteration), (_owner, 1, 1, 1));
        expect(live.setKey, '1:1');
        expect(live.draft, isNull, reason: "the form hasn't loaded the set's values yet");
        expect(live.phase, WatchLinkPhase.active);
        final context =
            sent.lastWhere((s) => s.$1 == 'updateLinkContext').$2! as Map<String, Object?>;
        expect(parseWatchLink(context['live']! as String).message, isA<WatchLinkLive>());
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.following);
      },
    );

    test(
      'an older watch app (no freya_follow in its context) is never opened: it would start a workout of its own',
      () async {
        follows = false;
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.alone);
        await idle();
        expect(sent.map((s) => s.$1), contains('watchFollows'), reason: 'asked before the start');
        expect(
          methods(),
          ['sendLink', 'updateLinkContext'],
          reason: 'no startWatchApp, no live: only the status ask (step 5)',
        );
        expect(sentLinks().whereType<WatchLinkLive>(), isEmpty);
      },
    );

    test(
      'a watch not reached at the start: no message, but the context live stays current and status is answered',
      () async {
        startReply = 'unavailable';
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.alone);
        await idle();
        expect(methods(), ['sendLink', 'startWatchApp', 'updateLinkContext']);
        WatchLinkLive contextLive() =>
            parseWatchLink(
                  (sent.lastWhere((s) => s.$1 == 'updateLinkContext').$2! as Map)['live']!
                      as String,
                ).message!
                as WatchLinkLive;
        expect(contextLive().setKey, '1:1');
        // A change: the context follows (Acompanhar needs it), never a message.
        c.read(gymStateProvider.notifier).setCurrentPage(3);
        await until(() => contextLive().setKey == '1:2');
        expect(
          methods().where((m) => m == 'sendLink'),
          hasLength(1),
          reason: 'only the status ask before the start, never a live',
        );
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.alone);
        // The watch's status is still answered with this session's live.
        final status = await fromNative('linkMessage', '{"v":2,"kind":"status"}');
        expect(
          (parseWatchLink(status! as String).message! as WatchLinkLive).sessionId,
          contextLive().sessionId,
        );
      },
    );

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
      // A live, not just any link: the restarted link asks the watch's status first
      await until(() => sentLinks().whereType<WatchLinkLive>().isNotEmpty);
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

    test(
      'left without saving after a set done on the phone: the watch still saves (it may never have heard of it)',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await following(c);
        final p1 = Log(
          id: '0193f1a2-7b00-7c3d-8e4f-00000000ab01',
          exerciseId: exercises[0].id,
          slotEntryId: 1,
          repetitions: 8,
          date: DateTime.now(),
        );
        await WorkoutLogRepository(db).addLocalDrift(p1);
        final gym = c.read(gymStateProvider.notifier);
        gym.state = gym.state.copyWith(
          progress: {'log:1:1': PageProgress(done: true, loggedEntry: p1)},
        );
        await idle();
        sent.clear();
        c.read(gymModeVisibleProvider.notifier).set(false);
        gym.clear();
        await until(() => ends().isNotEmpty);
        expect(ends().single['save'], true);
      },
    );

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
      'a set logged on the phone after it: the workout ends too, without a question, at that set',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        final later = tap.add(const Duration(minutes: 2));
        phoneSet(c, id, tap.subtract(const Duration(minutes: 10)));
        c
            .read(gymStateProvider.notifier)
            .markSlotPageAsDone(
              'log:1:2',
              isDone: true,
              log: Log(id: 'r2', exerciseId: 1, sessionId: id, date: later),
            );
        await fromNative('linkMessage', watchEnd(id));
        await until(() => ui.isNotEmpty);
        await until(() => methods().contains('transferEnd'));
        expect(ui, ['leave']);
        expect(c.read(gymStateProvider).isInitialized, isFalse);
        expect((await sessionRow()).id, id);
        expect(
          (await sessionRow()).datetimeEnd?.isAtSameMomentAs(later),
          isTrue,
          reason: 'the set stays inside the workout',
        );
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
        expect(
          [
            for (final (m, a) in sent)
              if (m == 'transferLinkAck') jsonDecode(a! as String),
          ],
          [
            {
              'v': 2,
              'kind': 'ack',
              'owner': _owner,
              'sessionId': id,
              'seqs': [1],
            },
          ],
          reason: 'kept on the phone: confirmed to the watch, which then lets it go (M5)',
        );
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
      'a set saved on the phone after the tap, its form opened before it: ended at that save, no question',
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
        await until(() => methods().contains('transferEnd'));
        expect(ui, ['leave']);
        expect(c.read(gymStateProvider).isInitialized, isFalse);
        // Ends at the phone's save (the handler's clock), after the tap.
        final saved = (await ledger.phoneSavedAt(id))!;
        expect(saved.isAfter(tap), isTrue);
        expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(saved), isTrue);
        final logs = await db.select(db.workoutLogTable).get();
        expect(logs.map((l) => l.sessionId), [id], reason: 'the set stays in the workout');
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

      test(
        "part 2: the watch's late sets still waiting in Revisar go into the workout first",
        () async {
          final id = await stopped();
          final loggedAt = tap.subtract(const Duration(minutes: 5));
          await holdLateWatchCommand(
            ledger: ledger,
            paths: paths,
            command: WatchLinkCommand.log(
              owner: _owner,
              sessionId: id,
              seq: 1,
              setKey: '1:2',
              values: const WatchLinkValues(reps: 7, weight: 40, rir: null, weightUnit: 2),
              at: loggedAt.millisecondsSinceEpoch,
            ),
            now: tap,
          );
          expect(await held(), hasLength(1));
          final c = containerWith();
          addTearDown(c.dispose);
          File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id, seq: 2));
          await c.read(freyaGymLinkProvider).drain();
          final row = (await db.select(db.workoutLogTable).get()).single;
          expect((row.sessionId, row.repetitions, row.weightUnitId), (id, 7, 2));
          expect(row.date.isAtSameMomentAs(loggedAt), isTrue);
          expect(await held(), isEmpty, reason: 'none left in Revisar');
          expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(tap), isTrue);
        },
      );

      test(
        'part 2: a late set of one the phone saved after the watch logged it stays in Revisar, no row changed',
        () async {
          final id = await stopped();
          final loggedAt = tap.subtract(const Duration(minutes: 5));
          Future<void> late(int seq, String key) => holdLateWatchCommand(
            ledger: ledger,
            paths: paths,
            command: WatchLinkCommand.log(
              owner: _owner,
              sessionId: id,
              seq: seq,
              setKey: key,
              values: const WatchLinkValues(reps: 7, weight: 40, rir: null),
              at: loggedAt.millisecondsSinceEpoch,
            ),
            now: tap,
          );
          await late(1, '1:1');
          await late(2, '1:2');
          // Gym mode saved set 1 a minute after the watch logged it; set 2 never.
          await ledger.notePhoneSetSaved(id, '1:1', loggedAt.add(const Duration(minutes: 1)));
          final c = containerWith();
          addTearDown(c.dispose);
          File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id, seq: 3));
          await c.read(freyaGymLinkProvider).drain();
          final rows = await db.select(db.workoutLogTable).get();
          expect(rows, hasLength(1), reason: 'set 2 only');
          expect(
            [for (final h in await held()) h.seq],
            [1],
            reason: "set 1's older values wait for a tap",
          );
          expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(tap), isTrue);
        },
      );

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
        'a set saved on the phone after the tap: it ends there too, without a question, at that save',
        () async {
          final id = await stopped(phoneAfter: true);
          final c = containerWith();
          addTearDown(c.dispose);
          File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
          await c.read(freyaGymLinkProvider).drain();
          for (var i = 0; i < 1000 && (await sessionRow()).datetimeEnd == null; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(ui, isEmpty, reason: 'nothing asked');
          final saved = (await ledger.phoneSavedAt(id))!;
          expect(saved.isAfter(tap), isTrue);
          expect(
            (await sessionRow()).datetimeEnd?.isAtSameMomentAs(saved),
            isTrue,
            reason: 'at that save',
          );
          final logs = await db.select(db.workoutLogTable).get();
          expect(logs.map((l) => l.sessionId).toSet(), {
            id,
          }, reason: 'the set stays in the workout');
        },
      );

      test(
        'a set stored after the tap without the link: it ends there too, at that set, without a question',
        () async {
          final id = await stopped();
          final later = tap.add(const Duration(minutes: 3));
          for (final at in [tap.subtract(const Duration(minutes: 10)), later]) {
            await WorkoutLogRepository(db).addLocalDrift(
              Log(exerciseId: 1, sessionId: id, routineId: 1, date: at),
            );
          }
          final c = containerWith();
          addTearDown(c.dispose);
          File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(watchEnd(id));
          await c.read(freyaGymLinkProvider).drain();
          for (var i = 0; i < 1000 && (await sessionRow()).datetimeEnd == null; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(ui, isEmpty, reason: 'nothing asked');
          expect((await sessionRow()).datetimeEnd?.isAtSameMomentAs(later), isTrue);
        },
      );

      test(
        'a new workout started before the late end of the stored one arrives: only the old one ends',
        () async {
          final id = await stopped();
          await PreferenceHelper.asyncPref.remove(PREFS_WORKOUT_PROGRESS);
          await PreferenceHelper.asyncPref.remove(freyaLinkSessionKey);
          final c = containerWith();
          addTearDown(c.dispose);
          startGym(c);
          final newId = await following(c);
          expect(newId, isNot(id), reason: 'Começar treino gets a new session');
          sent.clear();
          await fromNative('linkMessage', watchEnd(id));
          for (var i = 0; i < 1000; i++) {
            final row = (await db.select(db.workoutSessionTable).get()).firstWhere(
              (r) => r.id == id,
            );
            if (row.datetimeEnd != null) {
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          await idle();
          final rows = {for (final r in await db.select(db.workoutSessionTable).get()) r.id: r};
          expect(
            rows[id]!.datetimeEnd?.isAtSameMomentAs(tap),
            isTrue,
            reason: 'the old one ends at the tap',
          );
          expect(rows[newId]?.datetimeEnd, isNull, reason: 'the new one goes on');
          expect(c.read(gymStateProvider).isInitialized, isTrue);
          expect(ui, isEmpty, reason: 'gym mode stays, nothing asked');
          expect(
            methods(),
            isNot(contains('transferEnd')),
            reason: 'no end goes to the watch for the new one',
          );
          expect(c.read(freyaLinkStateProvider), FreyaLinkState.following);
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

  group('step 5: the phone follows a workout started on the watch', () {
    const ownSid = '0193f1a2-7b00-7c3d-8e4f-00000000beef';

    /// The watch's own workout, as its answer to `status`, `live` and `cmd` (§2.7).
    String ownLive({String owner = _owner, String sid = ownSid}) => encodeWatchLink(
      WatchLinkLive(
        owner: owner,
        sessionId: sid,
        routineId: 1,
        dayId: 1,
        iteration: 1,
        setKey: '1:1',
        draft: null,
        canLog: true,
        rest: null,
        paused: false,
        phase: WatchLinkPhase.active,
        done: const [],
        lastSeq: 2,
        unsent: 0,
        workoutStart: workoutStart.millisecondsSinceEpoch,
        sentAt: workoutStart.millisecondsSinceEpoch + 60000,
        exercise: 'Supino reto',
      ),
    );

    /// Answers `status` with the watch's own workout, anything else as before (an echo).
    void watchRuns(String live) =>
        watchReply = (m) => (jsonDecode(m) as Map)['kind'] == 'status' ? live : m;

    test(
      'status first: a workout of its own on the watch is followed; the phone starts nothing and writes nothing',
      () async {
        watchRuns(ownLive());
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
        await idle();
        final f = c.read(watchFollowProvider)!;
        expect((f.live.sessionId, f.live.lastSeq, f.led), (ownSid, 2, true));
        expect(
          c.read(freyaGymQuietProvider),
          isTrue,
          reason: "no notification or Live Activity of the phone's own gym state",
        );
        expect(methods(), [
          'sendLink',
          'watchLed',
        ], reason: 'no startWatchApp, no live, no context');
        expect(sentLinks().whereType<WatchLinkLive>(), isEmpty);
        expect(
          await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey),
          isNull,
          reason: 'no id of its own published (switch review, step 5 point 3)',
        );
        expect(ensured, isEmpty);
        // gym mode moving on starts nothing either
        c.read(gymStateProvider.notifier).setCurrentPage(2);
        await idle();
        expect(methods(), ['sendLink', 'watchLed']);
      },
    );

    test('an older watch app without freya_led is followed read-only', () async {
      watchRuns(ownLive());
      led = false;
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
      expect(c.read(watchFollowProvider)!.led, isFalse);
      expect(c.read(watchFollowProvider)!.canAct, isFalse);
    });

    test("another account's workout on the watch: the phone leads its own as before", () async {
      watchRuns(ownLive(owner: '8@3f2a9c1e'));
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) != FreyaLinkState.off);
      await until(() => methods().contains('startWatchApp'));
      expect(c.read(watchFollowProvider), isNull);
    });

    test("the watch following this phone's own session is not mistaken for its own workout", () async {
      // A first open: the phone's session, which the watch follows (its status answer is that session's live).
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      final phoneSid = lastLive().sessionId;
      c.dispose();
      // The app comes back to the same workout: the watch's status answer is the phone's own session.
      sent.clear();
      watchRuns(ownLive(sid: phoneSid));
      final again = containerWith();
      addTearDown(again.dispose);
      startGym(again);
      await until(() => again.read(freyaLinkStateProvider) == FreyaLinkState.following);
      expect(again.read(watchFollowProvider), isNull);
      expect(lastLive().sessionId, phoneSid);
    });

    for (final (what, mark) in <(String, Future<void> Function())>[
      ('took a command', () => ledger.setLinkSeq(ownSid, 3, workoutStart)),
      ('decided in Revisar', () => ledger.markLinkDone(ownSid, [1], _owner, workoutStart)),
    ]) {
      test(
        "a session this phone led ($what, no longer the saved one) is never followed as the watch's own",
        () async {
          await mark();
          watchRuns(ownLive());
          final c = containerWith();
          addTearDown(c.dispose);
          startGym(c);
          await until(() => methods().contains('startWatchApp'));
          expect(c.read(watchFollowProvider), isNull);
        },
      );
    }

    test('a set already done on the phone: never asked, the phone leads it', () async {
      watchRuns(ownLive());
      final c = containerWith();
      addTearDown(c.dispose);
      final n = c.read(gymStateProvider.notifier);
      startGym(c);
      n.state = n.state.copyWith(progress: {'log:1:1': const PageProgress(done: true)});
      await until(() => c.read(freyaLinkStateProvider) != FreyaLinkState.off);
      await idle();
      expect(c.read(watchFollowProvider), isNull);
      expect(sentLinks().whereType<WatchLinkStatus>(), isEmpty);
    });

    test('closing a followed workout that ended: gym mode leaves, holding nothing', () async {
      watchRuns(ownLive());
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
      c.read(freyaGymLinkProvider).closeWatchFollow();
      expect(c.read(watchFollowProvider), isNull);
      expect(c.read(freyaGymQuietProvider), isFalse);
      expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
      expect(c.read(gymStateProvider).isInitialized, isFalse);
      expect(ui, ['leave']);
    });

    test(
      "the X (gym mode closed) frees the phone: the watch's workout goes on, and opening again follows it again",
      () async {
        watchRuns(ownLive());
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
        await idle();
        sent.clear();
        // The X pops gym mode's route; its screen reports leaving.
        c.read(gymModeVisibleProvider.notifier).set(false);
        await idle();
        expect(c.read(watchFollowProvider), isNull);
        expect(c.read(freyaGymQuietProvider), isFalse);
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
        expect(c.read(gymStateProvider).isInitialized, isFalse, reason: 'no workout of its own');
        expect(
          sentLinks().whereType<WatchLinkCommand>(),
          isEmpty,
          reason: "the watch's workout isn't ended",
        );
        expect(ui, isEmpty, reason: 'already closed');
        // Opened again while that workout runs: asked first, and followed again.
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
        expect(c.read(watchFollowProvider)!.live.sessionId, ownSid);
        // With the watch gone (out of reach, battery dead): closed again, the phone leads a workout of its own.
        c.read(gymModeVisibleProvider.notifier).set(false);
        await idle();
        watchReply = (_) => null;
        sent.clear();
        startGym(c);
        await until(
          () =>
              methods().contains('startWatchApp') ||
              c.read(freyaLinkStateProvider) == FreyaLinkState.alone,
        );
        expect(c.read(watchFollowProvider), isNull);
      },
    );

    for (final (what, after) in <(String, FreyaLinkAccount)>[
      ('a logout', (owner: null, optedIn: false, signedOut: true)),
      ('another account', (owner: '8@3f2a9c1e', optedIn: true, signedOut: false)),
      ('Desligar relógio', (owner: _owner, optedIn: false, signedOut: false)),
    ]) {
      test('$what stops following', () async {
        watchRuns(ownLive());
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
        account = after;
        c.read(freyaWatchStatusProvider.notifier).set(const WatchStatus(loggedIn: true));
        await idle();
        expect(c.read(watchFollowProvider), isNull);
        expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
        expect(c.read(freyaGymQuietProvider), isFalse);
      });
    }

    test('a wipe stops following', () async {
      watchRuns(ownLive());
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchLeads);
      await c.read(freyaGymLinkProvider).closeForWipe();
      expect(c.read(watchFollowProvider), isNull);
      expect(c.read(freyaLinkStateProvider), FreyaLinkState.off);
    });

    test(
      'a set logged on the phone while the watch is asked: the phone leads it, never follows',
      () async {
        late ProviderContainer c;
        watchReply = (m) {
          if ((jsonDecode(m) as Map)['kind'] != 'status') {
            return m;
          }
          // While the watch answers, a set is logged on the phone.
          final n = c.read(gymStateProvider.notifier);
          n.state = n.state.copyWith(progress: {'log:1:1': const PageProgress(done: true)});
          return ownLive();
        };
        c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => methods().contains('startWatchApp'));
        expect(c.read(watchFollowProvider), isNull);
      },
    );

    test(
      'a set logged on the phone while asked whether the watch takes commands: the phone leads it, never follows',
      () async {
        late ProviderContainer c;
        watchReply = (m) => (jsonDecode(m) as Map)['kind'] == 'status' ? ownLive() : m;
        whileLedAsked = () {
          final n = c.read(gymStateProvider.notifier);
          n.state = n.state.copyWith(progress: {'log:1:1': const PageProgress(done: true)});
        };
        c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await until(() => methods().contains('startWatchApp'));
        expect(methods(), contains('watchLed'), reason: 'asked before gym mode is read again');
        expect(c.read(watchFollowProvider), isNull);
      },
    );

    test(
      'busy with its own workout (an older phone flow): asked again until it ends, then alone',
      () async {
        var busy = true;
        watchReply = (m) {
          if ((jsonDecode(m) as Map)['kind'] == 'status') {
            return m; // not answered with a workout: the phone leads
          }
          return busy ? ownLive() : '{"v":2,"kind":"idle","unsent":0}';
        };
        final c = ProviderContainer.test(
          overrides: [
            freyaTogetherProvider.overrideWithValue(true),
            driftPowerSyncDatabase.overrideWithValue(db),
            freyaLinkAccountProvider.overrideWithValue(() => account),
            freyaLinkUiProvider.overrideWithValue((leaveGymMode: () => ui.add('leave'))),
            freyaGymLinkProvider.overrideWith((ref) {
              final l = FreyaGymLink(
                ref,
                resendEvery: const Duration(milliseconds: 20),
                resendTries: 2,
              );
              ref.onDispose(l.dispose);
              l.start();
              return l;
            }),
            freyaLinkBackendProvider.overrideWithValue(
              () async => FreyaLinkBackend(
                owner: _owner,
                ledger: ledger,
                paths: paths,
                repo: WorkoutLogRepository(db),
                ensureSession: (s) async => ensured.add(s),
                openSession: (routineId, at) =>
                    freyaOpenWorkoutSession(db, routineId: routineId, at: at),
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        c.read(freyaGymLinkProvider);
        startGym(c);
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.watchBusy);
        final lives = sentLinks().whereType<WatchLinkLive>().length;
        await until(() => sentLinks().whereType<WatchLinkLive>().length >= lives + 3);
        expect(
          c.read(freyaLinkStateProvider),
          FreyaLinkState.watchBusy,
          reason: 'more than resendTries: a busy watch is asked for as long as it is busy',
        );
        busy = false;
        await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.alone);
      },
    );
  });

  group('part 2: same set, same values', () {
    Future<String> following(ProviderContainer c) async {
      await until(() => c.read(freyaLinkStateProvider) == FreyaLinkState.following);
      return lastLive().sessionId;
    }

    String draft(
      String id,
      String setKey,
      WatchLinkValues values, {
      required String epoch,
      required int rev,
      required int edit,
      String owner = _owner,
    }) => encodeWatchLink(
      WatchLinkCommand.draft(
        owner: owner,
        sessionId: id,
        setKey: setKey,
        values: values,
        base: WatchLinkDraftBase(epoch: epoch, rev: rev, edit: edit),
      ),
    );

    Future<WatchLinkLive> reply(String json) async =>
        parseWatchLink((await fromNative('linkMessage', json))! as String).message!
            as WatchLinkLive;

    /// Gym mode shows the set of [pageKey] and its form has its values.
    Future<void> show(ProviderContainer c, String pageKey) async {
      final n = c.read(gymStateProvider.notifier);
      n.setCurrentPage(n.state.pageIndexOf(pageKey)!);
      await until(() => c.read(freyaLinkFormProvider) == (pageKey: pageKey, loaded: true));
    }

    test(
      "the draft is the form's values once they are in, with their unit, never the plan's",
      () async {
        // Keep last values on: the form takes the exercise's last logged set (in lb) after the plan's numbers.
        await WorkoutLogRepository(db).addLocalDrift(
          Log(
            exerciseId: exercises[0].id,
            repetitions: 11,
            weight: 45,
            weightUnitId: 2,
            date: workoutStart.subtract(const Duration(days: 3)),
          ),
        );
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final n = c.read(gymStateProvider.notifier);
        n.state = n.state.copyWith(stickySetValues: true);
        await following(c);
        await show(c, 'log:1:1');
        await until(() => lastLive().draft != null);
        expect(
          lastLive().draft,
          const WatchLinkValues(reps: 11, weight: 45, rir: null, weightUnit: 2),
        );
        expect(lastLive().draftRev, 0, reason: 'loading the form is no change of the phone');
        expect(
          sentLinks().whereType<WatchLinkLive>().map((l) => l.draft).nonNulls.map((d) => d.reps),
          everyElement(11),
          reason: "the plan's 8 x 40 never went out",
        );
      },
    );

    test(
      "a change on the phone's form (RIR too) sends a new live and raises that set's draftRev",
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        await following(c);
        await show(c, 'log:1:1');
        await until(() => lastLive().draft?.reps == 8);
        final epoch = lastLive().draftEpoch;
        expect(epoch, matches(RegExp(r'^[0-9a-f]{16}$')));
        final form = c.read(gymLogProvider.notifier);
        form.editLog(c.read(gymLogProvider)!.copyWith(rir: 2));
        await until(() => lastLive().draft?.rir == 2);
        expect(lastLive().draftRev, 1);
        form.setWeight(42.5);
        await until(() => lastLive().draft?.weight == 42.5);
        expect((lastLive().draftRev, lastLive().draftEpoch), (2, epoch));
        // Another set: its own counter.
        await show(c, 'log:1:2');
        await until(() => lastLive().setKey == '1:2' && lastLive().draft != null);
        expect(lastLive().draftRev, 0);
        // Back to the first set: its form loads anew (the plan's 40 again), which is no change of the phone's.
        await show(c, 'log:1:1');
        await until(() => lastLive().setKey == '1:1' && lastLive().draft?.weight == 40);
        expect(lastLive().draftRev, 2);
      },
    );

    test("a watch edit of the set on screen goes into the form; the reply says it's in", () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      await show(c, 'log:1:1');
      await until(() => lastLive().draft?.reps == 8);
      final epoch = lastLive().draftEpoch!;
      final live = await reply(
        draft(
          id,
          '1:1',
          const WatchLinkValues(reps: 10, weight: 50, rir: 1, weightUnit: 2),
          epoch: epoch,
          rev: 0,
          edit: 1,
        ),
      );
      final log = c.read(gymLogProvider)!;
      expect((log.repetitions, log.weight, log.rir, log.weightUnitId), (10, 50, 1, 2));
      expect(log.weightUnitObj, isNull, reason: 'no unit object for an id the app has not loaded');
      expect(live.draft, const WatchLinkValues(reps: 10, weight: 50, rir: 1, weightUnit: 2));
      expect((live.watchEdit, live.draftRev), (1, 0), reason: "a watch edit doesn't raise the rev");
      expect(await db.select(db.workoutLogTable).get(), isEmpty, reason: 'an edit is never a set');
    });

    test(
      'fast watch edits on the same base all apply, in edit order; an older one is dropped',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        await show(c, 'log:1:1');
        await until(() => lastLive().draft?.reps == 8);
        final epoch = lastLive().draftEpoch!;
        WatchLinkValues w(num weight) =>
            WatchLinkValues(reps: 8, weight: weight, rir: null, weightUnit: 1);
        for (final (edit, weight) in [(1, 41), (2, 42), (3, 43)]) {
          await reply(draft(id, '1:1', w(weight), epoch: epoch, rev: 0, edit: edit));
          expect(c.read(gymLogProvider)!.weight, weight);
        }
        final late = await reply(draft(id, '1:1', w(41.5), epoch: epoch, rev: 0, edit: 2));
        expect(c.read(gymLogProvider)!.weight, 43, reason: 'edit 2 came after edit 3');
        expect(late.watchEdit, 3);
      },
    );

    test(
      'a watch edit is dropped: another epoch, a phone change since, a set not on screen or done, '
      'another account or session',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        await show(c, 'log:1:1');
        await until(() => lastLive().draft?.reps == 8);
        final epoch = lastLive().draftEpoch!;
        const v = WatchLinkValues(reps: 3, weight: 99, rir: null, weightUnit: 1);
        Future<void> dropped(String json, String why) async {
          await fromNative('linkMessage', json);
          expect(c.read(gymLogProvider)!.repetitions, isNot(3), reason: why);
        }

        await dropped(draft(id, '1:1', v, epoch: 'aaaaaaaa', rev: 0, edit: 1), 'another epoch');
        c.read(gymLogProvider.notifier).setRepetitions(7);
        await until(() => lastLive().draftRev == 1);
        await dropped(draft(id, '1:1', v, epoch: epoch, rev: 0, edit: 1), 'the phone changed it');
        await dropped(draft(id, '1:2', v, epoch: epoch, rev: 0, edit: 1), 'not on screen');
        await dropped(
          draft(id, '1:1', v, epoch: epoch, rev: 1, edit: 1, owner: '8@3f2a9c1e'),
          'another account',
        );
        await dropped(
          draft('0193f1a2-7b00-7c3d-8e4f-00000000beef', '1:1', v, epoch: epoch, rev: 1, edit: 1),
          'another session',
        );
        c
            .read(gymStateProvider.notifier)
            .markSlotPageAsDone(
              'log:1:1',
              isDone: true,
              log: Log(id: 'r1', exerciseId: 1, date: DateTime.now()),
            );
        await dropped(draft(id, '1:1', v, epoch: epoch, rev: 1, edit: 1), 'done');
        // The same edit on the current base applies once the set is not done.
        c.read(gymStateProvider.notifier).markSlotPageAsDone('log:1:1', isDone: false);
        await fromNative('linkMessage', draft(id, '1:1', v, epoch: epoch, rev: 1, edit: 1));
        expect(c.read(gymLogProvider)!.repetitions, 3);
        expect(await held(), isEmpty, reason: 'an edit never goes to Revisar');
      },
    );

    test(
      "on the exercise's overview the form's set has no draft, so the watch can't edit it; a stray edit is "
      'dropped and the reply still has none; a select of that set (Ajustar on the watch) brings the set back',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final n = c.read(gymStateProvider.notifier)..setShowExercisePages(true);
        final id = await following(c);
        await show(c, 'log:1:1');
        await until(() => lastLive().draft?.reps == 8);
        final epoch = lastLive().draftEpoch!;
        // Back to the overview before set 1, which names set 1 as the one that comes next.
        n.setCurrentPage(n.state.pageIndexOf('log:1:1')! - 1);
        expect(n.state.getSlotEntryPageByIndex()!.type, SlotPageType.exerciseOverview);
        await until(() => lastLive().draft == null);
        expect(lastLive().setKey, '1:1', reason: 'the overview names the set that comes next');
        final live = await reply(
          draft(
            id,
            '1:1',
            const WatchLinkValues(reps: 8, weight: 65, rir: null, weightUnit: 1),
            epoch: epoch,
            rev: 0,
            edit: 1,
          ),
        );
        expect(c.read(gymLogProvider)!.weight, isNot(65));
        expect((live.draft, live.watchEdit), (null, 0), reason: 'the watch drops its edit on this');
        // Ajustar opened on the watch asks the phone to that set (`select` of the set it already names): the
        // overview gives way to the set, whose draft then takes an edit.
        await fromNative(
          'linkMessage',
          encodeWatchLink(WatchLinkCommand.select(owner: _owner, sessionId: id, setKey: '1:1')),
        );
        expect(n.state.currentPage, n.state.pageIndexOf('log:1:1'));
        await until(() => lastLive().draft?.reps == 8);
        expect(lastLive().setKey, '1:1');
      },
    );

    test('a queued edit (it never should be) is dropped, not applied or kept', () async {
      final c = containerWith();
      addTearDown(c.dispose);
      startGym(c);
      final id = await following(c);
      await show(c, 'log:1:1');
      await until(() => lastLive().draft?.reps == 8);
      File('${paths.cmdInbox.path}/100-a.json').writeAsStringSync(
        draft(
          id,
          '1:1',
          const WatchLinkValues(reps: 3, weight: 9, rir: null),
          epoch: lastLive().draftEpoch!,
          rev: 0,
          edit: 1,
        ),
      );
      await c.read(freyaGymLinkProvider).drain();
      expect(c.read(gymLogProvider)!.repetitions, 8);
      expect(paths.cmdInbox.listSync(), isEmpty);
    });

    test("doneValues: the logged sets' values, the most recent 100; a set undone leaves done", () {
      final n = ProviderContainer.test();
      addTearDown(n.dispose);
      final gym = n.read(gymStateProvider.notifier);
      gym.state = GymModeState(
        showExercisePages: false,
        showTimerPages: false,
        dayId: 1,
        iteration: 1,
        routine: _routine([for (var i = 0; i < 102; i++) _config(1, exercises[0])]),
        isInitialized: true,
        workoutStart: workoutStart,
      );
      gym.calculatePages();
      // Saved in page order, but logged the other way round: set 102 the oldest, set 1 the newest.
      for (var i = 1; i <= 102; i++) {
        gym.markSlotPageAsDone(
          'log:1:$i',
          isDone: true,
          log: Log(
            id: 'r$i',
            exerciseId: 1,
            repetitions: i,
            weight: 40,
            weightUnitId: 2,
            date: workoutStart.add(Duration(minutes: 200 - i)),
          ),
        );
      }
      gym.markSlotPageAsDone('log:1:50', isDone: false);
      final live = freyaLive(
        gym.state,
        owner: _owner,
        sessionId: '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f',
        lastSeq: 0,
        sentAt: 1797509160000,
      )!;
      expect(live.done, hasLength(101));
      expect(live.done, isNot(contains('1:50')));
      expect(live.doneValues, hasLength(100));
      expect(live.doneValues.keys.first, '1:101', reason: 'the oldest of the 100 most recent');
      expect(live.doneValues.keys.last, '1:1', reason: 'the newest last');
      expect(live.doneValues.keys, isNot(contains('1:102')));
      expect(
        live.doneValues['1:7'],
        const WatchLinkValues(reps: 7, weight: 40, rir: null, weightUnit: 2),
      );
      expect(parseWatchLink(encodeWatchLink(live)).error, isNull);
    });

    test(
      'the watch answers idle (it holds the part of a switch): not busy, the next change goes to it',
      () async {
        watchReply = (_) => '{"v":2,"kind":"idle","unsent":0}';
        final c = ProviderContainer.test(
          overrides: [
            freyaTogetherProvider.overrideWithValue(true),
            driftPowerSyncDatabase.overrideWithValue(db),
            freyaLinkAccountProvider.overrideWithValue(() => account),
            freyaGymLinkProvider.overrideWith((ref) {
              final l = FreyaGymLink(
                ref,
                resendEvery: const Duration(milliseconds: 1),
                resendTries: 2,
              );
              ref.onDispose(l.dispose);
              l.start();
              return l;
            }),
            freyaLinkBackendProvider.overrideWithValue(
              () async => FreyaLinkBackend(
                owner: _owner,
                ledger: ledger,
                paths: paths,
                repo: WorkoutLogRepository(db),
                ensureSession: (s) async => ensured.add(s),
                openSession: (routineId, at) =>
                    freyaOpenWorkoutSession(db, routineId: routineId, at: at),
              ),
            ),
          ],
        );
        addTearDown(c.dispose);
        c.read(freyaGymLinkProvider);
        startGym(c);
        await until(() => methods().where((m) => m == 'sendLink').length >= 2);
        await idle();
        expect(
          c.read(freyaLinkStateProvider),
          FreyaLinkState.starting,
          reason: 'not busy, not alone',
        );
        final before = methods().where((m) => m == 'sendLink').length;
        c.read(gymStateProvider.notifier).setCurrentPage(3);
        await until(() => methods().where((m) => m == 'sendLink').length > before);
        expect(lastLive().setKey, '1:2');
      },
    );

    group('an exercise added on the phone', () {
      void addExercise(ProviderContainer c) {
        final n = c.read(gymStateProvider.notifier);
        n.state = n.state.copyWith(
          addedExercises: [
            AddedExercise(
              afterPageKey: n.state.pages[1].key,
              exercise: exercises[1],
              slotEntryId: 1,
              weightUnit: testWeightUnit2,
            ),
          ],
        );
        n.calculatePages();
      }

      test('its sets are x<id>:<n> on the link and in the plan the watch logs by', () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        addExercise(c);
        await show(c, 'added:1:log:2');
        await until(() => lastLive().setKey == 'x1:2' && lastLive().draft != null);
        expect(lastLive().exercise, isNotNull);
        expect(lastLive().draft?.weightUnit, 2);
        await fromNative(
          'linkMessage',
          encodeWatchLink(
            WatchLinkCommand.log(
              owner: _owner,
              sessionId: id,
              seq: 1,
              setKey: 'x1:1',
              values: const WatchLinkValues(reps: 12, weight: 30, rir: null, weightUnit: 2),
              at: DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
        final row = (await db.select(db.workoutLogTable).get()).single;
        expect((row.exerciseId, row.sessionId, row.weightUnitId), (exercises[1].id, id, 2));
        expect(c.read(gymStateProvider).progressOf('added:1:log:1').done, isTrue);
        await until(() => lastLive().done.contains('x1:1'));
        expect(await held(), isEmpty, reason: 'in the plan: not a set the plan lacks');
      });

      test(
        "the phone's own set of it goes through the link: its row and save time are noted",
        () async {
          final c = containerWith();
          addTearDown(c.dispose);
          startGym(c);
          final id = await following(c);
          addExercise(c);
          await show(c, 'added:1:log:1');
          await c.read(gymStateProvider.notifier).logCurrentSet();
          final row = (await db.select(db.workoutLogTable).get()).single;
          expect(row.sessionId, id);
          expect(await ledger.linkRow(id, 'x1:1'), row.id);
          expect(await ledger.phoneSavedAt(id), isNotNull);
        },
      );

      test('saved with the workout, it comes back after a restart, under the same keys', () async {
        final c = containerWith(together: false);
        addTearDown(c.dispose);
        startGym(c);
        addExercise(c);
        final n = c.read(gymStateProvider.notifier);
        n.setCurrentPage(n.state.pageIndexOf('added:1:log:1')!);
        await idle();
        expect(await PreferenceHelper.asyncPref.getString(freyaAddedExercisesKey), isNotNull);
        final restarted = ProviderContainer.test(
          overrides: [
            driftPowerSyncDatabase.overrideWithValue(db),
            exercisesProvider.overrideWith(() => _FixedExercises(exercises)),
            routineWeightUnitProvider.overrideWith((ref) => Stream.value(testWeightUnits)),
          ],
        );
        addTearDown(restarted.dispose);
        final again = restarted.read(gymStateProvider.notifier);
        final page = await again.open(
          _routine([for (var i = 0; i < 2; i++) _config(1, exercises[0])]),
          1,
          1,
        );
        expect(again.state.addedExercises.single.exercise.id, exercises[1].id);
        expect(again.state.addedExercises.single.weightUnit?.id, 2);
        expect(again.state.getSlotEntryPageByIndex(page)?.key, 'added:1:log:1');
        expect(freyaLinkPlan(again.state).keys, containsAll(['1:1', '1:2', 'x1:1', 'x1:4']));
      });
    });

    test(
      'another workout in the same link session names its added exercises after the earlier ones',
      () async {
        final c = containerWith();
        addTearDown(c.dispose);
        startGym(c);
        final id = await following(c);
        final n = c.read(gymStateProvider.notifier);
        n.state = n.state.copyWith(
          addedExercises: [
            AddedExercise(
              afterPageKey: n.state.pages[1].key,
              exercise: exercises[1],
              slotEntryId: 1,
            ),
          ],
        );
        n.calculatePages();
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
        // The workout expired and gym mode started afresh (no added exercises), still in the same workout session:
        // the link session goes on.
        n.state = n.state.copyWith(validUntil: DateTime.now().subtract(const Duration(minutes: 1)));
        await idle();
        n.state = n.state.copyWith(workoutStart: DateTime.now(), addedExercises: const []);
        n.calculatePages();
        await until(() => c.read(freyaLinkAddedBaseProvider) == 1);
        n.state = n.state.copyWith(
          addedExercises: [
            AddedExercise(
              afterPageKey: n.state.pages[1].key,
              exercise: exercises[0],
              slotEntryId: 1,
            ),
          ],
        );
        n.calculatePages();
        await show(c, 'added:1:log:1');
        await until(() => lastLive().setKey == 'x2:1');
        expect(lastLive().sessionId, id);
        expect(c.read(freyaLinkAddedBaseProvider), 1);
        await idle(); // the new plan's files are written before the folder goes
      },
    );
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
}

/// The exercises of a test, as the app's exercise list.
class _FixedExercises extends Exercises {
  _FixedExercises(this._list);

  final List<Exercise> _list;

  @override
  Stream<ExerciseState> build() => Stream.value(ExerciseState(_list));
}

/// [led], after running [first] (the moment of the ask).
bool _answer(void Function()? first, bool led) {
  first?.call();
  return led;
}
