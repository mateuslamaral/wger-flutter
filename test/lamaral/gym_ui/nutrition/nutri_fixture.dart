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

// Sample data for the nutrition screens: a Tuesday (2026-12-29, 13:10) with a plan of four meals. No real values.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/nutrition/models/ingredient.dart';
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/models/meal_item.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_repository.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plans_screen.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../../../test_data/body_weight.dart';
import '../../../features/nutrition/screens/nutritional_plan_screen_test.mocks.dart';
import '../../../helpers/measurement_repository_stubs.dart';
import '../../../helpers/pump_app.dart';
import '../dashboard/dash_fixture.dart' show StubProfile;

const ptBr = Locale('pt', 'BR');

/// On the phone's own clock: the diary counts by local days.
final nutriNow = DateTime(2026, 12, 29, 13, 10);

Ingredient _food(int id, String name, num kcal, num protein, num carbs, num fat, {num fiber = 1}) =>
    Ingredient(
      remoteId: '$id',
      sourceName: 'Exemplo',
      sourceUrl: 'https://example.com/$id',
      id: id,
      code: '$id',
      name: name,
      brand: null,
      created: DateTime(2026),
      energy: kcal.toInt(),
      protein: protein.toDouble(),
      carbohydrates: carbs.toDouble(),
      carbohydratesSugar: carbs / 10,
      fat: fat.toDouble(),
      fatSaturated: fat / 4,
      fiber: fiber.toDouble(),
      sodium: 0.1,
    );

final pao = _food(1, 'Pão integral', 250, 10, 44, 4, fiber: 7);
final ovo = _food(2, 'Ovo mexido', 150, 12, 1, 11, fiber: 0);
final banana = _food(3, 'Banana prata', 98, 1.3, 26, 0.1, fiber: 2);
final arroz = _food(4, 'Arroz branco cozido', 128, 2.5, 28, 0.2);
final feijao = _food(5, 'Feijão-carioca cozido', 76, 4.8, 14, 0.5, fiber: 8);
final frango = _food(6, 'Peito de frango grelhado, sem pele', 159, 32, 0, 2.5, fiber: 0);
final iogurte = _food(7, 'Iogurte natural', 51, 4, 6, 3, fiber: 0);
final aveia = _food(8, 'Aveia em flocos', 394, 14, 67, 8.5, fiber: 9);
final tilapia = _food(9, 'Filé de tilápia assado', 128, 26, 0, 2.7, fiber: 0);
final batata = _food(10, 'Batata-doce cozida', 77, 0.6, 18, 0.1, fiber: 2);

const cafe = 'cafe', almoco = 'almoco', lanche = 'lanche', jantar = 'jantar';
const planId = 'plano';

Meal _meal(String id, String name, TimeOfDay? time, int order, List<(Ingredient, num)> items) =>
    Meal(
      id: id,
      planId: planId,
      name: name,
      time: time,
      order: order,
      mealItems: [
        for (final (food, amount) in items)
          MealItem(
            id: '$id-${food.id}',
            mealId: id,
            ingredientId: food.id,
            amount: amount,
            ingredient: food,
          ),
      ],
    );

List<Meal> nutriMeals() => [
  _meal(cafe, 'Café da manhã', const TimeOfDay(hour: 7, minute: 30), 1, [
    (pao, 100),
    (ovo, 120),
    (banana, 100),
  ]),
  _meal(almoco, 'Almoço', const TimeOfDay(hour: 12, minute: 30), 2, [
    (arroz, 200),
    (feijao, 150),
    (frango, 180),
  ]),
  _meal(lanche, 'Lanche da tarde', const TimeOfDay(hour: 16, minute: 0), 3, [
    (iogurte, 200),
    (aveia, 60),
  ]),
  _meal(jantar, 'Jantar', const TimeOfDay(hour: 20, minute: 0), 4, [
    (tilapia, 200),
    (batata, 250),
  ]),
];

LogItem _log(Ingredient food, num amount, DateTime at, {String? meal, String? comment}) => LogItem(
  id: '${food.id}-${at.day}-${at.hour}',
  planId: planId,
  mealId: meal,
  ingredientId: food.id,
  amount: amount,
  datetime: at,
  ingredient: food,
  comment: comment,
);

/// Breakfast and lunch of today and a banana outside the meals; the six days before, each a little different.
List<LogItem> nutriLogs() => [
  _log(pao, 100, DateTime(2026, 12, 29, 7, 42), meal: cafe),
  _log(ovo, 120, DateTime(2026, 12, 29, 7, 42), meal: cafe),
  _log(banana, 100, DateTime(2026, 12, 29, 10, 5), comment: 'Antes do treino'),
  _log(arroz, 200, DateTime(2026, 12, 29, 12, 36), meal: almoco),
  _log(frango, 180, DateTime(2026, 12, 29, 12, 36), meal: almoco),
  for (var d = 1; d <= 6; d++) ...[
    _log(pao, 100.0 + 10 * d, DateTime(2026, 12, 29 - d, 7, 30), meal: cafe),
    _log(arroz, 300.0 + 40 * d, DateTime(2026, 12, 29 - d, 12, 30), meal: almoco),
    _log(frango, 260, DateTime(2026, 12, 29 - d, 12, 30), meal: almoco),
    _log(aveia, 100.0 + 15 * d, DateTime(2026, 12, 29 - d, 16), meal: lanche),
    _log(tilapia, 220, DateTime(2026, 12, 29 - d, 20), meal: jantar),
    _log(batata, 300, DateTime(2026, 12, 29 - d, 20), meal: jantar),
  ],
];

