// Scratch (spike/screens): nutrition screens.
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/ingredient_repository.dart';
import 'package:wger/features/nutrition/providers/nutrition_repository.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plans_screen.dart';

import '../../../test_data/body_weight.dart';
import '../../../test_data/nutritional_plans.dart';
import '../../../test_data/screenshots/nutrition.dart';
import '../../../test_data/screenshots/weight.dart';
import '../../features/nutrition/screens/nutritional_plans_screen_test.mocks.dart';
import '../../helpers/fake_auth_environment.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/measurement_repository_stubs.dart';
import '../../helpers/pump_app.dart';
import '../../screenshots/screenshots_05_nutritional_plan.dart';
import 'shot.dart';

void main() {
  installFakeConnectivity();
  installFakeAuthEnvironment();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  MockNutritionRepository repoWith(List<NutritionalPlan> plans) {
    final repo = MockNutritionRepository();
    when(repo.watchAllDrift()).thenAnswer((_) => Stream.value(plans));
    when(repo.watchAllMealsHydrated()).thenAnswer((_) => Stream.value([for (final p in plans) ...p.meals]));
    when(repo.watchAllLogsHydrated()).thenAnswer((_) => Stream.value([for (final p in plans) ...p.diaryEntries]));
    return repo;
  }

  List<Override> overrides(MockNutritionRepository repo) {
    final ing = MockIngredientRepository();
    when(ing.getById(any)).thenAnswer((_) async => null);
    final meas = MockMeasurementRepository();
    stubMeasurementReads(meas, [getBodyWeightCategory()], getScreenshotBodyWeightEntries());
    final prof = MockUserProfileRepository();
    when(prof.watchDrift()).thenAnswer((_) => Stream.value(UserProfile(id: 1, weightUnitStr: 'kg')));
    return [
      networkStatusProvider.overrideWithValue(true),
      measurementRepositoryProvider.overrideWithValue(meas),
      userProfileRepositoryProvider.overrideWithValue(prof),
      nutritionRepositoryProvider.overrideWithValue(repo),
      ingredientRepositoryProvider.overrideWithValue(ing),
    ];
  }

  for (final empty in [false, true]) {
    shot(empty ? '08b-nutrition-plans-empty' : '08-nutrition-plans', (tester, v) async {
      final repo = repoWith(empty ? [] : [getNutritionalPlanScreenshot(), getNutritionalPlan()]);
      await tester.pumpWidget(
        boundary(
          testApp(
            const NutritionalPlansScreen(),
            overrides: [...overrides(repo)],
            locale: ptBR,
            routes: {
              FormScreen.routeName: (ctx) => const FormScreen(),
              NutritionalPlanScreen.routeName: (ctx) => const NutritionalPlanScreen(),
            },
          ),
        ),
      );
      await settle(tester);
    }, variants: empty ? [light1] : allVariants);
  }

  shot('09-nutrition-plan-detail', (tester, v) async {
    await tester.pumpWidget(boundary(createNutritionalPlanScreen(locale: ptBR)));
    await settle(tester);
    if (find.byType(TextButton).evaluate().isNotEmpty) {
      await tester.tap(find.byType(TextButton).first);
      await settle(tester);
    }
  });

  shot('10-nutrition-diary', (tester, v) async {
    final plan = getNutritionalPlanScreenshot();
    final repo = repoWith([plan]);
    await tester.pumpWidget(
      boundary(
        testApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: RouteSettings(arguments: NutritionalDiaryArguments(plan, DateTime.now())),
                      builder: (_) => const NutritionalDiaryScreen(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          overrides: [...overrides(repo)],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  });

  shot('11-nutrition-log-meal', (tester, v) async {
    final plan = getNutritionalPlanScreenshot();
    final repo = repoWith([plan]);
    when(repo.addLogLocalDrift(any)).thenAnswer((_) async {});
    await tester.pumpWidget(
      boundary(
        testApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: RouteSettings(arguments: LogMealArguments(plan.meals.first, false)),
                      builder: (_) => const LogMealScreen(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          overrides: [...overrides(repo)],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  });

  shot('12-nutrition-log-meals-list', (tester, v) async {
    final plan = getNutritionalPlanScreenshot();
    final repo = repoWith([plan]);
    await tester.pumpWidget(
      boundary(
        testApp(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      settings: RouteSettings(arguments: plan),
                      builder: (_) => const LogMealsScreen(),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          overrides: [...overrides(repo)],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }, variants: [light1]);
}
