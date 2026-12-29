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

// Freya app lock S5 (health runbooks/freya-login-passkey-PLAN.md §8.2, §10.1 D-L1..D-L6).

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/lamaral/app_lock/channel.dart';
import 'package:wger/lamaral/app_lock/controller.dart';
import 'package:wger/lamaral/app_lock/module.dart';
import 'package:wger/lamaral/app_lock/rules.dart';
import 'package:wger/lamaral/app_lock/widgets.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/shell.dart';

import '../../helpers/fake_auth_notifier.dart';

/// The Swift FreyaLockCover + plugin, in Dart: enough to see what Dart sends and when.
class FakeNative {
  FakeNative({this.enabled = false}) : covered = enabled;

  bool enabled;
  bool covered;
  int seq = 1;
  int t = 0;
  int coveredAt = 0;
  int? lastAuthAt;
  int? backgroundMs;
  String authAnswer = 'ok';
  final calls = <MethodCall>[];

  int get authCount => calls.where((c) => c.method == 'authenticate').length;

  List<MethodCall> get lowers => calls
      .where((c) => c.method == 'setCovered' && (c.arguments as Map)['covered'] == false)
      .toList();

  /// willDeactivate + background for [ms].
  void background(int ms) {
    if (enabled && !covered) {
      covered = true;
      seq++;
      coveredAt = ++t;
    }
    backgroundMs = ms;
  }

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel(freyaAppLockChannelName),
      (call) async {
        calls.add(call);
        final a = (call.arguments as Map?) ?? const {};
        switch (call.method) {
          case 'canEvaluate':
            return {'available': true};
          case 'authenticate':
            if (authAnswer != 'ok') {
              throw PlatformException(code: authAnswer);
            }
            lastAuthAt = ++t;
            return true;
          case 'getState':
            return {
              'covered': covered,
              'seq': seq,
              'enabled': enabled,
              'backgroundForMs': backgroundMs,
            };
          case 'setEnabled':
            enabled = a['enabled'] == true;
            return null;
          case 'setCovered':
            if (a['covered'] == true) {
              if (!covered) {
                covered = true;
                seq++;
                coveredAt = ++t;
              }
              return true;
            }
            if (!covered) {
              return true;
            }
            if (a['seq'] != seq) {
              return false;
            }
            if (a['mode'] == 'unlocked' && (lastAuthAt == null || lastAuthAt! < coveredAt)) {
              return false;
            }
            covered = false;
            backgroundMs = null;
            return true;
        }
        return null;
      },
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(freyaAppLockChannelName),
            null,
          ),
    );
  }
}

class MemoryLockStore extends FreyaAppLockStore {
  MemoryLockStore(this.value);

  bool value;
  int writes = 0;
  int reads = 0;

  /// When set, read() waits for it (a slow first read at cold start).
  Completer<void>? gate;

  @override
  Future<bool> read() async {
    reads++;
    await gate?.future;
    return value;
  }

  @override
  Future<void> write(bool on) async {
    writes++;
    value = on;
  }
}

const _loggedIn = AuthState(status: AuthStatus.loggedIn, serverUrl: 'https://health.lamaral.org');
const _loggedOut = AuthState(status: AuthStatus.loggedOut);

