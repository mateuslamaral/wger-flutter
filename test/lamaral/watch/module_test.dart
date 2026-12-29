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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §5, §12 (module_test); W-D11

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/logout.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/module.dart';
import 'package:wger/lamaral/watch/settings_tile.dart';
import 'package:wger/lamaral/watch/strings.dart';

import '../../helpers/pump_app.dart';

/// A sync whose logout-relevant calls are scripted (no DB, no channel).
class _ScriptedSync extends WatchSync {
  _ScriptedSync(
    super.ref,
    this.unsynced, {
    this.sessionOpen = false,
    this.watchUnsent = 0,
    this.watchUnknown = false,
  }) : super(listenSources: false, platformSupported: true);

  final int unsynced;
  final bool sessionOpen;
  final int watchUnsent;
  final bool watchUnknown;
  final wipes = <bool>[];

  @override
  Future<WatchLogoutCount> logoutCount() async => WatchLogoutCount(
    sets: unsynced,
    sessionOpen: sessionOpen,
    watchUnsent: watchUnsent,
    watchUnknown: watchUnknown,
  );

  @override
  Future<void> onLogoutConfirmed({required bool wipeAll}) async => wipes.add(wipeAll);
}

void main() {
  tearDown(() => debugFreyaModules = null);

  test('in the roster once; name, flag and no lock-screen texts', () {
    expect(freyaModules.whereType<WatchModule>().length, 1);
    expect(const WatchModule().name, 'watch');
    expect(const WatchModule().enabled, FreyaFeatures.watch);
    expect(const WatchModule().lockScreenTexts, isEmpty);
  }, skip: !FreyaFeatures.watch);

  test('start only listens (no ref.watch in the module)', () {
    expect(
      File('lib/lamaral/watch/module.dart').readAsStringSync(),
      isNot(contains('ref.watch(')),
    );
  }, skip: !FreyaFeatures.watch);

  group('confirmLogout (W-D11) through the H9 hook', () {
    late _ScriptedSync sync;

    Future<bool?> logout(
      WidgetTester tester,
      int unsynced, {
      String? tap,
      int watchUnsent = 0,
      bool watchUnknown = false,
    }) async {
      debugFreyaModules = [const WatchModule()];
      bool? result;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () async => result = await freyaConfirmLogout(context, ref),
              child: const Text('sair'),
            ),
          ),
          overrides: [
            freyaWatchSyncProvider.overrideWith(
              (ref) => sync = _ScriptedSync(
                ref,
                unsynced,
                watchUnsent: watchUnsent,
                watchUnknown: watchUnknown,
              ),
            ),
          ],
          locale: const Locale('pt', 'BR'),
        ),
      );
      await tester.tap(find.text('sair'));
      await tester.pumpAndSettle();
      if (tap != null) {
        await tester.tap(find.byKey(ValueKey(tap)).hitTestable().first);
        await tester.pumpAndSettle();
      }
      return result;
    }

    testWidgets('no unsynced sets → no dialog, routine wipe, logout goes on', (tester) async {
      expect(await logout(tester, 0), isTrue);
      expect(find.byKey(const ValueKey('watch-logout-warning')), findsNothing);
      expect(sync.wipes, [false]);
    });

    testWidgets('unsynced sets → the warning with the count; Sair e apagar → wipe all', (
      tester,
    ) async {
      final r = await logout(tester, 3, tap: 'watch-logout-confirm');
      expect(r, isTrue);
      expect(sync.wipes, [true]);
    });

    testWidgets(
      'sets only on the watch: the notice says they stay, and only the routine is wiped',
      (
        tester,
      ) async {
        final r = await logout(tester, 0, watchUnsent: 10, tap: 'watch-logout-confirm');
        expect(find.text(watchLogoutWatchKeeps(true, 10)), findsNothing, reason: 'dialog closed');
        expect(r, isTrue);
        expect(sync.wipes, [false]);
      },
    );

    testWidgets('the notice for sets only on the watch: no "delete" wording', (tester) async {
      await logout(tester, 0, watchUnsent: 10);
      expect(find.text(watchLogoutWatchKeeps(true, 10)), findsOneWidget);
      expect(find.text(watchLogoutPlain(true)), findsOneWidget);
      expect(find.text(watchLogoutConfirm(true)), findsNothing);
    });

    testWidgets('an unreadable report with nothing on the phone keeps the watch too', (
      tester,
    ) async {
      await logout(tester, 0, watchUnknown: true);
      expect(find.text(watchLogoutWatchKeepsUnknown(true)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('watch-logout-confirm')));
      await tester.pumpAndSettle();
      expect(sync.wipes, [false]);
    });

    testWidgets('phone sets and a watch count: the watch line, and the full wipe as before', (
      tester,
    ) async {
      await logout(tester, 3, watchUnsent: 5);
      expect(find.text(watchLogoutOnWatch(true, 5)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('watch-logout-confirm')));
      await tester.pumpAndSettle();
      expect(sync.wipes, [true]);
    });

    testWidgets('an unreadable watch report with phone sets says the count is unknown', (
      tester,
    ) async {
      await logout(tester, 3, watchUnknown: true);
      expect(find.text(watchLogoutOnWatchUnknown(true)), findsOneWidget);
    });

    testWidgets('Cancelar keeps the account and every file', (tester) async {
      final r = await _logoutAndCancel(tester, (s) => sync = s);
      expect(r, isFalse);
      expect(sync.wipes, isEmpty);
    });
  }, skip: !FreyaFeatures.watch);

  testWidgets('settings tile: the opt-in switch, off by default', (tester) async {
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: FreyaWatchSettingsTiles()),
        overrides: [freyaWatchSyncProvider.overrideWith((ref) => _ScriptedSync(ref, 0))],
        locale: const Locale('pt', 'BR'),
      ),
    );
    await tester.pump();
    final sw = tester.widget<SwitchListTile>(find.byKey(const ValueKey('freya-watch-opt-in')));
    expect(sw.value, isFalse);
    expect(find.text(watchOptIn(true)), findsOneWidget);
  }, skip: !FreyaFeatures.watch);

  testWidgets('off iOS: no question, no I/O, logout goes on', (tester) async {
    debugFreyaModules = [const WatchModule()];
    late WatchSync s;
    bool? result;
    await tester.pumpWidget(
      testApp(
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async => result = await freyaConfirmLogout(context, ref),
            child: const Text('sair'),
          ),
        ),
        overrides: [
          freyaWatchSyncProvider.overrideWith(
            (ref) => s = WatchSync(ref, listenSources: false, platformSupported: false),
          ),
        ],
      ),
    );
    await tester.tap(find.text('sair'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
    expect(s.platformSupported, isFalse);
  }, skip: !FreyaFeatures.watch);

  testWidgets(
    'final cross-review 2: a running watch workout adds its line; logout still allowed',
    (
      tester,
    ) async {
      debugFreyaModules = [const WatchModule()];
      bool? result;
      late _ScriptedSync sync;
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () async => result = await freyaConfirmLogout(context, ref),
              child: const Text('sair'),
            ),
          ),
          overrides: [
            freyaWatchSyncProvider.overrideWith(
              (ref) => sync = _ScriptedSync(ref, 0, sessionOpen: true),
            ),
          ],
          locale: const Locale('pt', 'BR'),
        ),
      );
      await tester.tap(find.text('sair'));
      await tester.pumpAndSettle();
      expect(find.text(watchLogoutSessionOpen(true)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('watch-logout-confirm')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
      expect(sync.wipes, [true]);
    },
    skip: !FreyaFeatures.watch,
  );

  test('fix 3: the warning also names unsynced workouts', () {
    expect(
      watchLogoutWarning(true, 2, sessions: 1),
      '2 séries do relógio ainda não sincronizadas e 1 treino serão apagados',
    );
    expect(watchLogoutWarning(false, 0, sessions: 2), contains('2 workouts'));
    expect(watchLogoutWarning(true, 1), '1 série do relógio ainda não sincronizada será apagada');
  });

  test('the logout warning names the count (PT/EN, plural)', () {
    expect(watchLogoutWarning(true, 3), contains('3'));
    expect(watchLogoutWarning(false, 1), contains('1'));
    expect(watchLogoutWarning(true, 1), isNot(watchLogoutWarning(true, 2).replaceAll('2', '1')));
  });
}

Future<bool?> _logoutAndCancel(WidgetTester tester, void Function(_ScriptedSync) onSync) async {
  debugFreyaModules = [const WatchModule()];
  bool? result;
  await tester.pumpWidget(
    testApp(
      Consumer(
        builder: (context, ref, _) => TextButton(
          onPressed: () async => result = await freyaConfirmLogout(context, ref),
          child: const Text('sair'),
        ),
      ),
      overrides: [
        freyaWatchSyncProvider.overrideWith((ref) {
          final s = _ScriptedSync(ref, 2);
          onSync(s);
          return s;
        }),
      ],
      locale: const Locale('pt', 'BR'),
    ),
  );
  await tester.tap(find.text('sair'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('watch-logout-warning')), findsOneWidget);
  expect(find.textContaining('2'), findsWidgets);
  await tester.tap(find.text(watchCancel(true)));
  await tester.pumpAndSettle();
  return result;
}
