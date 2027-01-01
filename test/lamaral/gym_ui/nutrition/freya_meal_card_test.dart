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
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/widgets/ingredient_dialogs.dart';
import 'package:wger/lamaral/gym_ui/nutrition/freya_meal_card.dart';

import '../finders.dart';
import '../freya_a11y.dart';
import 'nutri_fixture.dart';

void main() {
  Future<Nutri> open(WidgetTester t, {List<String>? unfold, dynamic meals}) async {
    final n = await pumpNutri(
      t,
      NutritionalPlanScreen.routeName,
      arguments: planId,
      height: 4000,
      overrides: (n) => nutriOverrides(n, meals: meals),
    );
    for (final name in unfold ?? const <String>[]) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }
    return n;
  }

  Finder card(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(FreyaMealCard));
  Finder within(String name, Finder what) => find.descendant(of: card(name), matching: what);

  testNutri('a meal shows its time and today against what is planned', (t) async {
    await open(t);
    expect(within('Café da manhã', find.text('07:30')), findsOneWidget);
    expect(within('Café da manhã', spoken('430 de 528~kcal')), findsOneWidget);
    expect(within('Lanche da tarde', spoken('0 de 338~kcal')), findsOneWidget);
  });

  testNutri('the check means something of it was logged today', (t) async {
    await open(t);
    final check = spoken('Registrado hoje');
    expect(within('Café da manhã', check), findsOneWidget);
    expect(within('Jantar', check), findsNothing);
    expect(within('Fora das refeições', check), findsNothing);
  });

  testNutri('"+" logs the meal and comes back to the plan', (t) async {
    final n = await open(t);
    expect(tappableNames(t), contains('Registrar Jantar'));
    await t.tap(find.byTooltip('Registrar Jantar'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, LogMealScreen.routeName);
    final args = n.pushed.last.arguments! as LogMealArguments;
    expect((args.meal.id, args.popTwice), (jantar, false));
  });

  testNutri('unfolded: what is planned, then what was logged, with its time', (t) async {
    await open(t);
    expect(find.text('Pão integral'), findsNothing);
    await t.tap(find.text('Café da manhã'));
    await t.pumpAndSettle();
    // Planned and logged
    expect(find.text('Pão integral'), findsNWidgets(2));
    expect(find.text('Banana prata'), findsOneWidget);
    expect(find.text('07:42'), findsNWidgets(2));
    await t.tap(find.text('Café da manhã'));
    await t.pumpAndSettle();
    expect(find.text('Pão integral'), findsNothing);
  });

  testNutri('outside the meals there is nothing to log or edit', (t) async {
    await open(t, unfold: ['Fora das refeições']);
    expect(within('Fora das refeições', find.text('Antes do treino')), findsOneWidget);
    expect(within('Fora das refeições', freyaIcon(Icons.add_rounded)), findsNothing);
    expect(within('Fora das refeições', freyaIcon(Icons.edit_rounded)), findsNothing);
  });

  testNutri('the bins come with the pencil and go with the check', (t) async {
    final n = await open(t, unfold: ['Café da manhã']);
    expect(find.byTooltip('Excluir Pão integral'), findsNothing);
    await t.tap(find.byTooltip('Editar Café da manhã'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Excluir Pão integral'));
    await t.pumpAndSettle();
    verifyNever(n.repo.deleteMealItemLocalDrift(any));
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(n.repo.deleteMealItemLocalDrift('cafe-1')).called(1);
    await t.tap(find.byTooltip('Pronto'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Excluir Pão integral'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('editing adds a food, changes the name and time, deletes the meal', (t) async {
    final n = await open(t, unfold: ['Jantar']);
    await t.tap(find.byTooltip('Editar Jantar'));
    await t.pumpAndSettle();
    for (final name in ['Adicionar alimento', 'Nome e hora']) {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
      expect(lastForm(n), name);
      n.navigator.currentState!.pop();
      await t.pumpAndSettle();
    }
    await t.tap(find.text('Excluir refeição'));
    await t.pumpAndSettle();
    verifyNever(n.repo.deleteMealLocalDrift(any));
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(n.repo.deleteMealLocalDrift(jantar)).called(1);
    await t.pump(const Duration(seconds: 5));
  });

  for (final what in ['Excluir Filé de tilápia assado', 'Excluir refeição']) {
    testNutri('$what: a sync takes it away while the question is open', (t) async {
      final meals = StreamController<List<Meal>>();
      addTearDown(meals.close);
      meals.add(nutriMeals());
      final n = await pumpNutri(
        t,
        NutritionalPlanScreen.routeName,
        arguments: planId,
        height: 4000,
        overrides: (n) => nutriOverrides(n, mealsFrom: meals.stream),
      );
      await t.tap(find.text('Jantar'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Editar Jantar'));
      await t.pumpAndSettle();
      await t.tap(what == 'Excluir refeição' ? find.text(what) : find.byTooltip(what));
      await t.pumpAndSettle();
      meals.add(nutriMeals()..removeLast());
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('delete-button')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      if (what == 'Excluir refeição') {
        verify(n.repo.deleteMealLocalDrift(jantar)).called(1);
      } else {
        verify(n.repo.deleteMealItemLocalDrift('jantar-9')).called(1);
      }
    });
  }

  testNutri('while the plan is edited, no "+" that logs', (t) async {
    await open(t, unfold: ['Jantar']);
    expect(find.byTooltip('Registrar Jantar'), findsOneWidget);
    await t.tap(find.byTooltip('Editar Jantar'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Registrar Jantar'), findsNothing);
  });

  testNutri('unfolded, the meal has its sum, and a food opens all about it', (t) async {
    await open(t, unfold: ['Jantar']);
    expect(spoken('54 g de proteína, 45 g de carboidratos, 6 g de gordura'), findsOneWidget);
    await t.tap(find.text('Filé de tilápia assado'));
    await t.pumpAndSettle();
    expect(find.byType(IngredientDetailsDialog), findsOneWidget);
  });

  testNutri('a meal without a name is called a meal', (t) async {
    final n = await open(
      t,
      meals: [
        for (final m in nutriMeals())
          if (m.id == jantar) m.copyWith(name: '') else m,
      ],
    );
    await t.tap(find.byTooltip('Registrar Refeição'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, LogMealScreen.routeName);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('Refeição')),
      findsOneWidget,
    );
  });

  testNutri('a meal still without foods says so, and has no bar', (t) async {
    await open(
      t,
      unfold: ['Jantar'],
      meals: [
        for (final m in nutriMeals())
          if (m.id == jantar) m.copyWith(mealItems: []) else m,
      ],
    );
    expect(find.text('Sem alimentos'), findsOneWidget);
    expect(within('Jantar', find.text('0\u00A0kcal')), findsOneWidget);
  });

  testNutri('a food that is not synced yet has a placeholder', (t) async {
    await open(
      t,
      unfold: ['Jantar'],
      meals: [
        for (final m in nutriMeals())
          if (m.id == jantar)
            m.copyWith(mealItems: [m.mealItems.first.copyWith(ingredient: null)])
          else
            m,
      ],
    );
    expect(find.text('…'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
