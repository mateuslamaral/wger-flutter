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
import 'package:wger/core/form_screen.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/screens/measurement_categories_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/trophies/screens/trophy_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';

import '../../../../test_data/body_weight.dart';
import '../../reminders/helpers.dart' hide routine;
import '../finders.dart';
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  Future<void> tapAndBack(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
  }

  group('food', () {
    Future<Dash> pump(WidgetTester tester, NutritionalPlan plan) => pumpDash(
      tester,
      cards: [DashboardWidget.nutrition],
      overrides: dashOverrides(
        nutrition: () => Stream.value(NutritionState(plans: [plan])),
      ),
    );

    testDash('what is left, and the bars', (tester) async {
      await pump(tester, dashPlan());
      expect(find.text('1.448 /\u00A02.400\u00A0kcal'), findsOneWidget);
      expect(find.text('87 /\u00A0160\u00A0g'), findsOneWidget);
      expect(find.textContaining('Faltam'), findsNothing);
      final bars = tester.widgetList<FreyaBar>(find.byType(FreyaBar)).map((b) => b.value).toList();
      expect(bars, [closeTo(1448 / 2400, 1e-6), closeTo(86.88 / 160, 1e-6)]);
    });

    testDash('over the goal: the numbers say so, the bar is full', (tester) async {
      await pump(tester, dashPlan(grams: 2500));
      expect(find.text('2.500 /\u00A02.400\u00A0kcal'), findsOneWidget);
      expect(spoken('2.500 de 2.400~kcal'), findsOneWidget);
    });

    testDash('exactly the goal', (tester) async {
      await pump(tester, dashPlan(grams: 2400));
      expect(find.text('2.400 /\u00A02.400\u00A0kcal'), findsOneWidget);
    });

    testDash('without goals only what was eaten', (tester) async {
      await pump(tester, dashPlan(goals: false));
      expect(find.text('1.448\u00A0kcal'), findsOneWidget);
      expect(find.byType(FreyaBar), findsNothing);
    });

    testDash('its three ways on', (tester) async {
      final plan = dashPlan();
      final dash = await pump(tester, plan);
      await tapAndBack(tester, spoken(RegExp('^Nutrição')));
      await tapAndBack(tester, find.text('Refeição'));
      await tapAndBack(tester, find.text('Alimento'));
      expect(dash.pushed.map((p) => p.name), [
        NutritionalPlanScreen.routeName,
        LogMealsScreen.routeName,
        FormScreen.routeName,
      ]);
      expect(dash.pushed[0].arguments, plan.id);
      expect(dash.pushed[1].arguments, same(plan));
      // The ingredient form scrolls its suggestions itself.
      expect((dash.pushed[2].arguments! as FormScreenArguments).hasListView, isTrue);
    });
  });

  testDash('food that fails to load can be tried again', (tester) async {
    var tries = 0;
    await pumpDash(
      tester,
      cards: [DashboardWidget.nutrition],
      overrides: dashOverrides(
        nutrition: () => tries++ == 0
            ? Stream.error(StateError('no'))
            : Stream.value(NutritionState(plans: [dashPlan()])),
      ),
    );
    await tester.tap(spoken('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(find.text('1.448 /\u00A02.400\u00A0kcal'), findsOneWidget);
  });

  group('weight', () {
    Future<Dash> pump(
      WidgetTester tester, {
      List<MeasurementEntry>? entries,
      bool metric = true,
    }) => pumpDash(
      tester,
      cards: [DashboardWidget.weight],
      overrides: dashOverrides(
        metric: metric,
        entries: entries == null ? null : {testBodyWeightCategoryId: entries},
      ),
    );
    MeasurementEntry entry(num value, DateTime date) => MeasurementEntry(
      id: '$date',
      categoryId: testBodyWeightCategoryId,
      value: value,
      date: date,
      notes: '',
    );
    String numberShown(WidgetTester tester) => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((w) => w.text.toPlainText())
        .firstWhere((s) => s.contains('kg') || s.contains('lb'));

    testDash('the newest, and the change over 30 days only', (tester) async {
      final dash = await pump(tester);
      expect(numberShown(tester), startsWith('80'));
      // From 80,6; the 90 is 36 days old.
      expect(find.text('−0,6\u00A0kg   30\u00A0d'), findsOneWidget);
      await tapAndBack(tester, spoken('Peso'));
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byTooltip('Registrar Peso')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
      await tapAndBack(tester, find.byTooltip('Registrar Peso'));
      expect(dash.pushed.map((p) => p.name), [WeightScreen.routeName, FormScreen.routeName]);
    });

    testDash('in pounds for a pound profile', (tester) async {
      await pump(tester, metric: false);
      expect(numberShown(tester), startsWith('176,4'));
      expect(find.text('−1,3\u00A0lb   30\u00A0d'), findsOneWidget);
    });

    testDash('a single entry says when', (tester) async {
      await pump(tester, entries: [entry(80, DateTime(2026, 12, 28, 23, 59))]);
      expect(find.text('1\u00A0d'), findsOneWidget);
      expect(tester.widgetList(find.byType(FreyaSpark)), isEmpty);
    });

    testDash('a shorter span is named as it is; twice on one day is none', (tester) async {
      await pump(
        tester,
        entries: [entry(80.5, DateTime(2026, 12, 27, 23)), entry(80, DateTime(2026, 12, 29, 1))],
      );
      expect(find.text('−0,5\u00A0kg   2\u00A0d'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        entries: [entry(80.5, DateTime(2026, 12, 29, 7)), entry(80, DateTime(2026, 12, 29, 9))],
      );
      expect(find.text('hoje'), findsOneWidget);
    });

    testDash('no change', (tester) async {
      await pump(
        tester,
        entries: [entry(80, DateTime(2026, 12, 20)), entry(80.02, DateTime(2026, 12, 28))],
      );
      expect(find.text('=   8\u00A0d'), findsOneWidget);
    });
  });

  group('measurements', () {
    Future<Dash> pump(WidgetTester tester, {List<MeasurementCategory>? categories}) => pumpDash(
      tester,
      cards: [DashboardWidget.measurements],
      overrides: dashOverrides(categories: categories),
    );

    testDash("the first three in the user's order; weight is not one", (tester) async {
      final dash = await pump(tester);
      for (final name in ['Cintura', 'Sono', 'Pressão']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text('Passos'), findsNothing);
      expect(find.text('Sistólica'), findsNothing);
      expect(find.text('Weight'), findsNothing);
      expect(find.textContaining('118/76', findRichText: true), findsOneWidget);
      await tapAndBack(tester, find.text('4'));
      await tapAndBack(tester, find.text('Sono'));
      await tapAndBack(tester, find.byTooltip('Registrar Cintura'));
      expect(dash.pushed.map((p) => p.name), [
        MeasurementCategoriesScreen.routeName,
        MeasurementEntriesScreen.routeName,
        FormScreen.routeName,
      ]);
      expect(dash.pushed[1].arguments, sono);
    });

    testDash('a calculated one has no "+"; without a value it says so', (tester) async {
      await pump(
        tester,
        categories: [
          MeasurementCategory(id: 'x', name: 'IMC', unit: '', dynamicType: 'bmi'),
          MeasurementCategory(id: 'y', name: 'Braço', unit: 'cm'),
        ],
      );
      expect(find.byTooltip('Registrar IMC'), findsNothing);
      expect(find.byTooltip('Registrar Braço'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Nenhuma medida')), findsNWidgets(2));
    });
  });

  group('trophies', () {
    testDash('the newest, personal records left out', (tester) async {
      final dash = await pumpDash(tester, cards: [DashboardWidget.trophies]);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Semana completa'), findsOneWidget);
      expect(find.text('22 dez'), findsOneWidget);
      expect(spoken(RegExp(r'^terça-feira, 22 de dezembro$')), findsOneWidget);
      await tapAndBack(tester, spoken('Troféus'));
      expect(dash.pushed.single.name, TrophyScreen.routeName);
    });

    testDash('offline without any: not "none yet"', (tester) async {
      await pumpDash(
        tester,
        cards: [DashboardWidget.trophies],
        overrides: dashOverrides(trophies: [], online: false),
      );
      expect(spoken('Nenhum troféu'), findsNothing);
      expect(spoken('Sem internet'), findsOneWidget);
    });
  });

  testDash('dates in words', (tester) async {
    await pumpDash(tester, cards: const []);
    final context = tester.element(find.byType(Scaffold));
    expect(
      [
        for (final d in [
          DateTime(2026, 12, 29, 23),
          DateTime(2026, 12, 28),
          DateTime(2026, 11, 29),
          DateTime(2026, 11, 28),
          DateTime(2025, 5, 3),
        ])
          freyaAgo(context, d),
      ],
      ['hoje', 'ontem', 'há 30 dias', 'em 28 de novembro', 'em 3 de maio de 2025'],
    );
    expect(
      [
        for (final n in [0, 1, 6, 7]) freyaDayFrom(context, dashDay(n), dashToday),
      ],
      ['hoje', 'amanhã', 'seg', '5 jan'],
    );
    expect(
      [
        for (final n in [1, 6, 7]) freyaDayFrom(context, dashDay(n), dashToday, spoken: true),
      ],
      ['amanhã', 'segunda-feira', 'terça-feira, 5 de janeiro'],
    );
    expect(
      [
        for (final d in [
          DateTime(2026, 12, 29, 23),
          DateTime(2026, 12, 28),
          DateTime(2026, 11, 29),
          DateTime(2026, 11, 28),
          DateTime(2025, 5, 3),
        ])
          freyaShortAgo(context, d),
      ],
      ['hoje', '1\u00A0d', '30\u00A0d', '28 nov', '3 mai 2025'],
    );
  });
}
