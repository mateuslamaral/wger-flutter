// Scratch (spike/screens): measurements and body weight.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/nutrition/providers/ingredient_repository.dart';
import 'package:wger/features/nutrition/providers/nutrition_repository.dart';

import '../../../test_data/body_weight.dart';
import '../../../test_data/profile.dart';
import '../../../test_data/screenshots/measurements.dart';
import '../../../test_data/screenshots/weight.dart';
import '../../features/measurements/screens/weight_screen_test.mocks.dart';
import '../../helpers/measurement_chart_buckets.dart';
import '../../helpers/measurement_repository_stubs.dart';
import '../../helpers/pump_app.dart';
import '../../screenshots/screenshots_04_measurements.dart';
import 'shot.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  shot('13-measurements-overview', (tester, v) async {
    await tester.pumpWidget(boundary(createMeasurementScreen(locale: ptBR)));
    await settle(tester);
  });

  for (final empty in [false, true]) {
    shot(empty ? '14b-body-weight-empty' : '14-body-weight', (tester, v) async {
      final entries = empty ? bodyWeightEntries(const []) : getScreenshotBodyWeightEntries();
      final meas = MockMeasurementRepository();
      stubMeasurementReads(meas, [getBodyWeightCategory()], entries);
      final prof = MockUserProfileRepository();
      when(prof.watchDrift()).thenAnswer((_) => Stream.value(tUserProfile1));
      final ing = MockIngredientRepository();
      when(ing.getById(any)).thenAnswer((_) async => null);
      await tester.pumpWidget(
        boundary(
          testApp(
            const WeightScreen(),
            overrides: [
              measurementRepositoryProvider.overrideWithValue(meas),
              appSettingsPrefsProvider.overrideWithValue(SharedPreferencesAsync()),
              measurementChartBucketsProvider.overrideWith(chartBucketsFrom(entries)),
              userProfileRepositoryProvider.overrideWithValue(prof),
              nutritionRepositoryProvider.overrideWithValue(MockNutritionRepository()),
              ingredientRepositoryProvider.overrideWithValue(ing),
            ],
            locale: ptBR,
            routes: {FormScreen.routeName: (_) => const FormScreen()},
          ),
        ),
      );
      await settle(tester);
    }, variants: empty ? [light1] : allVariants);
  }

  shot('15-measurement-entries', (tester, v) async {
    final m = getScreenshotMeasurements();
    // first non-weight category that has entries
    final cat = m.categories.firstWhere((c) => (m.entries[c.id] ?? const []).length > 3);
    final meas = MockMeasurementRepository();
    stubMeasurementReads(meas, m.categories, m.entries);
    final ing = MockIngredientRepository();
    when(ing.getById(any)).thenAnswer((_) async => null);
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      boundary(
        testApp(
          TextButton(
            onPressed: () => key.currentState!.push(
              MaterialPageRoute<void>(
                settings: RouteSettings(arguments: cat.id),
                builder: (_) => const MeasurementEntriesScreen(),
              ),
            ),
            child: const SizedBox(width: 50, height: 50),
          ),
          overrides: [
            measurementRepositoryProvider.overrideWithValue(meas),
            appSettingsPrefsProvider.overrideWithValue(SharedPreferencesAsync()),
            measurementChartBucketsProvider.overrideWith(chartBucketsFrom(m.entries)),
            nutritionRepositoryProvider.overrideWithValue(MockNutritionRepository()),
            ingredientRepositoryProvider.overrideWithValue(ing),
          ],
          locale: ptBR,
          navigatorKey: key,
        ),
      ),
    );
    await tester.tap(find.byType(TextButton));
    await settle(tester);
  }, variants: [light1, dark1]);
}
