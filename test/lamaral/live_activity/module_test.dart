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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §12.2b (M1–M6)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/live_activity/live_activity.dart';

import '../../helpers/pump_app.dart';

final _refProvider = Provider<Ref>((ref) => ref);

class _StubRoutines extends RoutinesRiverpod {
  _StubRoutines(this._routines);

  final List<Routine> _routines;

  @override
  Stream<RoutinesState> build() => Stream.value(RoutinesState(routines: _routines));
}

class _Gate extends Notifier<FreyaAuthGate> {
  @override
  FreyaAuthGate build() => FreyaAuthGate.open;
}

/// Records which kinds a module registers.
class _RecordingRouter extends FreyaRouter {
  _RecordingRouter(Ref ref)
    : super(ref: ref, navigator: () => null, handlers: {'home': (_, _, _) {}});

  final kinds = <String>[];
  final handlers = <String, FreyaRouteHandler>{};

  @override
  void register(String kind, FreyaRouteHandler handler) {
    kinds.add(kind);
    handlers[kind] = handler;
    super.register(kind, handler);
  }
}

void main() {
  tearDown(() => debugFreyaModules = null);

  test('M1 module surface', () {
    final c = ProviderContainer.test();
    final ref = c.read(_refProvider);
    const m = LiveActivityModule();
    expect(m.createWorkoutSurface(ref), isA<FreyaWorkoutActivity>());
    expect(m.name, 'live_activity');
    expect(m.enabled, FreyaFeatures.liveActivity);
  });

  test("M2 module routes: none, G's gym handler opens the activity's link (review fix 9)", () {
    final c = ProviderContainer.test();
    final router = _RecordingRouter(c.read(_refProvider));
    const LiveActivityModule().registerRoutes(router);
    expect(router.kinds, isEmpty);
    expect(freyaDefaultRouteHandlers().keys, contains('gym'));
  });

  test(
    'M3 lockScreenTexts: none (contract v3 convention 5; dynamic content is policed by caps + sentinel)',
    () {
      expect(const LiveActivityModule().lockScreenTexts, isEmpty);
      debugFreyaModules = [const LiveActivityModule()];
      // the activity never widens the reminder allow-list
      expect(lockScreenPolicy.reminderTextAllowed('até a falha'), isFalse);
    },
  );

  test('M4 roster line: listed once, unconditionally (contract v3 convention 2)', () {
    expect(freyaModules.whereType<LiveActivityModule>().length, 1);
    expect(
      runningFreyaModules.whereType<LiveActivityModule>().length,
      FreyaFeatures.liveActivity ? 1 : 0,
    );
  });

  /// The activity's widgetURL goes to G's default `gym` handler (no LA override since review fix 9).
  final gymHandler = freyaDefaultRouteHandlers()['gym']!;

  group("the activity's link through G's gym handler, in an app", () {
    late List<RouteSettings> pushed;
    late GlobalKey<NavigatorState> navKey;
    final today = DateTime.now();
    final day = Day(id: 7, routineId: 3, name: 'D');
    final routine = Routine(
      id: 3,
      name: 'R',
      isHydrated: true,
      dayData: [DayData(iteration: 2, date: today, day: day)],
      dayDataGym: [DayData(iteration: 2, date: today, day: day)],
    );

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    Future<ProviderContainer> pumpHost(WidgetTester tester) async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      pushed = [];
      navKey = GlobalKey<NavigatorState>();
      final c = ProviderContainer.test(
        overrides: [
          routinesRiverpodProvider.overrideWith(() => _StubRoutines([routine])),
          freyaAuthGateProvider.overrideWith((ref) => ref.watch(_gateProvider)),
        ],
      );
      Widget recorder(BuildContext ctx) {
        pushed.add(ModalRoute.of(ctx)!.settings);
        return const SizedBox();
      }

      await tester.pumpWidget(
        testApp(
          const Scaffold(body: Text('home')),
          container: c,
          navigatorKey: navKey,
          routes: {GymModeScreen.routeName: recorder, RoutineScreen.routeName: recorder},
        ),
      );
      return c;
    }

    testWidgets('M5 no-op when gym mode shows that routine/day/iteration', (tester) async {
      final c = await pumpHost(tester);
      final ref = c.listen(_refProvider, (_, _) {}).read();
      c.read(gymStateProvider.notifier).initData(routine, 7, 2);
      c.read(gymModeVisibleProvider.notifier).set(true);
      gymHandler(ref, navKey.currentState!, const FreyaGymTarget(3, 7, 2));
      gymHandler(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      // another session while gym mode is on screen: also a no-op (the tap only brings Freya to the front)
      gymHandler(ref, navKey.currentState!, const FreyaGymTarget(3, 7, 9));
      await settle(tester);
      expect(pushed, isEmpty);
    });

    testWidgets("M6 otherwise G's resolver opens gym mode", (tester) async {
      final c = await pumpHost(tester);
      final ref = c.listen(_refProvider, (_, _) {}).read();
      gymHandler(ref, navKey.currentState!, const FreyaGymTarget(3, 7, 2));
      await settle(tester);
      expect(pushed.single.name, GymModeScreen.routeName);
      final args = pushed.single.arguments! as GymModeArguments;
      expect([args.routineId, args.dayId, args.iteration], [3, 7, 2]);

      navKey.currentState!.popUntil((r) => r.isFirst);
      await settle(tester);
      pushed.clear();
      // unknown routine → home (nothing pushed)
      gymHandler(ref, navKey.currentState!, const FreyaGymTarget(99, 7, 2));
      await settle(tester);
      expect(pushed, isEmpty);
      expect(c.read(gymModeVisibleProvider), isFalse);
    });
  });
}

final _gateProvider = NotifierProvider<_Gate, FreyaAuthGate>(_Gate.new);
