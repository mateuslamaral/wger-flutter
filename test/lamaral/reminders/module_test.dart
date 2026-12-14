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
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import 'helpers.dart';

/// Records register() calls only.
class _RecordingRouter implements FreyaRouter {
  final routes = <String, FreyaRouteHandler>{};

  @override
  void register(String kind, FreyaRouteHandler handler) => routes[kind] = handler;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A navigator that records pushes without building them.
class _RecordingNav extends NavigatorState {
  final pushed = <Route<dynamic>>[];

  @override
  Future<T?> push<T extends Object?>(Route<T> route) {
    pushed.add(route);
    return Future.value();
  }
}

final _ref = Provider<Ref>((ref) => ref);

/// Counts its own builds and starts the module (as freyaProvider does).
var _hostBuilds = 0;
final _host = Provider<int>((ref) {
  _hostBuilds++;
  const RemindersModule().start(ref);
  return 0;
});

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);
  tearDown(() => debugFreyaModules = null);

  testWidgets('M1 routes', (tester) async {
    final router = _RecordingRouter();
    const RemindersModule().registerRoutes(router);
    expect(router.routes.keys, unorderedEquals(['week', 'settings/reminders']));
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final c = ProviderContainer.test();
    final nav = _RecordingNav();
    router.routes['week']!(c.read(_ref), nav, const FreyaWeekTarget());
    router.routes['settings/reminders']!(c.read(_ref), nav, const FreyaRemindersSettingsTarget());
    final built = [for (final r in nav.pushed) (r as MaterialPageRoute).builder(ctx)];
    expect(built[0], isA<FreyaWeeklySummaryScreen>());
    expect(built[1], isA<FreyaRemindersScreen>());
  });

  testWidgets('M2 tiles', (tester) async {
    late List<Widget> tiles;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          tiles = const RemindersModule().settingsTiles(c);
          return const SizedBox();
        },
      ),
    );
    expect(tiles.map((t) => t.runtimeType), [FreyaRemindersTile, FreyaTrainingDaysTile]);
    expect(
      const RemindersModule().createWorkoutSurface(ProviderContainer.test().read(_ref)),
      isNull,
    );
    expect(const RemindersModule().name, 'reminders');
  });

  test('M3 start listens, never watches', () async {
    var engines = 0;
    _hostBuilds = 0;
    final c = ProviderContainer.test(
      overrides: [
        ownerTimeZoneProvider.overrideWithValue(null),
        remindersEngineProvider.overrideWith((ref) {
          engines++;
          return RemindersEngine(ref, scheduler: FakeReminderScheduler(), platformSupported: false);
        }),
      ],
    );
    c.listen(_host, (_, _) {});
    await c.read(reminderSettingsProvider.future);
    await c.read(reminderSettingsProvider.notifier).change((s) => s.copyWith(r8Enabled: true));
    await c.read(reminderSettingsProvider.notifier).setTrainingWeekdays({1});
    await Future<void>.delayed(Duration.zero);
    expect(engines, 1);
    expect(_hostBuilds, 1);
  });

  testWidgets('M4 janitor waits for foreground', (tester) async {
    final fake = FakeReminderScheduler(pending: {1081: 'freya:v1:week', 1: null});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final c = ProviderContainer.test();
    var done = false;
    unawaited(
      remindersJanitor(
        c.read(_ref),
        scheduler: fake,
        platformSupported: true,
      ).then((_) => done = true),
    );
    await tester.pump();
    expect(fake.ops, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(done, isTrue);
    expect(fake.mutations, ['cancel(1081)']);
  });

  test('M5 janitor non-ios', () async {
    final fake = FakeReminderScheduler(pending: {1081: null});
    await remindersJanitor(
      ProviderContainer.test().read(_ref),
      scheduler: fake,
      platformSupported: false,
    );
    expect(fake.ops, isEmpty);
  });

  test('M5b janitor swallows a missing plugin', () async {
    // freyaProvider's _runJanitor catches; the body itself surfaces the error
    final c = ProviderContainer.test();
    await expectLater(
      remindersJanitor(
        c.read(_ref),
        scheduler: _ThrowingScheduler(),
        platformSupported: true,
        foreground: () async {},
      ),
      throwsA(isA<MissingPluginException>()),
    );
  });

  test('M6 listed in modules.dart', () {
    expect(freyaModules.whereType<RemindersModule>(), hasLength(1));
    expect(runningFreyaModules.whereType<RemindersModule>(), hasLength(1));
  }, skip: !FreyaFeatures.reminders);
}

class _ThrowingScheduler extends FakeReminderScheduler {
  @override
  Future<void> ensureReady() async => throw MissingPluginException('stripped');
}
