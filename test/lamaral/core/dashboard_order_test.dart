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

// Freya (lamaral fork) — hook H12 (tool/lamaral/patches/20_hooks.py): the Dashboard order Mateus chose
// (2026-12-29): today's workout first, trophies last, every card still movable by hand.

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/features/account/widgets/settings/dashboard_visibility.dart';
import 'package:wger/lamaral/dashboard_order.dart';

import '../../helpers/pump_app.dart';

const _freya = [
  DashboardWidget.routines,
  DashboardWidget.nutrition,
  DashboardWidget.weight,
  DashboardWidget.measurements,
  DashboardWidget.calendar,
  DashboardWidget.trophies,
];

/// Which prefs writes fail, as a full disk or a platform error would.
class _Failures {
  bool setString = false;
  bool setBool = false;
}

/// Prefs whose writes of one kind can be made to fail.
class _FlakyPrefs extends SharedPreferencesAsync {
  final fail = _Failures();

  @override
  Future<void> setString(String key, String value) =>
      fail.setString ? Future.error(StateError('setString failed')) : super.setString(key, value);

  @override
  Future<void> setBool(String key, bool value) =>
      fail.setBool ? Future.error(StateError('setBool failed')) : super.setBool(key, value);
}

void main() {
  late SharedPreferencesAsync prefs;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
  });

  /// A fresh app start: the settings notifier reads the prefs as they are now.
  Future<(ProviderContainer, List<DashboardItem>)> start() async {
    final container = ProviderContainer(
      overrides: [appSettingsPrefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    final settings = await container.read(appSettingsProvider.future);
    return (container, settings.dashboardItems);
  }

  Future<List<Map<String, Object?>>> storedConfig() async =>
      (jsonDecode((await prefs.getString(PREFS_DASHBOARD_CONFIG))!) as List)
          .cast<Map<String, Object?>>();

  test(
    "a fresh install shows today's workout first and trophies last",
    () async {
      expect(defaultDashboardItems.map((i) => i.widget), _freya);
      final (_, items) = await start();
      expect(items.allWidgets, _freya);
      expect(items.visibleWidgets, _freya);
    },
  );

  test(
    'an order saved before (the old default) moves once: workout first, trophies last',
    () async {
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([
          {'widget': 'trophies', 'visible': true},
          {'widget': 'routines', 'visible': true},
          {'widget': 'nutrition', 'visible': true},
          {'widget': 'weight', 'visible': true},
          {'widget': 'measurements', 'visible': true},
          {
            'widget': 'calendar',
            'visible': false,
          }, // hidden by hand: stays hidden
        ]),
      );

      final (_, items) = await start();
      expect(items.allWidgets, _freya);
      expect(items.isWidgetVisible(DashboardWidget.calendar), isFalse);
      // Written back, so the order card in the settings shows the same thing.
      expect(
        (await storedConfig()).map((e) => e['widget']),
        _freya.map((w) => w.value),
      );
    },
  );

  test('a personal order keeps the other cards where he put them', () async {
    await prefs.setString(
      PREFS_DASHBOARD_CONFIG,
      jsonEncode([
        {'widget': 'weight', 'visible': true},
        {'widget': 'trophies', 'visible': false},
        {'widget': 'calendar', 'visible': true},
        {'widget': 'routines', 'visible': true},
        {'widget': 'measurements', 'visible': true},
        {'widget': 'nutrition', 'visible': true},
      ]),
    );

    final (_, items) = await start();
    expect(items.allWidgets, [
      DashboardWidget.routines,
      DashboardWidget.weight,
      DashboardWidget.calendar,
      DashboardWidget.measurements,
      DashboardWidget.nutrition,
      DashboardWidget.trophies,
    ]);
    expect(items.isWidgetVisible(DashboardWidget.trophies), isFalse);
  });

  test(
    'after the move he can still reorder by hand, and his order is kept on the next start',
    () async {
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([
          for (final w in DashboardWidget.values) {'widget': w.value, 'visible': true},
        ]),
      );
      final (container, first) = await start();
      expect(first.allWidgets, _freya);

      // Trophies back to the top, by hand (the settings' drag list calls this).
      await container.read(appSettingsProvider.notifier).setDashboardOrder(5, 0);
      container.dispose();

      final (_, again) = await start();
      expect(again.allWidgets.first, DashboardWidget.trophies);
      expect(again.allWidgets[1], DashboardWidget.routines);
    },
  );

  test('a fresh install that reorders by hand keeps that order too', () async {
    final (container, _) = await start();
    await container.read(appSettingsProvider.notifier).setDashboardOrder(0, 3);
    container.dispose();

    final (_, again) = await start();
    expect(again.allWidgets, [
      DashboardWidget.nutrition,
      DashboardWidget.weight,
      DashboardWidget.measurements,
      DashboardWidget.routines,
      DashboardWidget.calendar,
      DashboardWidget.trophies,
    ]);
  });

  testWidgets('the settings list shows the new order and a card can still be dragged', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [appSettingsPrefsProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      testApp(const Scaffold(body: SettingsDashboardVisibility()), container: container),
    );
    await tester.pumpAndSettle();

    List<DashboardWidget> order() =>
        container.read(appSettingsProvider).requireValue.dashboardItems.allWidgets;
    expect(order(), _freya);

    // Today's workout dragged down by its handle, as in upstream's own drag test.
    await tester.drag(find.byIcon(Icons.drag_handle).at(0), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(order().indexOf(DashboardWidget.routines), greaterThan(0));
    expect((await storedConfig()).first['widget'], isNot('routines'));
  });

  // The two broken stored arrangements upstream's own tests use.
  for (final (description, stored) in [
    ('is not JSON', 'not json'),
    (
      'lacks a field',
      jsonEncode([
        {'widget': 'routines'},
      ]),
    ),
  ]) {
    test('a stored arrangement that $description is replaced by the new order once', () async {
      await prefs.setString(PREFS_DASHBOARD_CONFIG, stored);
      final (_, items) = await start();
      expect(items.allWidgets, _freya);
      expect(items.visibleWidgets, _freya);
      expect((await storedConfig()).map((e) => e['widget']), _freya.map((w) => w.value));
      expect(await prefs.getBool(freyaDashboardOrderAppliedKey), isTrue);
    });

    test(
      'after the move, a stored arrangement that $description falls back to the new default',
      () async {
        await prefs.setBool(freyaDashboardOrderAppliedKey, true);
        await prefs.setString(PREFS_DASHBOARD_CONFIG, stored);
        final (_, items) = await start();
        expect(items.allWidgets, _freya);
        expect(items.visibleWidgets, _freya);
      },
    );
  }

  test(
    'an edit made while the settings still load lands on the moved order and is stored',
    () async {
      // The old default reversed: calendar, measurements, weight, nutrition, routines, trophies.
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([
          for (final w in DashboardWidget.values.reversed) {'widget': w.value, 'visible': true},
        ]),
      );
      final container = ProviderContainer(
        overrides: [appSettingsPrefsProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      // Deliberately not awaiting the load first (the settings screen can show before it arrives).
      await container.read(appSettingsProvider.notifier).setDashboardOrder(0, 1);

      final expected = [
        DashboardWidget.calendar,
        DashboardWidget.routines,
        DashboardWidget.measurements,
        DashboardWidget.weight,
        DashboardWidget.nutrition,
        DashboardWidget.trophies,
      ];
      expect(container.read(appSettingsProvider).requireValue.dashboardItems.allWidgets, expected);
      expect((await storedConfig()).map((e) => e['widget']), expected.map((w) => w.value));
    },
  );

  // Replaces upstream's "loads config from prefs when present" (a known failure: it expects trophies first).
  test(
    'an older saved order with missing cards and a card that no longer exists is moved and completed',
    () async {
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([
          {'widget': 'nutrition', 'visible': true},
          {'widget': 'routines', 'visible': false},
          {'widget': 'gone', 'visible': true},
        ]),
      );

      final (_, items) = await start();
      expect(items.allWidgets, _freya);
      expect(items.isWidgetVisible(DashboardWidget.routines), isFalse);
      expect(items.visibleWidgets, [
        DashboardWidget.nutrition,
        DashboardWidget.weight,
        DashboardWidget.measurements,
        DashboardWidget.calendar,
        DashboardWidget.trophies,
      ]);
      final stored = await storedConfig();
      expect(stored.map((e) => e['widget']), _freya.map((w) => w.value));
      expect(stored.firstWhere((e) => e['widget'] == 'routines')['visible'], isFalse);
    },
  );

  test(
    'if saving the moved order fails, the old order shows and the next start moves it',
    () async {
      final oldDefault = [
        for (final w in DashboardWidget.values) {'widget': w.value, 'visible': true},
      ];
      await prefs.setString(PREFS_DASHBOARD_CONFIG, jsonEncode(oldDefault));
      final flaky = _FlakyPrefs()..fail.setString = true;
      prefs = flaky;

      final (first, items) = await start();
      expect(items.allWidgets, DashboardWidget.values);
      expect(await prefs.getBool(freyaDashboardOrderAppliedKey), isNull);
      expect(await storedConfig(), oldDefault);
      first.dispose();

      flaky.fail.setString = false;
      final (_, again) = await start();
      expect(again.allWidgets, _freya);
      expect(await prefs.getBool(freyaDashboardOrderAppliedKey), isTrue);
    },
  );

  test(
    'if only the done flag fails, the moved order shows and moving it again changes nothing',
    () async {
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([
          for (final w in DashboardWidget.values) {'widget': w.value, 'visible': true},
        ]),
      );
      final flaky = _FlakyPrefs()..fail.setBool = true;
      prefs = flaky;

      final (first, items) = await start();
      expect(items.allWidgets, _freya);
      expect((await storedConfig()).map((e) => e['widget']), _freya.map((w) => w.value));
      expect(await prefs.getBool(freyaDashboardOrderAppliedKey), isNull);
      first.dispose();

      final (_, again) = await start();
      expect(again.allWidgets, _freya);
    },
  );

  test('a hand move after a failed done flag is not undone on the next start', () async {
    await prefs.setString(
      PREFS_DASHBOARD_CONFIG,
      jsonEncode([
        for (final w in DashboardWidget.values) {'widget': w.value, 'visible': true},
      ]),
    );
    final flaky = _FlakyPrefs()..fail.setBool = true;
    prefs = flaky;
    final (first, items) = await start();
    expect(items.allWidgets, _freya);

    // Later in the same session the flag can be written again, and he drags trophies to the top.
    flaky.fail.setBool = false;
    await first.read(appSettingsProvider.notifier).setDashboardOrder(5, 0);
    first.dispose();

    final (_, again) = await start();
    expect(again.allWidgets.first, DashboardWidget.trophies);
    expect(again.allWidgets[1], DashboardWidget.routines);
  });
}
