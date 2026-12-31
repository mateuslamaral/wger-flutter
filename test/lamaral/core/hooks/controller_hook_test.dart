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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

// Hook H2 on the patched tree (tool/lamaral/patches/20_hooks.py). Harness after
// test/features/routines/notifications/workout_notification_controller_test.dart, with a hand-written fake service.

import 'dart:async';
import 'dart:io';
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

import '../../../../test_data/routines.dart';
// The upstream controller test's generated mock (log repository only; the service is a hand-written fake).
import '../../../features/routines/notifications/workout_notification_controller_test.mocks.dart';
import '../helpers.dart';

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
  Future<void> scheduleRestAlarm(RestAlarm alarm, WorkoutNotificationLabels labels) async =>
      log.add('scheduleRestAlarm');

  @override
  Future<void> showControls(WorkoutControls controls, WorkoutNotificationLabels labels) async =>
      log.add('showControls');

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
  late _FakeService service;
  late MockWorkoutLogRepository logRepo;
  late ProviderContainer container;
  late GymStateNotifier gymState;
  late WorkoutNotificationController controller;
  late List<String> log;

  void stepLifecycle(List<AppLifecycleState> states) =>
      states.forEach(binding.handleAppLifecycleStateChanged);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    log = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(restChannel, (call) async {
      log.add('rest:${call.method}');
      return null;
    });
    service = _FakeService();
    logRepo = MockWorkoutLogRepository();
    when(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).thenAnswer((_) async {});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugFreyaModules = null;
    FreyaWorkoutSurfaces.debugLastCreated = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(restChannel, null);
  });

  /// Reads the controller after the module list is set (H2's surfaces are built from it).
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

  void initGymMode() {
    final routine = getTestRoutine();
    gymState.initData(routine, routine.days.first.id!, 1);
  }

  /// Gym mode visible in the background, on the first rest of the fixture (real clock: #1409 shows a rest
  /// only while it lasts).
  Future<void> startRestInBackground() async {
    initGymMode();
    container.read(gymModeVisibleProvider.notifier).set(true);
    stepLifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    final timer = gymState.state.pages
        .expand((p) => p.slotPages)
        .firstWhere((p) => p.type == SlotPageType.timer);
    gymState.setCurrentPage(timer.pageIndex - 1);
    gymState.setCurrentPage(timer.pageIndex);
    await pumpEventQueue();
  }

  test('H2: surfaces receive a full snapshot', () async {
    final surface = RecordingSurface();
    debugFreyaModules = [RecordingModule('la', surface: surface)];
    start();
    initGymMode();
    container.read(gymModeVisibleProvider.notifier).set(true);
    final s = surface.snapshots.last;
    expect(identical(s.state, container.read(gymStateProvider)), isTrue);
    expect(s.visible, isTrue);
    expect(s.inForeground, isTrue);
    expect(s.resumed, isTrue);
    expect(s.restLabel, 'Pause');
    expect(s.locale.languageCode, 'en');

    stepLifecycle([AppLifecycleState.inactive]);
    final t = surface.snapshots.last;
    expect(t.inForeground, isTrue);
    expect(t.resumed, isFalse);
  });

  // Order note: H2's text calls _freya.onState directly after _restActivity.update(...), but #1409 sends its
  // channel message from an async queue, so at runtime the surfaces see the state BEFORE the 'sync' message goes
  // out. The source-text order is the contract (LA G-REQ-1); the runtime order is pinned separately below.
  test('H2: onState directly follows the #1409 update in the patched source', () {
    final src = File(
      'lib/features/routines/notifications/workout_notification_controller.dart',
    ).readAsStringSync();
    final update = src.indexOf('    _restActivity.update(');
    final onState = src.indexOf('    _freya.onState(');
    expect(update, greaterThan(0));
    expect(onState, greaterThan(update));
    expect(src.substring(update, onState).split('\n').length, 6);
  });

  test('H2: the #1409 channel message is sent after onState (async queue)', () async {
    final surface = RecordingSurface(log: log);
    debugFreyaModules = [RecordingModule('la', surface: surface)];
    start();
    await startRestInBackground();
    expect(log, containsAllInOrder(['surface:onState', 'rest:sync']));
  });

  test('H2: no surface owns the rest activity → #1409 unchanged', () async {
    debugFreyaModules = [RecordingModule('la', surface: RecordingSurface())];
    start();
    await startRestInBackground();
    expect(log, contains('rest:sync'));
  });

  test('H2: a surface owning the rest activity neutralises #1409', () async {
    debugFreyaModules = [RecordingModule('la', surface: RecordingSurface(owns: true))];
    start();
    await startRestInBackground();
    expect(log, isNot(contains('rest:sync')));
  });

  test('H2: handleAction flushes the surfaces before actionHandled', () async {
    final gate = Completer<void>();
    debugFreyaModules = [
      RecordingModule('la', surface: RecordingSurface(flushImpl: () => gate.future)),
    ];
    start();
    final done = controller.handleAction(null, null);
    await pumpEventQueue();
    expect(service.log, ['showNotLogged']);
    gate.complete();
    await done;
    expect(service.log, ['showNotLogged', 'actionHandled']);
  });

  test(
    'H2: a never-completing surface flush still reaches actionHandled',
    () async {
      debugFreyaModules = [
        RecordingModule('la', surface: RecordingSurface(flushImpl: () => Completer<void>().future)),
      ];
      start();
      await controller.handleAction(
        null,
        null,
      ); // returns once freyaSurfaceFlushTimeout (3 s) has passed
      expect(service.log, ['showNotLogged', 'actionHandled']);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('H2: features off = zero surfaces', () async {
    // Since build 08 the roster's LiveActivityModule creates a surface, so "off" is pinned explicitly.
    debugFreyaModules = [];
    start();
    await startRestInBackground();
    final built = FreyaWorkoutSurfaces.debugLastCreated;
    expect(built, isNotNull);
    expect(built!.length, 0);
    expect(log, contains('rest:sync'));
  });

  test(
    "step 5 (watch patch): while the phone follows the watch's workout, its own gym state shows nowhere",
    () async {
      final surface = RecordingSurface();
      debugFreyaModules = [RecordingModule('la', surface: surface)];
      start();
      await startRestInBackground();
      expect(service.log, containsAll(['scheduleRestAlarm', 'showControls']), reason: 'as before');
      expect(log, contains('rest:sync'));
      service.log.clear();
      log.clear();
      container.read(freyaGymQuietProvider.notifier).set(true);
      await pumpEventQueue();
      expect(
        surface.snapshots.last.visible,
        isFalse,
        reason: 'the switch alone updates the controller',
      );
      expect(
        service.log,
        isEmpty,
        reason: 'no notification: its log action would write a phone set',
      );
      expect(log, ['rest:end'], reason: 'the rest Live Activity ends');
      container.read(freyaGymQuietProvider.notifier).set(false);
      await pumpEventQueue();
      expect(surface.snapshots.last.visible, isTrue);
      expect(service.log, contains('showControls'));
    },
  );
}
