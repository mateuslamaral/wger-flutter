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

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/widgets/sync_status_dialog.dart';
import 'package:wger/database/powersync/powersync.dart'
    show pendingUploadCountProvider, syncStatus, syncWatchdogProvider;
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/powersync/sync_watchdog.dart';

import '../../helpers/pump_app.dart';
import '../../helpers/sync_status.dart';
import 'helpers.dart';

class _Gate extends Notifier<FreyaAuthGate> {
  @override
  FreyaAuthGate build() => FreyaAuthGate.pending;

  void set(FreyaAuthGate g) => state = g;
}

final _gateProvider = NotifierProvider<_Gate, FreyaAuthGate>(_Gate.new);

class _Counter extends Notifier<int> {
  @override
  int build() => 0;

  void inc() => state++;
}

final _counterProvider = NotifierProvider<_Counter, int>(_Counter.new);

class _StubRoutines extends RoutinesRiverpod {
  _StubRoutines(this._routines, {this.stream, this.full});

  final List<Routine> _routines;

  /// Replaces the one-shot list (errors, a list that arrives later).
  final Stream<RoutinesState>? stream;

  /// What fetchAndSetRoutineFull returns (the hydrated routine).
  final Routine Function(int id)? full;
  final fullFetches = <int>[];

  @override
  Stream<RoutinesState> build() => stream ?? Stream.value(RoutinesState(routines: _routines));

  @override
  Future<Routine> fetchAndSetRoutineFull(int routineId) async {
    fullFetches.add(routineId);
    final f = full;
    if (f == null) {
      throw StateError('no full fetch in this test');
    }
    return f(routineId);
  }
}

ProviderContainer _runtimeContainer({FreyaRouterSources sources = const FreyaRouterSources()}) =>
    ProviderContainer.test(
      overrides: [
        freyaRouterSourcesProvider.overrideWithValue(sources),
        freyaAuthGateProvider.overrideWith((ref) => ref.watch(_gateProvider)),
        freyaNavigatorProvider.overrideWithValue(NavigatorState.new),
      ],
    );

final _refProvider = Provider<Ref>((ref) => ref);

/// Listened, as MainApp's ref.watch keeps it (Riverpod 3 pauses providers nobody listens to).
FreyaRuntime _watch(ProviderContainer c) => c.listen(freyaProvider, (_, _) {}).read();

