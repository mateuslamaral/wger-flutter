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

// Sample data for the body's pages: a Tuesday (2026-12-29, 13:10). Invented values.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/charts/range.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/chart_range_setting.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/measurements/screens/measurement_categories_screen.dart';
import 'package:wger/features/measurements/screens/measurement_category_sort_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/nutrition/providers/nutrition_repository.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../../../test_data/body_weight.dart';
import '../../../features/nutrition/screens/nutritional_plan_screen_test.mocks.dart';
import '../../../helpers/measurement_repository_stubs.dart';
import '../../../helpers/pump_app.dart';
import '../dashboard/dash_fixture.dart' show StubProfile;
import '../nutrition/nutri_fixture.dart' show nutriPlan, ptBr;

export '../nutrition/nutri_fixture.dart' show ptBr;

final bodyNow = DateTime(2026, 12, 29, 13, 10);

DateTime bodyDay(int ago, [int hour = 7]) => DateTime(2026, 12, 29 - ago, hour);

MeasurementEntry bodyEntry(
  String category,
  num value,
  int ago, {
  String source = 'user',
  String? unit,
  int hour = 7,
}) => MeasurementEntry(
  id: '$category-$ago${hour == 7 ? '' : '-$hour'}',
  categoryId: category,
  value: value,
  date: bodyDay(ago, hour),
  notes: '',
  source: source,
  extraData: unit == null ? null : {'unit': unit},
);

MeasurementCategory _category(
  String id,
  MetricType type,
  String unit,
  int order, {
  String name = '',
  List<MeasurementCategory> children = const [],
  String? parentId,
  String dynamicType = noDynamicType,
}) => MeasurementCategory(
  id: id,
  name: name.isEmpty ? id : name,
  unit: unit,
  metricType: type,
  order: order,
  children: children,
  parentId: parentId,
  dynamicType: dynamicType,
);

MeasurementCategory _part(String id, String parent, MetricType type, String unit, int order) =>
    _category(id, type, unit, order, parentId: parent);

final bodyPressure = _category(
  'pressao',
  MetricType.bloodPressure,
  'mmHg',
  0,
  children: [
    _part('sis', 'pressao', MetricType.bloodPressureSystolic, 'mmHg', 0),
    _part('dia', 'pressao', MetricType.bloodPressureDiastolic, 'mmHg', 1),
  ],
);
final bodyFat = _category('gordura', MetricType.bodyFat, '%', 1);
final bodyWaist = _category('cintura', MetricType.custom, 'cm', 2, name: 'Cintura');
final bodySteps = _category('passos', MetricType.steps, '', 3);
final bodySleep = _category(
  'sono',
  MetricType.sleep,
  'min',
  4,
  children: [
    _part('total', 'sono', MetricType.sleepTotal, 'min', 0),
    _part('leve', 'sono', MetricType.sleepLight, 'min', 1),
    _part('prof', 'sono', MetricType.sleepDeep, 'min', 2),
    _part('rem', 'sono', MetricType.sleepRem, 'min', 3),
    _part('acordado', 'sono', MetricType.sleepAwake, 'min', 4),
  ],
);
final bodyPulse = _category('pulso', MetricType.restingHeartRate, 'bpm', 5);
final bodyBmi = _category('imc', MetricType.custom, '', 6, name: 'IMC', dynamicType: 'BMI');

List<MeasurementCategory> bodyCategories() => [
  getBodyWeightCategory(),
  bodyPressure,
  ...bodyPressure.children,
  bodyFat,
  bodyWaist,
  bodySteps,
  bodySleep,
  ...bodySleep.children,
  bodyPulse,
  bodyBmi,
];

/// A wave that looks measured, the same on every run.
num _wave(int i, num mid, num swing) => ((mid + swing * ((i * 7 % 11) - 5) / 5) * 10).round() / 10;

