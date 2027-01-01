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
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/routines/freya_week_page.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../reminders/helpers.dart' show LoadingRoutines, freshPrefs, initTz;
import '../dashboard/dash_fixture.dart' show dashSession, seedTrainingDays;
import '../finders.dart';
import '../freya_a11y.dart';
import 'routines_fixture.dart';

/// The signs, Monday to Sunday.
List<DayStatus> _marks(WidgetTester t) => [
  for (final m in t.widgetList<FreyaDayMark>(find.byType(FreyaDayMark))) m.status,
];

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testPage("the workouts of the days set, and each day with the Dashboard's sign", (t) async {
    final semantics = t.ensureSemantics();
    await seedTrainingDays(t, {1, 2, 5});
    await pumpPage(t, weekRoute, height: 1200);
    expect(find.byType(FreyaWeekPage), findsOneWidget);
    expect(find.text('28 dez – 3 jan'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(spoken('1 de 3 treinos'), findsOneWidget);
    expect(_marks(t), [
      DayStatus.trained,
      DayStatus.today,
      DayStatus.none,
      DayStatus.none,
      DayStatus.planned,
      DayStatus.none,
      DayStatus.none,
    ]);
    for (final said in [
      'segunda-feira, 28 de dezembro, feito',
      'terça-feira, 29 de dezembro, hoje',
      'quarta-feira, 30 de dezembro, sem treino planejado',
      'sexta-feira, 1 de janeiro, planejado',
    ]) {
      expect(find.bySemanticsLabel(said), findsOneWidget, reason: said);
    }
    expect(find.text('Feito'), findsOneWidget);
    expect(find.text('Hoje'), findsOneWidget);
    expect(find.text('Planejado'), findsOneWidget);
    semantics.dispose();
  });

  testPage('a missed and an extra day, and the week before', (t) async {
    await seedTrainingDays(t, {1, 5}, since: dashDay(-15));
    await pumpPage(
      t,
      weekRoute,
      height: 1200,
      routines: [sampleRoutine(from: -40)],
      sessions: Stream.value([dashSession(-8, costas), dashSession(-5, pernas)]),
    );
    expect(_marks(t).first, DayStatus.missed);
    expect(find.text('Perdido'), findsOneWidget);
    await t.tap(find.byTooltip('Semana anterior'));
    await t.pumpAndSettle();
    expect(find.text('21 dez – 27 dez'), findsOneWidget);
    expect(_marks(t), [
      DayStatus.trained,
      DayStatus.none,
      DayStatus.none,
      DayStatus.extra,
      DayStatus.missed,
      DayStatus.none,
      DayStatus.none,
    ]);
    expect(find.text('Extra'), findsOneWidget);
    expect(spoken('1 de 2 treinos'), findsOneWidget);
    await t.tap(find.byTooltip('Próxima semana'));
    await t.pumpAndSettle();
    expect(find.text('28 dez – 3 jan'), findsOneWidget);
    // Not past this week
    await t.tap(find.byTooltip('Próxima semana'));
    await t.pumpAndSettle();
    expect(find.text('28 dez – 3 jan'), findsOneWidget);
  });

  testPage('before the first sync no day is missed', (t) async {
    await seedTrainingDays(t, {1, 5});
    await pumpPage(
      t,
      weekRoute,
      height: 1200,
      synced: false,
      sessions: Stream.value(const []),
    );
    expect(find.text('Perdido'), findsNothing);
    expect(_marks(t).first, DayStatus.none);
    expect(find.text('Aguardando sincronização…'), findsOneWidget);
    expect(spoken('segunda-feira, 28 de dezembro, aguardando sincronização'), findsOneWidget);
  });

  testPage('without training days it counts, and offers to set them', (t) async {
    await pumpPage(t, weekRoute, height: 1200);
    expect(find.text('1'), findsOneWidget);
    expect(spoken('1 treino'), findsOneWidget);
    expect(find.byType(FreyaBar), findsNothing);
    expect(_marks(t).first, DayStatus.trained);
    await t.tap(spoken('Definir dias de treino'));
    await t.pumpAndSettle();
    expect(find.byType(FreyaTrainingDaysScreen), findsOneWidget);
  });

  testPage('the routine of the week is one tap away', (t) async {
    final p = await pumpPage(t, weekRoute, height: 1200);
    await t.tap(spoken('Ver rotina, Força 3x por semana'));
    await t.pumpAndSettle();
    expect(p.pushed.last, (name: RoutineScreen.routeName, arguments: 1));
  });

  testPage('a week without a routine says so', (t) async {
    await pumpPage(t, weekRoute, height: 1200, routines: const []);
    expect(find.text('Sem rotina nesta semana'), findsOneWidget);
  });

  testPage('loading and not loaded', (t) async {
    await pumpPage(
      t,
      weekRoute,
      notifier: LoadingRoutines.new,
    );
    expect(spoken('Semana, carregando'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final routines = FailingRoutines(sampleRoutines());
    await pumpPage(
      t,
      weekRoute,
      height: 1200,
      notifier: () => routines,
    );
    expect(spoken('Semana, não carregou'), findsOneWidget);
    routines.failing = false;
    await t.tap(spoken('Tentar de novo'));
    await t.pumpAndSettle();
    expect(find.text('Força 3x por semana'), findsOneWidget);
  });

  testPage('without a routine that week nothing was expected: it counts', (t) async {
    await pumpPage(
      t,
      weekRoute,
      routines: const [],
      sessions: Stream.value([dashSession(0, costas)]),
    );
    expect(find.textContaining('/'), findsNothing);
    expect(spoken('1 treino'), findsOneWidget);
  });

  testPage('a workout still open is not done yet, also without the Dashboard', (t) async {
    await seedTrainingDays(t, {1, 2, 5});
    await pumpPage(t, weekRoute, sessions: Stream.value([dashSession(0, peito, open: true)]));
    expect(spoken('0 de 3 treinos'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testPage('everything can be touched and has a name, text at $scale', (t) async {
      await pumpPage(t, weekRoute, textScale: scale, width: 375, height: 1600);
      await expectTouchable(t);
    });
  }
}
