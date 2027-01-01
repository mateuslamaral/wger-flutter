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
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../finders.dart';
import '../freya_a11y.dart';
import 'nutri_fixture.dart';

void main() {
  Future<Nutri> open(
    WidgetTester t, {
    Meal? meal,
    bool popTwice = false,
    double scale = 1,
    double width = 393,
    double height = 852,
  }) => pumpNutri(
    t,
    LogMealScreen.routeName,
    arguments: LogMealArguments(meal ?? nutriMeals()[1], popTwice),
    textScale: scale,
    width: width,
    height: height,
  );

  /// Breakfast with [amount] g of bread and the rest as it is.
  Meal bread(num amount) {
    final m = nutriMeals().first;
    return m.copyWith(
      mealItems: [
        m.mealItems.first.copyWith(amount: amount),
        ...m.mealItems.skip(1),
      ],
    );
  }

  final button = find.widgetWithText(FreyaPrimaryButton, 'Registrar');
  bool enabled(WidgetTester t) => t.widget<FreyaPrimaryButton>(button).onPressed != null;

  List<LogItem> logged(Nutri n) =>
      verify(n.repo.addLogLocalDrift(captureAny)).captured.cast<LogItem>();

  testNutri('logs the meal as planned, now', (t) async {
    final n = await open(t);
    expect(find.textContaining('656'), findsWidgets);
    await t.tap(button);
    await t.pumpAndSettle();
    final logs = logged(n);
    expect([for (final l in logs) (l.ingredientId, l.amount)], [(4, 200), (5, 150), (6, 180)]);
    for (final l in logs) {
      expect((l.planId, l.mealId), (planId, almoco));
      expect(l.datetime.isAtSameMomentAs(nutriNow), isTrue);
    }
    expect(find.text('home'), findsOneWidget);
    expect(find.text('Refeição registrada no diário'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('a portion scales every food, to two decimals', (t) async {
    final n = await open(t, meal: bread(33.33));
    await t.tap(find.byTooltip('Diminuir Porção'));
    await t.pumpAndSettle();
    expect(find.text('95\u00A0%'), findsOneWidget);
    expect(find.text('31,66\u00A0g'), findsOneWidget);
    await t.tap(button);
    await t.pumpAndSettle();
    expect([for (final l in logged(n)) l.amount], [31.66, 114, 95]);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('the slider goes from 5 to 150 percent, and so do the buttons', (t) async {
    await open(t);
    await t.drag(find.byType(Slider), const Offset(400, 0));
    await t.pumpAndSettle();
    expect(find.text('150\u00A0%'), findsOneWidget);
    await t.tap(find.byTooltip('Aumentar Porção'));
    await t.pumpAndSettle();
    expect(find.text('150\u00A0%'), findsOneWidget);
    await t.drag(find.byType(Slider), const Offset(-400, 0));
    await t.pumpAndSettle();
    expect(find.text('5\u00A0%'), findsOneWidget);
    await t.tap(find.byTooltip('Diminuir Porção'));
    await t.pumpAndSettle();
    expect(find.text('5\u00A0%'), findsOneWidget);
  });

  testNutri('an amount the server refuses is named, and cannot be logged', (t) async {
    await open(t, meal: bread(980));
    expect(enabled(t), isTrue);
    await t.tap(find.byTooltip('Aumentar Porção'));
    await t.pumpAndSettle();
    expect(find.text('Insira um valor entre 1 e 1000'), findsOneWidget);
    expect(enabled(t), isFalse);

    await open(t, meal: bread(1));
    expect(enabled(t), isTrue);
    await t.tap(find.byTooltip('Diminuir Porção'));
    await t.pumpAndSettle();
    expect(enabled(t), isFalse);
  });

  testNutri('a chosen time is logged, on the chosen day', (t) async {
    final n = await open(t);
    await t.tap(find.byKey(const ValueKey('field-date')));
    await t.pumpAndSettle();
    await t.tap(find.text('27'));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    expect(logged(n).first.datetime.isAtSameMomentAs(DateTime(2026, 12, 27, 13, 10)), isTrue);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('saving once: the button waits, and a failure stays on the page', (t) async {
    final n = await open(t);
    final saving = Completer<void>();
    when(n.repo.addLogLocalDrift(any)).thenAnswer((_) => saving.future);
    await t.tap(button);
    await t.pump();
    expect(enabled(t), isFalse);
    saving.completeError(StateError('disk full'));
    await t.pumpAndSettle();
    final toast = find.text('Não salvou. Tente de novo.');
    expect(toast, findsOneWidget);
    // Above the button, not over it
    expect(t.getBottomLeft(toast).dy, lessThan(t.getTopLeft(button).dy));
    expect(find.text('Almoço'), findsOneWidget);
    expect(enabled(t), isTrue);
    await t.pump(const Duration(seconds: 10));
  });

  testNutri('a save that fails halfway: trying again logs only the rest', (t) async {
    final n = await open(t);
    final saved = <int>[];
    var full = true;
    when(n.repo.addLogLocalDrift(any)).thenAnswer((i) async {
      final log = i.positionalArguments[0] as LogItem;
      if (full && saved.length == 1) {
        throw StateError('disk full');
      }
      saved.add(log.ingredientId);
    });
    await t.tap(button);
    await t.pumpAndSettle();
    expect(saved, [4]);
    // The rest goes in at the same portion
    expect(t.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    expect(find.byTooltip('Aumentar Porção'), findsNothing);
    expect(find.byTooltip('Diminuir Porção'), findsNothing);
    full = false;
    await t.pump(const Duration(seconds: 10));
    await t.tap(button);
    await t.pumpAndSettle();
    expect(saved, [4, 5, 6]);
    expect(find.text('home'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('a meal without foods has nothing to log', (t) async {
    await open(t, meal: nutriMeals().first.copyWith(mealItems: []));
    expect(find.text('Sem alimentos'), findsOneWidget);
    expect(button, findsNothing);
  });

  for (final (scale, width, height) in [
    (1.0, 375.0, 667.0),
    (2.0, 375.0, 667.0),
    (2.0, 320.0, 568.0),
    (3.1, 375.0, 667.0),
  ]) {
    testNutri('fits at $scale on $width', (t) async {
      await open(t, scale: scale, width: width, height: height);
      expect(t.takeException(), isNull);
      await expectTouchable(t);
      // In reach without scrolling
      expect(t.getBottomLeft(button).dy, lessThan(height));
    });
  }

  group('which meal', () {
    Future<Nutri> choose(WidgetTester t, {double scale = 1, List<Meal>? meals}) => pumpNutri(
      t,
      LogMealsScreen.routeName,
      arguments: nutriPlan().copyWith(meals: meals ?? nutriMeals(), diaryEntries: nutriLogs()),
      textScale: scale,
      height: 2000,
      overrides: (n) => nutriOverrides(n, meals: meals),
    );

    testNutri('each meal opens its page; logged, both close', (t) async {
      await choose(t);
      expect(spoken('Registrado hoje'), findsNWidgets(2));
      await t.tap(find.text('Jantar'));
      await t.pumpAndSettle();
      expect(button, findsOneWidget);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
    });

    testNutri('the link opens the plan', (t) async {
      final n = await choose(t);
      await t.tap(find.text('Ver plano'));
      await t.pumpAndSettle();
      expect(n.pushed.last, (name: NutritionalPlanScreen.routeName, arguments: planId));
    });

    testNutri('no meals: says so and leads to the plan', (t) async {
      final n = await choose(t, meals: []);
      expect(find.text('Sem refeições'), findsOneWidget);
      await t.tap(find.text('Ver plano'));
      await t.pumpAndSettle();
      expect(n.pushed.last.name, NutritionalPlanScreen.routeName);
    });

    testNutri('fits big text, and a finger', (t) async {
      await choose(t, scale: 3.1);
      expect(t.takeException(), isNull);
      await expectTouchable(t);
    });
  });
}
