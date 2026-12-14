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

const ptBr = Locale('pt', 'BR');
const en = Locale('en');

Future<void> pumpDays(WidgetTester tester, Locale locale) => pumpApp(
  tester,
  const FreyaTrainingDaysScreen(),
  locale: locale,
  overrides: [ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo')],
);

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testWidgets('T1 training days chips pt', (tester) async {
    await pumpDays(tester, ptBr);
    for (final (i, s) in ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'].indexed) {
      final chip = find.byKey(ValueKey('freya-day-${i + 1}'));
      expect(find.descendant(of: chip, matching: find.text(s)), findsOneWidget);
      expect(tester.widget<FilterChip>(chip).selected, isFalse);
    }
    expect(find.text(trainingDaysNone(ReminderLang.ptBr)), findsOneWidget);
    expect(find.text(remindersNotMedical(ReminderLang.ptBr)), findsOneWidget);
  });

  testWidgets('T2 select days persists', (tester) async {
    await pumpDays(tester, ptBr);
    await tester.tap(find.byKey(const ValueKey('freya-day-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('freya-day-3')));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => SharedPreferencesAsync().getString(kPrefDays)), '1,3');
    final since = await tester.runAsync(() => SharedPreferencesAsync().getString(kPrefDaysSince));
    // the day of the change in the owner zone, not the Monday of its week (F7)
    expect(since, ownerToday('America/Sao_Paulo').toIso8601String().substring(0, 10));
    expect(find.text('Seg, Qua · ${trainingDaysSince(ReminderLang.ptBr)}'), findsOneWidget);
  });

  testWidgets('T3 clear', (tester) async {
    await tester.runAsync(
      () => seedSettings(
        ReminderSettings(
          trainingDays: TrainingDays(weekdays: const {1, 3}, since: DateTime.utc(2026, 12, 14)),
        ),
      ),
    );
    await pumpDays(tester, ptBr);
    expect(tester.widget<FilterChip>(find.byKey(const ValueKey('freya-day-3'))).selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('freya-days-clear')));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => SharedPreferencesAsync().getString(kPrefDays)), '');
    expect(
      await tester.runAsync(() => SharedPreferencesAsync().containsKey(kPrefDaysSince)),
      isFalse,
    );
    expect(find.text(trainingDaysNone(ReminderLang.ptBr)), findsOneWidget);
  });

  testWidgets('T4 english labels + semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpDays(tester, en);
    for (final s in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']) {
      expect(find.text(s), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Monday'), findsOneWidget);
    expect(find.bySemanticsLabel('Sunday'), findsOneWidget);
    handle.dispose();
  });
}