Map<String, List<MeasurementEntry>> bodyEntries() => {
  testBodyWeightCategoryId: [
    for (var i = 0; i < 80; i += 2)
      bodyEntry(testBodyWeightCategoryId, _wave(i, 78 + i * 0.03, 0.4), i),
  ],
  'sis': [for (var i = 0; i < 60; i += 3) bodyEntry('sis', _wave(i, 118, 6).round(), i)],
  'dia': [for (var i = 0; i < 60; i += 3) bodyEntry('dia', _wave(i, 76, 4).round(), i)],
  'gordura': [
    for (var i = 0; i < 60; i += 4)
      bodyEntry('gordura', _wave(i, 18 + i * 0.02, 0.3), i, source: 'health'),
  ],
  'cintura': [bodyEntry('cintura', 84, 12), bodyEntry('cintura', 85.5, 26)],
  'passos': [
    for (var i = 0; i < 60; i++)
      bodyEntry('passos', _wave(i, 7200, 2600).round(), i, source: 'health'),
  ],
  'total': [for (var i = 0; i < 40; i++) bodyEntry('total', 430 + (i * 7 % 11) * 4, i)],
  'leve': [for (var i = 0; i < 40; i++) bodyEntry('leve', 250 + (i * 7 % 11) * 2, i)],
  'prof': [for (var i = 0; i < 40; i++) bodyEntry('prof', 80 + (i * 7 % 11), i)],
  'rem': [for (var i = 0; i < 40; i++) bodyEntry('rem', 100 + (i * 7 % 11), i)],
  'acordado': [for (var i = 0; i < 40; i++) bodyEntry('acordado', 20 + (i * 7 % 11), i)],
  'pulso': [for (var i = 0; i < 40; i++) bodyEntry('pulso', _wave(i, 58, 3).round(), i)],
  'imc': [
    for (var i = 0; i < 40; i += 4)
      bodyEntry('imc', _wave(i, 24, 0.2), i, source: measurementSourceCalculated),
  ],
};

class Body {
  final repo = MockMeasurementRepository();
  final nutrition = MockNutritionRepository();
  final navigator = GlobalKey<NavigatorState>();
  final pushed = <({String? name, Object? arguments})>[];
  late final ProviderContainer container;
}

/// The period without the phone's storage behind it.
class StubRange extends ChartRangeSetting {
  StubRange([this.range = ChartRange.lastMonth]);

  final ChartRange range;

  @override
  ChartRange build() => range;

  @override
  void set(ChartRange range) => state = range;
}

List<Override> bodyOverrides(
  Body b, {
  List<MeasurementCategory>? categories,
  Map<String, List<MeasurementEntry>>? entries,
  bool metric = true,
  ChartRange range = ChartRange.lastMonth,
}) {
  stubMeasurementReads(b.repo, categories ?? bodyCategories(), entries ?? bodyEntries());
  when(b.nutrition.watchAllDrift()).thenAnswer((_) => Stream.value([nutriPlan()]));
  when(b.nutrition.watchAllMealsHydrated()).thenAnswer((_) => Stream.value(const []));
  when(b.nutrition.watchAllLogsHydrated()).thenAnswer((_) => Stream.value(const []));
  return [
    nutritionRepositoryProvider.overrideWithValue(b.nutrition),
    measurementRepositoryProvider.overrideWithValue(b.repo),
    chartRangeSettingProvider.overrideWith(() => StubRange(range)),
    userProfileProvider.overrideWith(
      () => StubProfile(UserProfile(id: 1, weightUnitStr: metric ? 'kg' : 'lb')),
    ),
  ];
}

/// [route] with Freya's theme, reached from a page below it. The body's other screens open for real.
Future<Body> pumpBody(
  WidgetTester tester,
  String route, {
  Object? arguments,
  List<Override> Function(Body b)? overrides,
  double textScale = 1,
  bool dark = true,
  double width = 393,
  double height = 852,
  Locale locale = ptBr,
  Key? boundary,
}) async {
  setTestViewSize(tester, Size(width, height));
  final b = Body();
  b.container = ProviderContainer.test(
    overrides: overrides == null ? bodyOverrides(b) : overrides(b),
  );
  final app =
      (testApp(null, container: b.container) as UncontrolledProviderScope).child as MaterialApp;
  final screens = <String, Widget>{
    FormScreen.routeName: const FormScreen(),
    MeasurementCategoriesScreen.routeName: const MeasurementCategoriesScreen(),
    MeasurementCategorySortScreen.routeName: const MeasurementCategorySortScreen(),
    MeasurementEntriesScreen.routeName: const MeasurementEntriesScreen(),
    WeightScreen.routeName: const WeightScreen(),
  };
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: b.container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: b.navigator,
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
            b.pushed.add((name: settings.name, arguments: settings.arguments));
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
  b.navigator.currentState!.pushNamed(route, arguments: arguments);
  await tester.pumpAndSettle();
  return b;
}

String? lastBodyForm(Body b) => switch (b.pushed.last) {
  (name: FormScreen.routeName, arguments: final FormScreenArguments a) => a.title,
  _ => null,
};

void testBody(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) => withClock(Clock.fixed(bodyNow), () => body(tester)));
