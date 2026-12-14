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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §12.3 (H-1–H-7)

// The Live Activity through hook H2 on the patched tree (controller + FreyaWorkoutSurfaces + FreyaWorkoutActivity),
// harness after test/lamaral/core/hooks/controller_hook_test.dart. Needs the hooks and live_activity=on.

import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/live_activity/live_activity.dart';

import '../../../test_data/routines.dart';
import '../../features/routines/notifications/workout_notification_controller_test.mocks.dart';

class _FakeService implements WorkoutNotificationService {
  final log = <String>[];

  @override
  bool get supportsControls => true;

  @override
  Future<void> initialize(WorkoutNotificationLabels labels) async {}

  @override
  Future<void> requestPermissions(WorkoutNotificationLabels labels) async {}

  @override
  Future<bool> canScheduleExactAlarms() async => true;

  @override
  Future<void> requestExactAlarms() async {}

  @override
  Future<void> scheduleRestAlarm(RestAlarm alarm, WorkoutNotificationLabels labels) async {}

  @override
  Future<void> showControls(WorkoutControls controls, WorkoutNotificationLabels labels) async {}

  @override
  Future<void> showNotLogged(WorkoutNotificationLabels labels) async => log.add('showNotLogged');

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> actionHandled() async => log.add('actionHandled');
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const restChannel = MethodChannel('de.wger.flutter/rest_activity');
  const laChannel = MethodChannel(kLaChannel);
  const skip = !FreyaFeatures.liveActivity;
  late _FakeService service;
  late MockWorkoutLogRepository logRepo;
  late ProviderContainer container;
  late GymStateNotifier gymState;
  late WorkoutNotificationController controller;
  late List<String> restCalls;
  late List<MethodCall> laCalls;
  late Future<Object?> Function(MethodCall c) laRespond;

  Future<Object?> started(MethodCall c) async =>
      c.method == kLaMethodSync ? {'status': 'started'} : null;

