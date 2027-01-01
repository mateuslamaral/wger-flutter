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

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plans_screen.dart';

import '../finders.dart';
import '../freya_a11y.dart';
import 'nutri_fixture.dart';

const _route = NutritionalPlanScreen.routeName;

void main() {
  Future<Nutri> open(
    WidgetTester t, {
    double height = 3000,
    Object? plan = planId,
    bool settle = true,
    dynamic Function(Nutri n)? overrides,
  }) => pumpNutri(
    t,
    _route,
    arguments: plan,
    height: height,
    settle: settle,
    overrides: overrides == null ? null : (n) => overrides(n),
  );

  testNutri('today against the goals, and the average of seven days', (t) async {
    await open(t);
    expect(spoken('1.070 de 2.400~kcal'), findsWidgets);
    expect(spoken('88 de 160~g'), findsOneWidget);
    await t.tap(find.text('Média 7 dias'));
    await t.pumpAndSettle();
    expect(spoken('2.234 de 2.400~kcal'), findsOneWidget);
    expect(spoken('88 de 160~g'), findsNothing);
  });

  testNutri('without goals the sums stand alone', (t) async {
    await open(
      t,
      overrides: (n) => nutriOverrides(n, plans: [nutriPlan(goals: false)], meals: []),
    );
    expect(find.textContaining('1.070\u00A0kcal'), findsWidgets);
    expect(find.textContaining('/'), findsNothing);
    expect(find.text('Metas'), findsNothing);
  });

  testNutri('the buttons log a meal and a food', (t) async {
    final n = await open(t);
    await t.tap(find.text('Refeição'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, LogMealsScreen.routeName);
    expect((n.pushed.last.arguments! as NutritionalPlan).id, planId);
    n.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.text('Alimento'));
    await t.pumpAndSettle();
    expect(lastForm(n), 'Registrar alimento');
  });

  testNutri('a plan that only logs has no meals to log or add', (t) async {
    await open(
      t,
      overrides: (n) => nutriOverrides(n, plans: [nutriPlan(onlyLogging: true)], meals: []),
    );
    expect(find.text('Refeição'), findsNothing);
    expect(find.text('Alimento'), findsOneWidget);
    expect(find.text('Sem refeições'), findsNothing);
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    expect(find.text('Adicionar refeição'), findsNothing);
    expect(find.text('Editar plano'), findsOneWidget);
  });

  testNutri('a plan still without meals offers the first', (t) async {
    final n = await open(
      t,
      overrides: (n) => nutriOverrides(n, plans: [nutriPlan()], meals: [], logs: []),
    );
    expect(find.text('Sem refeições'), findsOneWidget);
    await t.tap(find.text('Refeição'));
    await t.pumpAndSettle();
    expect(lastForm(n), 'Adicionar refeição');
  });

  testNutri('the menu adds a meal and edits the plan', (t) async {
    final n = await open(t);
    for (final name in ['Adicionar refeição', 'Editar plano']) {
      await t.tap(find.byTooltip('Mais'));
      await t.pumpAndSettle();
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(lastForm(n), name);
      n.navigator.currentState!.pop();
      await t.pumpAndSettle();
    }
  });

  testNutri('deleting the plan asks first and goes back to the list', (t) async {
    final plans = StreamController<List<NutritionalPlan>>();
    addTearDown(plans.close);
    plans.add([nutriPlan(), nutriOldPlan]);
    final n = await pumpNutri(
      t,
      NutritionalPlansScreen.routeName,
      overrides: (n) => nutriOverrides(n, plansFrom: () => plans.stream),
    );
    when(n.repo.deleteLocalDrift(any)).thenAnswer((_) async => plans.add([nutriOldPlan]));
    await t.tap(find.text('Ganho de massa'));
    await t.pumpAndSettle();
    Future<void> ask() async {
      await t.tap(find.byTooltip('Mais'));
      await t.pumpAndSettle();
      await t.tap(find.text('Excluir plano'));
      await t.pumpAndSettle();
    }

    await ask();
    await t.tap(find.byKey(const ValueKey('cancel-button')));
    await t.pumpAndSettle();
    verifyNever(n.repo.deleteLocalDrift(any));
    await ask();
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(n.repo.deleteLocalDrift(planId)).called(1);
    // The list, not what is below it
    expect(find.text('Definição de verão'), findsOneWidget);
    expect(find.text('home'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('a plan that is gone closes its page', (t) async {
    await open(t, plan: 'gone');
    expect(find.text('home'), findsOneWidget);
  });

  testNutri('while loading the page waits, and a failed load can be tried again', (t) async {
    var fails = true;
    await open(
      t,
      overrides: (n) => nutriOverrides(
        n,
        plansFrom: () => fails ? Stream.error(StateError('x')) : Stream.value([nutriPlan()]),
      ),
    );
    expect(find.text('Não carregou'), findsOneWidget);
    fails = false;
    await t.tap(freyaIcon(Icons.refresh_rounded));
    await t.pumpAndSettle();
    expect(find.text('Ganho de massa'), findsOneWidget);
  });

  testNutri('what was eaten outside the meals has a card', (t) async {
    await open(t);
    expect(find.text('Fora das refeições'), findsOneWidget);
  });

  testNutri('what was logged for a deleted meal is there too', (t) async {
    await open(
      t,
      overrides: (n) => nutriOverrides(n, meals: nutriMeals()..removeWhere((m) => m.id == almoco)),
    );
    // The banana's 98 and the lunch's 542
    expect(find.text('640\u00A0kcal'), findsOneWidget);
  });

  testNutri('days of another year say which', (t) async {
    final last = nutriLogs().first.copyWith(id: 'old', datetime: DateTime(2025, 12, 28, 8));
    final n = await open(t, overrides: (n) => nutriOverrides(n, logs: [nutriLogs().first, last]));
    await t.tap(find.text('Dom, 28 dez 2025'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, NutritionalDiaryScreen.routeName);
    expect(find.text('Dom, 28 dez 2025'), findsOneWidget);
  });

  testNutri('with nothing eaten outside the meals there is no such card', (t) async {
    await open(
      t,
      overrides: (n) => nutriOverrides(
        n,
        logs: [
          for (final l in nutriLogs())
            if (l.mealId != null) l,
        ],
      ),
    );
    expect(find.text('Fora das refeições'), findsNothing);
  });

  testNutri('the days: newest first, seven of them, the rest on request', (t) async {
    final more = [
      ...nutriLogs(),
      for (var d = 1; d <= 3; d++)
        nutriLogs().first.copyWith(id: 'old$d', datetime: DateTime(2026, 12, 20 - d, 8)),
    ];
    final n = await open(t, overrides: (n) => nutriOverrides(n, logs: more));
    final days = ['Seg, 28 dez', 'Dom, 27 dez', 'Qua, 23 dez'];
    final tops = [for (final d in days) t.getTopLeft(find.text(d)).dy];
    expect(tops, [...tops]..sort());
    expect(find.text('Sáb, 19 dez'), findsNothing);
    await t.tap(find.text('Ver os 10 dias'));
    await t.pumpAndSettle();
    expect(find.text('Sáb, 19 dez'), findsOneWidget);
    expect(find.text('Ver os 10 dias'), findsNothing);
    await t.tap(find.text('Seg, 28 dez'));
    await t.pumpAndSettle();
    final args = n.pushed.last.arguments! as NutritionalDiaryArguments;
    expect(n.pushed.last.name, NutritionalDiaryScreen.routeName);
    expect((args.plan.id, args.date), (planId, DateTime(2026, 12, 28)));
  });

  testNutri('the goals unfold: share of the energy and grams per kilo', (t) async {
    await open(t);
    expect(find.text('27\u00A0%'), findsNothing);
    await t.tap(find.text('Metas'));
    await t.pumpAndSettle();
    expect(spoken('27 % da energia'), findsOneWidget);
    expect(spoken('2 g por quilo de peso'), findsOneWidget);
    // Goals nobody set are not listed
    expect(find.text('Sódio'), findsNothing);
  });

  testNutri('without a weight there are no grams per kilo', (t) async {
    await open(t, overrides: (n) => nutriOverrides(n, weights: []));
    await t.tap(find.text('Metas'));
    await t.pumpAndSettle();
    expect(spoken('27 % da energia'), findsOneWidget);
    expect(find.textContaining('g/kg'), findsNothing);
  });

  for (final (scale, width) in [(1.0, 393.0), (2.0, 375.0), (2.0, 320.0), (3.1, 375.0)]) {
    testNutri('fits at $scale on $width', (t) async {
      await pumpNutri(t, _route, arguments: planId, textScale: scale, width: width, height: 8000);
      await t.tap(freyaIcon(Icons.expand_more_rounded).first);
      await t.pumpAndSettle();
      await t.tap(freyaIcon(Icons.expand_more_rounded).last);
      await t.pumpAndSettle();
      await t.tap(freyaIcon(Icons.edit_rounded));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await expectTouchable(t);
    });
  }
}