void main() {
  setUp(debugResetFreyaRouterProcessState);
  tearDown(() {
    debugFreyaModules = null;
    debugResetFreyaRouterProcessState();
  });

  test('freyaProvider starts the router with the overridden sources', () async {
    final weights = <FreyaTarget>[];
    debugFreyaModules = [
      RecordingModule('a', routes: {'weight': (r, n, t) => weights.add(t)}),
    ];
    final c = _runtimeContainer(
      sources: FreyaRouterSources(initialLink: () async => Uri.parse('wger://freya/weight')),
    );
    _watch(c);
    await pumpEventQueue();
    expect(weights, isEmpty);
    c.read(_gateProvider.notifier).set(FreyaAuthGate.open);
    await pumpEventQueue();
    expect(weights, [const FreyaWeightTarget()]);
  });

  test('default handlers cover every kind', () {
    expect(freyaDefaultRouteHandlers().keys.toSet(), {
      'routine',
      'gym',
      'weight',
      'week',
      'sync',
      'settings',
      'settings/reminders',
      'home',
    });
  });

  group('default handlers in an app', () {
    late List<RouteSettings> pushed;
    late GlobalKey<NavigatorState> navKey;
    final today = DateTime.now();
    final routine = Routine(
      id: 3,
      name: 'R',
      isHydrated: true,
      dayData: [
        DayData(
          iteration: 2,
          date: today,
          day: Day(id: 7, routineId: 3, name: 'D'),
        ),
      ],
      dayDataGym: [
        DayData(
          iteration: 2,
          date: today,
          day: Day(id: 7, routineId: 3, name: 'D'),
        ),
      ],
    );

    /// Lets the handler's routine lookup (a stream future) finish, then settles the navigation.
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    Future<ProviderContainer> pumpHost(
      WidgetTester tester, {
      List<Override> extra = const [],
      _StubRoutines Function()? routines,
    }) async {
      pushed = [];
      navKey = GlobalKey<NavigatorState>();
      final c = ProviderContainer.test(
        overrides: [
          routinesRiverpodProvider.overrideWith(routines ?? () => _StubRoutines([routine])),
          freyaAuthGateProvider.overrideWith((ref) => ref.watch(_gateProvider)),
          ...extra,
        ],
      );
      c.read(_gateProvider.notifier).set(FreyaAuthGate.open);
      Widget recorder(BuildContext ctx) {
        pushed.add(ModalRoute.of(ctx)!.settings);
        return const SizedBox();
      }

      await tester.pumpWidget(
        testApp(
          const Scaffold(body: Text('home')),
          container: c,
          navigatorKey: navKey,
          routes: {
            GymModeScreen.routeName: recorder,
            RoutineScreen.routeName: recorder,
          },
        ),
      );
      return c;
    }

    testWidgets('default gym handler pushes what the resolver decides', (tester) async {
      final c = await pumpHost(tester);
      final ref = c.listen(_refProvider, (_, _) {}).read();
      freyaDefaultRouteHandlers()['gym']!(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      await settle(tester);
      expect(pushed.single.name, GymModeScreen.routeName);
      final args = pushed.single.arguments! as GymModeArguments;
      expect([args.routineId, args.dayId, args.iteration], [3, 7, 2]);

      navKey.currentState!.popUntil((r) => r.isFirst);
      await settle(tester);
      pushed.clear();
      c.read(gymModeVisibleProvider.notifier).set(true);
      freyaDefaultRouteHandlers()['gym']!(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      await settle(tester);
      expect(pushed, isEmpty);
    });

    testWidgets('default routine handler: known → RoutineScreen, unknown → home', (tester) async {
      final c = await pumpHost(tester);
      final ref = c.listen(_refProvider, (_, _) {}).read();
      freyaDefaultRouteHandlers()['routine']!(
        ref,
        navKey.currentState!,
        const FreyaRoutineTarget(3),
      );
      await settle(tester);
      expect(pushed.single.name, RoutineScreen.routeName);
      expect(pushed.single.arguments, 3);
      freyaDefaultRouteHandlers()['routine']!(
        ref,
        navKey.currentState!,
        const FreyaRoutineTarget(99),
      );
      await settle(tester);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('gym link hydrates an unhydrated routine before deciding', (tester) async {
      final bare = Routine(id: 3, name: 'R'); // list entry: no plan structure yet
      late _StubRoutines stub;
      final c = await pumpHost(
        tester,
        routines: () => stub = _StubRoutines([bare], full: (_) => routine),
      );
      final ref = c.listen(_refProvider, (_, _) {}).read();
      freyaDefaultRouteHandlers()['gym']!(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      await settle(tester);
      expect(stub.fullFetches, [3]);
      expect(pushed.single.name, GymModeScreen.routeName);
    });

    testWidgets('gym link: hydration failure decides with the cached routine', (tester) async {
      final bare = Routine(id: 3, name: 'R');
      final c = await pumpHost(tester, routines: () => _StubRoutines([bare]));
      final ref = c.listen(_refProvider, (_, _) {}).read();
      freyaDefaultRouteHandlers()['gym']!(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      await settle(tester);
      expect(pushed.single.name, RoutineScreen.routeName);
    });

    testWidgets('routines error → home (routine and gym)', (tester) async {
      final c = await pumpHost(
        tester,
        routines: () => _StubRoutines([], stream: Stream.error(StateError('offline'))),
      );
      final ref = c.listen(_refProvider, (_, _) {}).read();
      for (final t in const [FreyaRoutineTarget(3), FreyaGymTarget(3, 7)]) {
        unawaited(navKey.currentState!.pushNamed(RoutineScreen.routeName, arguments: 1));
        await settle(tester);
        expect(find.text('home'), findsNothing);
        freyaDefaultRouteHandlers()[t.kind]!(ref, navKey.currentState!, t);
        await settle(tester);
        expect(find.text('home'), findsOneWidget, reason: t.kind);
      }
    });

    testWidgets('logout while the routines load: nothing opens', (tester) async {
      final list = StreamController<RoutinesState>();
      addTearDown(list.close);
      final c = await pumpHost(tester, routines: () => _StubRoutines([], stream: list.stream));
      final ref = c.listen(_refProvider, (_, _) {}).read();
      freyaDefaultRouteHandlers()['routine']!(
        ref,
        navKey.currentState!,
        const FreyaRoutineTarget(3),
      );
      freyaDefaultRouteHandlers()['gym']!(ref, navKey.currentState!, const FreyaGymTarget(3, 7));
      await settle(tester);
      c.read(_gateProvider.notifier).set(FreyaAuthGate.closed);
      list.add(RoutinesState(routines: [routine]));
      await settle(tester);
      expect(pushed, isEmpty);
    });

    testWidgets('sync opens the upstream dialog', (tester) async {
      final watchdog = SyncStreamWatchdog();
      final c = await pumpHost(
        tester,
        extra: [
          syncStatus.overrideWithValue(buildSyncStatus(connected: true)),
          networkStatusProvider.overrideWithValue(true),
          syncWatchdogProvider.overrideWithValue(watchdog),
          pendingUploadCountProvider.overrideWith((ref) => const Stream.empty()),
        ],
      );
      freyaDefaultRouteHandlers()['sync']!(
        c.listen(_refProvider, (_, _) {}).read(),
        navKey.currentState!,
        const FreyaSyncTarget(),
      );
      await settle(tester);
      expect(find.byType(SyncStatusDialog), findsOneWidget);
    });
  });

  test('RT1 enabled modules start, disabled ones get the janitor', () async {
    final a = RecordingModule('a');
    final b = RecordingModule('b', enabled: false);
    debugFreyaModules = [a, b];
    _watch(_runtimeContainer());
    await pumpEventQueue();
    expect(a.calls, ['registerRoutes', 'start']);
    expect(b.calls, ['janitor']);
  });

  test('RT2 start and janitor errors are contained', () async {
    final a = RecordingModule('a', onStart: (_) => throw StateError('start'));
    final b = RecordingModule(
      'b',
      enabled: false,
      janitorError: MissingPluginException('stripped'),
    );
    debugFreyaModules = [a, b];
    final c = _runtimeContainer();
    final runtime = _watch(c);
    await pumpEventQueue();
    expect(b.calls, ['janitor']);
    c.read(_gateProvider.notifier).set(FreyaAuthGate.open);
    runtime.router.handleUri(Uri.parse('wger://freya/week'));
  });

  test('RT3 module routes override defaults', () async {
    final weeks = <FreyaTarget>[];
    debugFreyaModules = [
      RecordingModule('a', routes: {'week': (r, n, t) => weeks.add(t)}),
    ];
    final c = _runtimeContainer();
    final runtime = _watch(c);
    c.read(_gateProvider.notifier).set(FreyaAuthGate.open);
    await pumpEventQueue();
    runtime.router.handleUri(Uri.parse('wger://freya/week'));
    expect(weeks, [const FreyaWeekTarget()]);
  });

  test('RT4 freyaProvider is not rebuilt by a module', () async {
    var starts = 0;
    debugFreyaModules = [
      RecordingModule(
        'a',
        onStart: (ref) {
          starts++;
          ref.listen(_counterProvider, (_, _) {});
        },
      ),
    ];
    final c = _runtimeContainer();
    final runtime = _watch(c);
    for (var i = 0; i < 3; i++) {
      c.read(_counterProvider.notifier).inc();
      await pumpEventQueue();
    }
    expect(starts, 1);
    expect(identical(c.read(freyaProvider), runtime), isTrue);
  });

  test('RT5 modules.dart lists each landed feature once, unconditionally', () {
    // Reminders landed in build 07 (freya-reminders-PLAN.md §4.2), live_activity in build 08, widget in build 09,
    // passkeys and app_lock in build 10 (freya-login-passkey-PLAN.md), watch in build 11 (freya-watch-complications-PLAN.md),
    // gym_ui (direction A gym pages + theme) in the gym build of 2026-12-29 (freya-direction-A-PLAN.md).
    expect(freyaModules.map((m) => m.name), [
      'reminders',
      'live_activity',
      'widget',
      'passkeys',
      'app_lock',
      'watch',
      'gym_ui',
    ]);
    for (final m in freyaModules) {
      expect(m.enabled, FreyaFeatures.byName[m.name], reason: m.name);
    }
    expect(runningFreyaModules.map((m) => m.name), [
      for (final m in freyaModules)
        if (FreyaFeatures.byName[m.name]!) m.name,
    ]);
  });

  test('S1 training weekdays null while nobody sets them', () {
    final c = _runtimeContainer();
    _watch(c);
    expect(c.read(freyaTrainingWeekdaysProvider), isNull);
  });
}