  void stepLifecycle(List<AppLifecycleState> states) =>
      states.forEach(binding.handleAppLifecycleStateChanged);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    restCalls = [];
    laCalls = [];
    laRespond = started;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(restChannel, (call) async {
      restCalls.add(call.method);
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(laChannel, (call) {
      laCalls.add(call);
      return laRespond(call);
    });
    service = _FakeService();
    logRepo = MockWorkoutLogRepository();
    when(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).thenAnswer((_) async {});
    debugFreyaModules = [const LiveActivityModule()];
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugFreyaModules = null;
    FreyaWorkoutSurfaces.debugLastCreated = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(restChannel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(laChannel, null);
  });

  void start() {
    container = ProviderContainer.test(
      overrides: [
        workoutNotificationServiceProvider.overrideWithValue(service),
        workoutLogRepositoryProvider.overrideWithValue(logRepo),
      ],
    );
    controller = container.read(workoutNotificationControllerProvider);
    gymState = container.read(gymStateProvider.notifier);
  }

  List<MethodCall> laSyncs() => laCalls.where((c) => c.method == kLaMethodSync).toList();
  List<MethodCall> laEnds() => laCalls.where((c) => c.method == kLaMethodEnd).toList();
  Map<String, Object?> argsOf(MethodCall c) => (c.arguments as Map).cast<String, Object?>();
  Map<String, Object?> stateOf(MethodCall c) =>
      (argsOf(c)['state']! as Map).cast<String, Object?>();

  SlotPageEntry slotPage(int index) => gymState.state.getSlotEntryPageByIndex(index)!;

  String payloadFor({String? logSlotKey, String? restSlotKey}) => WorkoutNotificationPayload(
    routineId: gymState.state.routine.id!,
    dayId: gymState.state.dayId,
    iteration: gymState.state.iteration,
    workoutStart: gymState.state.workoutStart,
    logSlotKey: logSlotKey,
    restSlotKey: restSlotKey,
  ).encode();

  /// Gym mode open, then in the background on the first rest of the fixture (120 s, real clock).
  Future<void> startRestInBackground() async {
    final routine = getTestRoutine();
    gymState.initData(routine, routine.days.first.id!, 1);
    container.read(gymModeVisibleProvider.notifier).set(true);
    await pumpEventQueue();
    stepLifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    final timer = gymState.state.pages
        .expand((p) => p.slotPages)
        .firstWhere((p) => p.type == SlotPageType.timer);
    gymState.setCurrentPage(timer.pageIndex - 1);
    gymState.setCurrentPage(timer.pageIndex);
    await pumpEventQueue();
  }

  test('H-1 #1409 activity never syncs when LA is on', () async {
    start();
    await startRestInBackground();
    expect(laSyncs(), isNotEmpty);
    expect(restCalls.where((m) => m == 'sync'), isEmpty);
    expect(restCalls.where((m) => m == 'end').length, lessThanOrEqualTo(1));
  }, skip: skip);

  test('H-2 handleAction waits for the activity update', () async {
    start();
    await startRestInBackground();
    final rest = gymState.state.currentPage;
    final gate = Completer<void>();
    laRespond = (c) async {
      await gate.future;
      return started(c);
    };
    final done = controller.handleAction(
      WORKOUT_NOTIFICATION_ACTION_LOG_SET,
      payloadFor(logSlotKey: slotPage(rest + 1).key),
    );
    await pumpEventQueue();
    expect(service.log, isNot(contains('actionHandled')));
    gate.complete();
    await done;
    expect(service.log.where((e) => e == 'actionHandled').length, 1);
  }, skip: skip);

  test('H-3 log planned set from a notification advances the activity', () async {
    start();
    await startRestInBackground();
    final rest = gymState.state.currentPage;
    await controller.handleAction(
      WORKOUT_NOTIFICATION_ACTION_LOG_SET,
      payloadFor(logSlotKey: slotPage(rest + 1).key),
    );
    expect(gymState.state.currentPage, rest + 2);
    final last = laSyncs().last;
    expect(stateOf(last)['phase'], 'resting');
    expect(stateOf(last)['doneSets'], 1);
    expect(argsOf(last)['foreground'], isFalse);
  }, skip: skip);

  test('H-4 extend from a notification moves restEnd by 30 s', () async {
    start();
    await startRestInBackground();
    final rest = gymState.state.currentPage;
    final before = stateOf(laSyncs().last)['restEnd']! as double;
    await controller.handleAction(
      WORKOUT_NOTIFICATION_ACTION_EXTEND_REST,
      payloadFor(restSlotKey: slotPage(rest).key),
    );
    final last = laSyncs().last;
    expect(stateOf(last)['restEnd'], closeTo(before + REST_EXTENSION.inSeconds, 0.001));
    expect(argsOf(last)['staleDate'], closeTo(before + REST_EXTENSION.inSeconds, 0.001));
  }, skip: skip);

  test('H-5 closing gym mode (nothing logged) ends the activity at once', () async {
    start();
    await startRestInBackground();
    container.read(gymModeVisibleProvider.notifier).set(false);
    await pumpEventQueue();
    final end = argsOf(laEnds().last);
    expect(end['policy'], kLaPolicyImmediate);
    expect(end['reason'], kLaReasonAbandoned);
  }, skip: skip);

  test('H-6 background action launch does not clean up', () async {
    stepLifecycle([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    start();
    await controller.handleAction(WORKOUT_NOTIFICATION_ACTION_LOG_SET, null);
    expect(service.log, ['showNotLogged', 'actionHandled']);
    expect(laEnds(), isEmpty);
  }, skip: skip);

  test("H-7 resume cleans once through upstream's cleanUpWhenIdle", () async {
    stepLifecycle([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    start();
    await controller.handleAction(WORKOUT_NOTIFICATION_ACTION_LOG_SET, null);
    expect(laEnds(), isEmpty);
    stepLifecycle([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await pumpEventQueue();
    // a second background → foreground round: still only one cleanup per process
    stepLifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    stepLifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await pumpEventQueue();
    expect(laEnds().length, 1);
    expect(argsOf(laEnds().single)['reason'], kLaReasonCleanup);
  }, skip: skip);

  test(
    'restVisible: the LA surface owns #1409 only once its activity is shown (review fix 5)',
    () async {
      start(); // the controller's first update (cleanUpWhenIdle) builds the surfaces
      final surfaces = FreyaWorkoutSurfaces.debugLastCreated!;
      expect(surfaces.length, 1);
      expect(surfaces.restVisible(true), isTrue, reason: 'nothing shown yet');
      await startRestInBackground();
      expect(surfaces.restVisible(true), isFalse);
    },
    skip: skip,
  );

  /// Gym mode opened in the foreground straight onto the first rest (a cold resume mid-rest).
  Future<void> openOnRest() async {
    final routine = getTestRoutine();
    gymState.initData(routine, routine.days.first.id!, 1);
    final timer = gymState.state.pages
        .expand((p) => p.slotPages)
        .firstWhere((p) => p.type == SlotPageType.timer);
    gymState.setCurrentPage(timer.pageIndex - 1);
    gymState.setCurrentPage(timer.pageIndex);
    container.read(gymModeVisibleProvider.notifier).set(true);
  }

  test(
    'H-8 ownership flip re-runs the controller: #1409 ends once the activity is shown (review fix 5)',
    () async {
      final gate = Completer<void>();
      laRespond = (c) async {
        await gate.future;
        return started(c);
      };
      start();
      await openOnRest();
      await pumpEventQueue();
      // before the plugin answers, #1409 runs as upstream
      expect(restCalls.where((m) => m == 'sync'), isNotEmpty);
      gate.complete();
      await pumpEventQueue();
      expect(restCalls.last, 'end', reason: 'the flip re-ran update() → #1409 visible:false → end');
      final n = restCalls.length;
      final rest = gymState.state.currentPage;
      gymState.setCurrentPage(rest + 1);
      gymState.setCurrentPage(rest + 2);
      await pumpEventQueue();
      expect(restCalls.skip(n).where((m) => m == 'sync'), isEmpty);
    },
    skip: skip,
  );

  test(
    'H-9 Live Activities disabled: #1409 keeps its rest activity via the real controller (review fix 5)',
    () async {
      laRespond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusDisabled} : null;
      start();
      await startRestInBackground();
      expect(laSyncs(), isNotEmpty);
      expect(restCalls.where((m) => m == 'sync'), isNotEmpty);
      expect(FreyaWorkoutSurfaces.debugLastCreated!.restVisible(true), isTrue);
    },
    skip: skip,
  );

  test('H-10 Android: no channel calls, restVisible is a passthrough (review fix 5)', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    start();
    await startRestInBackground();
    expect(laCalls, isEmpty);
    final surfaces = FreyaWorkoutSurfaces.debugLastCreated!;
    expect(surfaces.restVisible(true), isTrue);
    expect(surfaces.restVisible(false), isFalse);
  }, skip: skip);
}
