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

// Hook H5 on the patched tree: initialize(...) also registers freyaNotificationTap for foreground taps.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show NavigatorState;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/lamaral/lamaral.dart';

final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  late List<MethodCall> calls;
  late List<FreyaTarget> routed;

  const labels = WorkoutNotificationLabels(
    logSet: 'Log set',
    skipRest: 'Skip rest',
    extendRest: '+30 s',
    controlsChannel: 'Workout',
    alarmChannel: 'Rest alarm',
    notLoggedTitle: 'Set not logged',
    notLoggedBody: 'Open gym mode',
  );

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    FlutterLocalNotificationsPlatform.instance = IOSFlutterLocalNotificationsPlugin();
    calls = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'initialize' ? true : null;
    });
    debugResetFreyaRouterProcessState();
    routed = [];
    final container = ProviderContainer.test();
    final ref = container.listen(_refProvider, (_, _) {}).read();
    void rec(Ref r, NavigatorState n, FreyaTarget t) => routed.add(t);
    final router = FreyaRouter(
      ref: ref,
      navigator: NavigatorState.new,
      handlers: {'home': rec, 'weight': rec},
    )..setAuth(FreyaAuthGate.open);
    await router.start();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugResetFreyaRouterProcessState();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> platformSends(Map<String, Object?> response) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('didReceiveNotificationResponse', response)),
      (_) {},
    );
  }

  Map<String, Object?> tap(String? payload) => {
    'notificationResponseType': NotificationResponseType.selectedNotification.index,
    'notificationId': 1,
    'actionId': null,
    'input': null,
    'payload': payload,
  };

  test('H5: initialize still registers the background handler', () async {
    await LocalWorkoutNotificationService().initialize(labels);
    final init = calls.singleWhere((c) => c.method == 'initialize').arguments as Map;
    expect(init['dispatcher_handle'], isNotNull);
    expect(init['callback_handle'], isNotNull);
  });

  test('H5: a tapped freya notification reaches the router', () async {
    await LocalWorkoutNotificationService().initialize(labels);
    await platformSends(tap('freya:v1:weight'));
    expect(routed, [const FreyaWeightTarget()]);
  });

  test('H5: an upstream workout payload is ignored', () async {
    await LocalWorkoutNotificationService().initialize(labels);
    final upstream = WorkoutNotificationPayload(
      routineId: 1,
      dayId: 1,
      iteration: 1,
      workoutStart: DateTime.utc(2025, 3, 29, 14, 33),
    ).encode();
    await platformSends(tap(upstream));
    expect(routed, isEmpty);
  });
}
