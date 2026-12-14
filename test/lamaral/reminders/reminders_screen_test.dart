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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../helpers/pump_app.dart';
import 'helpers.dart';

const pt = ReminderLang.ptBr;

Future<FakeReminderScheduler> pumpReminders(
  WidgetTester tester, {
  ReminderSettings? seed,
  bool? permission = true,
}) async {
  if (seed != null) {
    await tester.runAsync(() => seedSettings(seed));
  }
  final fake = FakeReminderScheduler(permission: permission);
  await pumpApp(
    tester,
    const FreyaRemindersScreen(),
    locale: const Locale('pt', 'BR'),
    size: const Size(500, 2000),
    overrides: [
      reminderSchedulerProvider.overrideWithValue(fake),
      ownerTimeZoneProvider.overrideWithValue(null),
      remindersEngineProvider.overrideWith(
        (ref) => RemindersEngine(ref, scheduler: fake, platformSupported: false),
      ),
    ],
  );
  return fake;
}

bool switchOn(WidgetTester tester, String rule) =>
    tester.widget<SwitchListTile>(find.byKey(ValueKey('freya-reminders-$rule'))).value;

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testWidgets('T5 reminders defaults off', (tester) async {
    await pumpReminders(tester);
    for (final r in ['r1', 'r5', 'r6', 'r8']) {
      expect(switchOn(tester, r), isFalse, reason: r);
    }
    expect(find.text(remindersNotMedical(pt)), findsOneWidget);
    expect(find.text(remindersLockScreenNote(pt)), findsOneWidget);
    expect(find.textContaining('modo academia'), findsOneWidget);
    expect(find.byKey(const ValueKey('freya-perm-card')), findsNothing);
    expect(find.byKey(const ValueKey('freya-test-samples')), findsNothing);
  });

  testWidgets('T6 first enable asks permission', (tester) async {
    final fake = await pumpReminders(tester);
    await tester.tap(find.byKey(const ValueKey('freya-reminders-r8')));
    await tester.pumpAndSettle();
    expect(fake.requests, 1);
    expect(switchOn(tester, 'r8'), isTrue);
    expect(await tester.runAsync(() => SharedPreferencesAsync().getBool(kPrefR8Enabled)), isTrue);
    // a second switch does not ask again
    await tester.tap(find.byKey(const ValueKey('freya-reminders-r5')));
    await tester.pumpAndSettle();
    expect(fake.requests, 1);
  });

  testWidgets('T7 denied card', (tester) async {
    final fake = await pumpReminders(
      tester,
      seed: const ReminderSettings(r8Enabled: true),
      permission: false,
    );
    expect(find.byKey(const ValueKey('freya-perm-card')), findsOneWidget);
    expect(find.text(remindersPermissionDenied(pt)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('freya-open-settings')));
    await tester.pump();
    expect(fake.opens, 1);
  });

  for (final testMode in [false, true]) {
    testWidgets('T8 delay options (test mode $testMode)', (tester) async {
      await pumpReminders(tester, seed: ReminderSettings(r1Enabled: true, testMode: testMode));
      await tester.tap(find.byKey(const ValueKey('freya-r1-delay')));
      await tester.pumpAndSettle();
      for (final label in ['30 min', '1 h 30', '2 h']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(find.text('2 min (teste)'), testMode ? findsWidgets : findsNothing);
    });
  }

  testWidgets('T9 hidden test mode', (tester) async {
    await pumpReminders(tester);
    for (var i = 0; i < kFreyaTestModeTaps; i++) {
      await tester.tap(find.byKey(const ValueKey('freya-footer')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('freya-test-samples')), findsOneWidget);
    expect(find.byKey(const ValueKey('freya-diagnostics')), findsOneWidget);
    expect(await tester.runAsync(() => SharedPreferencesAsync().getBool(kPrefTestMode)), isTrue);
  });
}
