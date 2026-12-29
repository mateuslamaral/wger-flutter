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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/app_settings_notifier.dart';

import '../../reminders/helpers.dart' hide routine;
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  Future<void> pump(WidgetTester tester) => pumpDash(
    tester,
    cards: [DashboardWidget.calendar],
    overrides: dashOverrides(
      sessions: Stream.value([dashSession(0, null, sets: 1), ...dashSessions]),
    ),
  );

  testDash('the month, its workouts, and today with its entries', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(find.text('Dezembro'), findsOneWidget);
    expect(find.text('6\u00A0treinos'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(6));
    expect(find.text('Diário'), findsOneWidget);
    // The day's name, what it holds and the tap are one element for VoiceOver.
    final today = tester.getSemantics(find.text('29'));
    expect(
      today,
      isSemantics(
        label: 'terça-feira, 29 de dezembro de 2026\nhoje, treino feito, outros registros',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testDash('a day tapped shows its workout by name', (tester) async {
    await pump(tester);
    await tester.tap(find.text('22'));
    await tester.pumpAndSettle();
    expect(find.text('Terça, 22 de dezembro'), findsOneWidget);
    expect(find.text('Peito e tríceps · 52\u00A0min'), findsOneWidget);
    await tester.tap(find.text('23'));
    await tester.pumpAndSettle();
    expect(find.text('Nada registrado.'), findsOneWidget);
  });

  testDash('a long press begins a range, a tap ends it', (tester) async {
    await pump(tester);
    await tester.longPress(find.text('22'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('24'));
    await tester.pumpAndSettle();
    expect(find.text('Ter., 22 de dez. – Qui., 24 de dez.'), findsOneWidget);
    // Both ends count; the 17th and the 28th don't.
    expect(find.text('Peito e tríceps · 52\u00A0min'), findsOneWidget);
    expect(find.text('Pernas · 1h\u00A01min'), findsOneWidget);
    expect(find.textContaining('Costas'), findsNothing);
  });

  testDash('the arrows and a swipe change the month and its count', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Próximo mês'));
    await tester.pumpAndSettle();
    expect(find.text('Janeiro de 2027'), findsOneWidget);
    expect(find.text('0\u00A0treinos'), findsOneWidget);
    await tester.fling(find.text('14'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Dezembro'), findsOneWidget);
    expect(find.text('6\u00A0treinos'), findsOneWidget);
    for (var i = 0; i < 15; i++) {
      await tester.tap(find.byTooltip('Próximo mês'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Dezembro de 2027'), findsOneWidget); // the calendar's last month
  });
}