NutritionalPlan nutriPlan({bool goals = true, bool onlyLogging = false, DateTime? end}) =>
    NutritionalPlan(
      id: planId,
      description: 'Ganho de massa',
      creationDate: DateTime(2026, 12, 9),
      startDate: DateTime.utc(2026, 12, 9),
      endDate: end,
      onlyLogging: onlyLogging,
      goalEnergy: goals ? 2400 : null,
      goalProtein: goals ? 160 : null,
      goalCarbohydrates: goals ? 290 : null,
      goalFat: goals ? 67 : null,
      goalFiber: goals ? 30 : null,
    );

/// An earlier plan, over, without goals or meals of its own.
final nutriOldPlan = NutritionalPlan(
  id: 'antigo',
  description: 'Definição de verão',
  creationDate: DateTime(2026, 9),
  startDate: DateTime.utc(2026, 9),
  endDate: DateTime.utc(2026, 11, 30),
);

/// What was pushed, and everything the screens read and write.
class Nutri {
  final repo = MockNutritionRepository();
  final navigator = GlobalKey<NavigatorState>();
  final pushed = <({String? name, Object? arguments})>[];
  late final ProviderContainer container;
}

List<Override> nutriOverrides(
  Nutri n, {
  List<NutritionalPlan>? plans,
  Stream<List<NutritionalPlan>> Function()? plansFrom,
  List<Meal>? meals,
  Stream<List<Meal>>? mealsFrom,
  List<LogItem>? logs,
  Stream<List<LogItem>>? logsFrom,
  List<num> weights = const [79.2, 79.5, 79.6, 79.9, 80.1, 80.3],
  bool metric = true,
}) {
  when(
    n.repo.watchAllDrift(),
  ).thenAnswer((_) => plansFrom?.call() ?? Stream.value(plans ?? [nutriPlan(), nutriOldPlan]));
  when(
    n.repo.watchAllMealsHydrated(),
  ).thenAnswer((_) => mealsFrom ?? Stream.value(meals ?? nutriMeals()));
  when(
    n.repo.watchAllLogsHydrated(),
  ).thenAnswer((_) => logsFrom ?? Stream.value(logs ?? nutriLogs()));
  final measurements = MockMeasurementRepository();
  stubMeasurementReads(
    measurements,
    [getBodyWeightCategory()],
    {
      testBodyWeightCategoryId: [
        for (final (i, v) in weights.indexed)
          MeasurementEntry(
            id: 'w$i',
            categoryId: testBodyWeightCategoryId,
            value: v,
            date: DateTime(2026, 12, 29 - 4 * (weights.length - 1 - i), 7),
            notes: '',
          ),
      ],
    },
  );
  return [
    networkStatusProvider.overrideWithValue(true),
    nutritionRepositoryProvider.overrideWithValue(n.repo),
    measurementRepositoryProvider.overrideWithValue(measurements),
    userProfileProvider.overrideWith(
      () => StubProfile(UserProfile(id: 1, weightUnitStr: metric ? 'kg' : 'lb')),
    ),
  ];
}

/// [route] with Freya's theme, reached from a page below it. Other nutrition screens open for real; forms are only noted.
Future<Nutri> pumpNutri(
  WidgetTester tester,
  String route, {
  Object? arguments,
  List<Override> Function(Nutri n)? overrides,
  double textScale = 1,
  bool dark = true,
  double width = 393,
  double height = 852,
  Locale locale = ptBr,
  Key? boundary,
  bool settle = true,
}) async {
  setTestViewSize(tester, Size(width, height));
  final n = Nutri();
  n.container = ProviderContainer.test(
    overrides: overrides == null ? nutriOverrides(n) : overrides(n),
  );
  final app =
      (testApp(null, container: n.container) as UncontrolledProviderScope).child as MaterialApp;
  final screens = <String, Widget>{
    NutritionalPlansScreen.routeName: const NutritionalPlansScreen(),
    NutritionalPlanScreen.routeName: const NutritionalPlanScreen(),
    NutritionalDiaryScreen.routeName: const NutritionalDiaryScreen(),
    LogMealsScreen.routeName: const LogMealsScreen(),
    LogMealScreen.routeName: const LogMealScreen(),
  };
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: n.container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: n.navigator,
          locale: locale,
          localizationsDelegates: app.localizationsDelegates,
          supportedLocales: app.supportedLocales,
          theme: freyaTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: app.builder!(context, child),
          ),
          home: const Scaffold(body: Text('home')),
          onGenerateRoute: (settings) {
            n.pushed.add((name: settings.name, arguments: settings.arguments));
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) =>
                  screens[settings.name] ?? Scaffold(body: Text('route ${settings.name}')),
            );
          },
        ),
      ),
    ),
  );
  n.navigator.currentState!.pushNamed(route, arguments: arguments);
  if (settle) {
    await tester.pumpAndSettle();
  }
  return n;
}

/// The title of the form that was opened last.
String? lastForm(Nutri n) => switch (n.pushed.last) {
  (name: FormScreen.routeName, arguments: final FormScreenArguments a) => a.title,
  _ => null,
};

/// A test on the fixed clock.
void testNutri(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) => withClock(Clock.fixed(nutriNow), () => body(tester)));
