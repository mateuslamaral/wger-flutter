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
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/screens/ingredients_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plans_screen.dart';

import '../finders.dart';
import '../freya_a11y.dart';
import 'nutri_fixture.dart';

const _route = NutritionalPlansScreen.routeName;

void main() {
  testNutri('a plan has its name, dates and weight change, and opens', (t) async {
    final n = await pumpNutri(t, _route);
    expect(find.text('Ganho de massa'), findsOneWidget);
    expect(find.text('desde 9~dez'.replaceAll('~', ' ')), findsOneWidget);
    expect(find.text('1 set – 30 nov'), findsOneWidget);
    expect(spoken('Peso: +1,0~kg no período'), findsOneWidget);
    await t.tap(find.text('Ganho de massa'));
    await t.pumpAndSettle();
    expect(n.pushed.last, (name: NutritionalPlanScreen.routeName, arguments: planId));
  });

  testNutri('the line with its dates opens the plan too', (t) async {
    final n = await pumpNutri(t, _route);
    await t.tap(find.text('1 set – 30 nov'));
    await t.pumpAndSettle();
    expect(n.pushed.last, (name: NutritionalPlanScreen.routeName, arguments: nutriOldPlan.id));
  });

  testNutri('a plan without a name is called a plan', (t) async {
    await pumpNutri(
      t,
      _route,
      overrides: (n) => nutriOverrides(
        n,
        plans: [
          NutritionalPlan(
            id: 'x',
            description: '',
            creationDate: DateTime(2026, 12),
            startDate: DateTime.utc(2026, 12),
          ),
        ],
      ),
    );
    expect(find.text('Plano nutricional'), findsOneWidget);
  });

  testNutri('the title bar opens the foods and a new plan', (t) async {
    final n = await pumpNutri(t, _route);
    await t.tap(find.byTooltip('Alimentos'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, IngredientsScreen.routeName);
    n.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(freyaIcon(Icons.add_rounded));
    await t.pumpAndSettle();
    expect(lastForm(n), 'Novo plano nutricional');
  });

  testNutri('no plans: says so and offers one', (t) async {
    final n = await pumpNutri(t, _route, overrides: (n) => nutriOverrides(n, plans: []));
    expect(find.text('Sem plano'), findsOneWidget);
    await t.tap(find.text('Plano'));
    await t.pumpAndSettle();
    expect(lastForm(n), 'Novo plano nutricional');
  });

  testNutri('while loading it does not claim there are none', (t) async {
    final never = StreamController<List<NutritionalPlan>>();
    addTearDown(never.close);
    await pumpNutri(
      t,
      _route,
      overrides: (n) => nutriOverrides(n, plansFrom: () => never.stream),
      settle: false,
    );
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Sem plano'), findsNothing);
    expect(find.text('Não carregou'), findsNothing);
  });

  testNutri('a failed load can be tried again', (t) async {
    var fails = true;
    await pumpNutri(
      t,
      _route,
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

  testNutri('fits big text, and a finger', (t) async {
    await pumpNutri(t, _route, textScale: 2, width: 320, height: 568);
    expect(t.takeException(), isNull);
    await expectTouchable(t);
  });
}