Future<void> _drain() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeNative native;
  late MemoryLockStore store;

  ProviderContainer container({AuthState auth = _loggedIn}) {
    final c = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => FakeAuthNotifier(auth)),
        freyaAppLockStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    c.listen(freyaAppLockControllerProvider, (_, _) {});
    return c;
  }

  Future<FreyaAppLockController> started(ProviderContainer c) async {
    final ctl = c.read(freyaAppLockControllerProvider.notifier);
    await ctl.start();
    await _drain();
    return ctl;
  }

  group('D-L1 rules', () {
    final now = DateTime(2026, 12, 15, 10);
    bool due({
      bool enabled = true,
      bool loggedIn = true,
      bool cold = false,
      Duration? bg,
      bool gym = false,
      DateTime? last,
    }) => freyaLockDue(
      enabled: enabled,
      loggedIn: loggedIn,
      coldStart: cold,
      background: bg,
      now: now,
      gymVisible: gym,
      lastGymActivity: last,
    );

    test('5 min in the background', () {
      expect(due(bg: const Duration(minutes: 4, seconds: 59)), isFalse);
      expect(due(bg: const Duration(minutes: 5)), isTrue);
      expect(due(), isFalse, reason: 'no background (Control Center) never locks');
    });

    test('cold start always locks; lock off or logged out never', () {
      expect(due(cold: true), isTrue);
      expect(due(cold: true, gym: true, last: now), isTrue);
      expect(due(cold: true, enabled: false), isFalse);
      expect(due(cold: true, loggedIn: false), isFalse);
      expect(due(bg: const Duration(hours: 9), enabled: false), isFalse);
      expect(due(bg: const Duration(hours: 9), loggedIn: false), isFalse);
    });

    test('C10c gym pause: paused while gym mode is visible and the last set < 2 h old', () {
      const bg = Duration(minutes: 40);
      expect(due(bg: bg, gym: true, last: now.subtract(const Duration(minutes: 30))), isFalse);
      expect(
        due(bg: bg, gym: true, last: now.subtract(const Duration(hours: 1, minutes: 59))),
        isFalse,
      );
      expect(
        due(bg: bg, gym: true, last: now.subtract(const Duration(hours: 2))),
        isTrue,
        reason: 'expired',
      );
      expect(
        due(bg: bg, gym: false, last: now),
        isTrue,
        reason: 'gym mode closed',
      );
      expect(due(bg: bg, gym: true), isTrue, reason: 'no activity known');
    });

    test('background time = max(native monotonic, Dart wall clock)', () {
      final paused = now.subtract(const Duration(minutes: 2));
      expect(
        freyaBackgroundFor(native: const Duration(minutes: 7), pausedAt: paused, now: now),
        const Duration(minutes: 7),
      );
      expect(
        freyaBackgroundFor(native: const Duration(minutes: 1), pausedAt: paused, now: now),
        const Duration(minutes: 2),
      );
      expect(freyaBackgroundFor(now: now), isNull);
      expect(
        freyaBackgroundFor(pausedAt: now.add(const Duration(hours: 1)), now: now),
        isNull,
        reason: 'a wall clock moved back is ignored',
      );
    });
  });

  group('controller', () {
    setUp(() {
      store = MemoryLockStore(false);
    });

    test(
      'D-L5: lock off → the cover is lowered only after the setting was read (notRequired)',
      () async {
        native = FakeNative()..install();
        native.covered = true; // say a cover is up anyway
        final c = container();
        await started(c);
        expect(store.reads, 1);
        final lower = native.lowers.single;
        expect((lower.arguments as Map)['mode'], 'notRequired');
        expect(
          native.calls.indexWhere((x) => x.method == 'setEnabled'),
          lessThan(native.calls.indexOf(lower)),
        );
        expect(native.covered, isFalse);
        expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
        expect(native.authCount, 0);
      },
    );

    test(
      'D-L5: lock on, cold start → locked; lowered only after a successful authentication',
      () async {
        store.value = true;
        native = FakeNative(enabled: true)..install();
        final c = container();
        final ctl = await started(c);
        expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
        expect(native.lowers, isEmpty);
        expect(native.authCount, 0, reason: 'the prompt waits for AppLifecycleState.resumed');
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(native.authCount, 1);
        expect((native.lowers.single.arguments as Map)['mode'], 'unlocked');
        expect(native.covered, isFalse);
        expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
      },
    );

    test(
      'a cancel keeps the lock and does not re-prompt on inactive → resumed (no loop)',
      () async {
        store.value = true;
        native = FakeNative(enabled: true)..install();
        native.authAnswer = 'CANCELED';
        final c = container();
        final ctl = await started(c);
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        ctl
          ..debugLifecycle(AppLifecycleState.inactive)
          ..debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(native.authCount, 1);
        expect(native.covered, isTrue);
        expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
        // the overlay's button prompts again
        native.authAnswer = 'ok';
        await ctl.unlock();
        expect(native.covered, isFalse);
        expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
      },
    );

    test(
      'review fix 1: NOT_AVAILABLE (and FAILED) stay locked; only no-passcode unlocks without auth',
      () async {
        store.value = true;
        native = FakeNative(enabled: true)..install();
        native.authAnswer = 'NOT_AVAILABLE';
        final c = container();
        final ctl = await started(c);
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(native.authCount, 1);
        expect(native.covered, isTrue);
        expect(native.lowers, isEmpty);
        expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
        native.authAnswer = 'FAILED';
        await ctl.unlock();
        expect(native.covered, isTrue);
        expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
      },
    );

    test('review fix 3: a resume before the setting is read never lowers the cover', () async {
      store
        ..value = true
        ..gate = Completer<void>();
      native = FakeNative(enabled: true)..install();
      final c = container();
      final ctl = c.read(freyaAppLockControllerProvider.notifier);
      final starting = ctl.start();
      await _drain();
      ctl.debugLifecycle(AppLifecycleState.resumed); // before start() has read the setting
      await _drain();
      expect(native.lowers, isEmpty);
      expect(native.covered, isTrue);
      expect(native.authCount, 0);
      store.gate!.complete();
      await starting;
      await _drain();
      expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
      expect(native.lowers, isEmpty, reason: 'still locked: only an authentication lowers it');
    });

    test('no passcode set → never trapped', () async {
      store.value = true;
      native = FakeNative(enabled: true)..install();
      native.authAnswer = 'PASSCODE_NOT_SET';
      final c = container();
      final ctl = await started(c);
      ctl.debugLifecycle(AppLifecycleState.resumed);
      await _drain();
      expect(native.covered, isFalse);
      expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
    });

    test(
      'D-L1: resume after 6 min locks and prompts; after 1 min it only lowers the snapshot cover',
      () async {
        store.value = true;
        native = FakeNative(enabled: true)..install();
        final c = container();
        final ctl = await started(c);
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(native.covered, isFalse);

        await withClock(Clock.fixed(DateTime.now()), () async {
          ctl.debugLifecycle(AppLifecycleState.paused);
          native.background(60 * 1000);
          ctl.debugLifecycle(AppLifecycleState.resumed);
          await _drain();
        });
        expect(native.authCount, 1, reason: 'short absence: no prompt');
        expect(native.covered, isFalse);
        expect((native.lowers.last.arguments as Map)['mode'], 'notRequired');

        ctl.debugLifecycle(AppLifecycleState.paused);
        native.background(6 * 60 * 1000);
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(native.authCount, 2);
        expect(native.covered, isFalse);
        expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
      },
    );

    test('D-L1 + C10c: the gym pause holds the lock while a set is recent', () async {
      store.value = true;
      native = FakeNative(enabled: true)..install();
      final c = container();
      final ctl = await started(c);
      ctl.debugLifecycle(AppLifecycleState.resumed);
      await _drain();
      c
          .read(freyaGymActivityProvider.notifier)
          .report(
            visible: true,
            activity: DateTime.now().subtract(const Duration(minutes: 20)),
          );
      ctl.debugLifecycle(AppLifecycleState.paused);
      native.background(30 * 60 * 1000);
      ctl.debugLifecycle(AppLifecycleState.resumed);
      await _drain();
      expect(native.authCount, 1);
      expect(native.covered, isFalse);
    });

    test('D-L3: logged out → no lock, even on a cold start with the lock on', () async {
      store.value = true;
      native = FakeNative(enabled: true)..install();
      final c = container(auth: _loggedOut);
      final ctl = await started(c);
      ctl.debugLifecycle(AppLifecycleState.resumed);
      await _drain();
      expect(native.authCount, 0);
      expect(native.covered, isFalse);
      expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
    });

    test('D-L3: turning the lock on and off each need one successful authentication', () async {
      native = FakeNative()..install();
      final c = container();
      final ctl = await started(c);
      native.authAnswer = 'CANCELED';
      expect(await ctl.setEnabledByUser(true, reason: 'r'), isFalse);
      expect(store.writes, 0);
      expect(native.enabled, isFalse);
      native.authAnswer = 'ok';
      expect(await ctl.setEnabledByUser(true, reason: 'r'), isTrue);
      expect(store.value, isTrue);
      expect(native.enabled, isTrue);
      native.authAnswer = 'FAILED';
      expect(await ctl.setEnabledByUser(false, reason: 'r'), isFalse);
      expect(store.value, isTrue);
      native.authAnswer = 'ok';
      native.background(0); // the prompt's willDeactivate raised the cover
      expect(await ctl.setEnabledByUser(false, reason: 'r'), isTrue);
      expect(store.value, isFalse);
      expect(native.enabled, isFalse);
      expect(native.covered, isFalse);
      expect(native.authCount, 4);
    });

    test("a native unlock (the cover's own button) clears the Dart lock", () async {
      store.value = true;
      native = FakeNative(enabled: true)..install();
      final c = container();
      await started(c);
      expect(c.read(freyaAppLockControllerProvider).locked, isTrue);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        freyaAppLockChannelName,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('unlocked')),
        (_) {},
      );
      expect(c.read(freyaAppLockControllerProvider).locked, isFalse);
    });

    test(
      'D-L2: freyaAuthGateProvider is pending while locked, open after the unlock',
      () async {
        store.value = true;
        native = FakeNative(enabled: true)..install();
        final c = container();
        c.listen(freyaAuthGateProvider, (_, _) {});
        final ctl = await started(c);
        expect(c.read(freyaUiLockedProvider), isTrue);
        expect(c.read(freyaAuthGateProvider), FreyaAuthGate.pending);
        ctl.debugLifecycle(AppLifecycleState.resumed);
        await _drain();
        expect(c.read(freyaAuthGateProvider), FreyaAuthGate.open);
      },
      skip: !FreyaFeatures.appLock,
    );

    test('gym activity only moves forward; visibility follows gym mode', () {
      final c = container();
      final g = c.read(freyaGymActivityProvider.notifier);
      final t0 = DateTime(2026, 12, 15, 9);
      g.report(visible: true, activity: t0);
      g.report(visible: true, activity: t0.subtract(const Duration(hours: 1)));
      expect(c.read(freyaGymActivityProvider), (visible: true, last: t0));
      g.report(visible: false);
      expect(c.read(freyaGymActivityProvider), (visible: false, last: t0));
    });
  });

  group('D-L4 shell', () {
    testWidgets(
      'locked → the app is offstage and excluded from semantics; the overlay shows Desbloquear',
      (
        tester,
      ) async {
        store = MemoryLockStore(true);
        native = FakeNative(enabled: true)..install();
        debugFreyaModules = [const AppLockModule()];
        addTearDown(() => debugFreyaModules = null);
        final c = ProviderContainer(
          overrides: [
            authProvider.overrideWith(() => FakeAuthNotifier(_loggedIn)),
            freyaAppLockStoreProvider.overrideWithValue(store),
            freyaUiLockedProvider.overrideWith(
              (ref) => ref.watch(freyaAppLockControllerProvider.select((s) => s.locked)),
            ),
          ],
        );
        addTearDown(c.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              locale: const Locale('pt', 'BR'),
              supportedLocales: const [Locale('pt', 'BR')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) => FreyaAppShell(child: child!),
              home: const Scaffold(body: Text('SEGREDO')),
            ),
          ),
        );
        expect(find.text('SEGREDO'), findsOneWidget);
        await c.read(freyaAppLockControllerProvider.notifier).start();
        await tester.pump();
        expect(find.byKey(const Key('freyaLockOverlay')), findsOneWidget);
        expect(find.text('Desbloquear'), findsOneWidget);
        expect(find.text('SEGREDO'), findsNothing, reason: 'offstage');
        expect(find.text('SEGREDO', skipOffstage: false), findsOneWidget, reason: 'state kept');
        final offstage = tester.widget<Offstage>(
          find
              .ancestor(
                of: find.text('SEGREDO', skipOffstage: false),
                matching: find.byType(Offstage),
              )
              .last,
        );
        expect(offstage.offstage, isTrue);
        final exclude = tester.widget<ExcludeSemantics>(
          find
              .ancestor(of: find.byType(Offstage).last, matching: find.byType(ExcludeSemantics))
              .first,
        );
        expect(exclude.excluding, isTrue);
        final focus = tester.widget<ExcludeFocus>(
          find.ancestor(of: find.byType(Offstage).last, matching: find.byType(ExcludeFocus)).first,
        );
        expect(focus.excluding, isTrue, reason: 'review fix 4');
        await tester.tap(find.text('Desbloquear'));
        await tester.pumpAndSettle();
        expect(find.text('SEGREDO'), findsOneWidget);
        expect(find.byKey(const Key('freyaLockOverlay')), findsNothing);
      },
      skip: !FreyaFeatures.appLock, // the overlay comes from the running module
    );

    testWidgets('tile: PT-BR title + help text, a switch that starts off', (tester) async {
      store = MemoryLockStore(false);
      native = FakeNative()..install();
      final c = ProviderContainer(
        overrides: [
          authProvider.overrideWith(() => FakeAuthNotifier(_loggedIn)),
          freyaAppLockStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c.dispose);
      await c.read(freyaAppLockControllerProvider.notifier).start();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: const MaterialApp(
            locale: Locale('pt', 'BR'),
            supportedLocales: [Locale('pt', 'BR')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: FreyaAppLockTile()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bloquear com Face ID'), findsOneWidget);
      expect(find.textContaining('Não criptografa os dados'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(native.authCount, 1);
      expect(store.value, isTrue);
    });
  });
}
