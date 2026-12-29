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

// Sample data for the Dashboard: a Tuesday (2026-12-29) in the middle of a three-workout routine. No real values.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/database/powersync/powersync.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/models/measurement_bucket.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/nutrition/models/ingredient.dart';
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/trophies/models/trophy.dart';
import 'package:wger/features/trophies/models/user_trophy.dart';
import 'package:wger/features/trophies/providers/trophy_notifier.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dashboard.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../../../test_data/body_weight.dart';
import '../../../../test_data/exercises.dart';
import '../../../helpers/measurement_repository_stubs.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/sync_status.dart';
import '../../../screenshots/screenshots_01_dashboard.mocks.dart';
import '../../reminders/helpers.dart' hide routine;

const ptBr = Locale('pt', 'BR');
const zone = 'America/Sao_Paulo';

/// 09:41 in São Paulo.
final dashNow = DateTime.utc(2026, 12, 29, 12, 41);
final dashToday = DateTime.utc(2026, 12, 29);
final dashMonday = DateTime.utc(2026, 12, 28);

DateTime dashDay(int daysFromToday) => DateTime.utc(2026, 12, 29 + daysFromToday);

final peito = Day(id: 1, routineId: 1, name: 'Peito e tríceps', order: 1);
final costas = Day(id: 2, routineId: 1, name: 'Costas e bíceps', order: 2);
final pernas = Day(id: 3, routineId: 1, name: 'Pernas', order: 3);
final descanso = Day(id: 4, routineId: 1, name: 'Descanso', isRest: true, order: 4);

/// One slot per exercise, one config per set (dayDataGym's shape).
List<SlotData> _slots(List<int> sets) => [
  for (final (i, n) in sets.indexed)
    SlotData(
      exerciseIds: [getTestExercises()[i].id],
      setConfigs: [
        for (var s = 0; s < n; s++)
          SetConfigData(
            exerciseId: getTestExercises()[i].id,
            slotEntryId: i + 1,
            nrOfSets: 1,
            repetitions: 8,
            weight: 20,
            weightUnitId: 1,
            exercise: getTestExercises()[i],
          ),
      ],
    ),
];

/// Monday Costas, Tuesday [todayDay], Friday Pernas, rest in between. [todayDay] null: today isn't in the routine.
Routine dashRoutine({Day? todayDay, bool today = true, bool hydrated = true}) {
  final sizes = {
    1: [4, 5, 5, 4],
    2: [5, 5, 5],
    3: [5, 5, 5, 5, 4],
  };
  DayData data(int offset, Day day) => DayData(
    iteration: 1,
    date: dashDay(offset),
    label: '',
    day: day,
    slots: day.isRest ? const [] : _slots(sizes[day.id]!),
  );
  final days = [
    data(-1, costas),
    if (today) data(0, todayDay ?? peito),
    data(1, descanso),
    data(2, descanso),
    data(3, pernas),
    data(4, descanso),
  ];
  return Routine(
    id: 1,
    name: 'Força 3x por semana',
    start: dashDay(-1),
    end: dashDay(60),
    created: dashDay(-30),
    days: hydrated ? [peito, costas, pernas, descanso] : const [],
    dayData: hydrated ? days : const [],
    dayDataGym: hydrated ? days : const [],
    isHydrated: hydrated,
  );
}

WorkoutSession dashSession(
  int offset,
  Day? day, {
  int minutes = 52,
  int sets = 18,
  bool open = false,
  int hourUtc = 12,
}) {
  final start = dashDay(offset).add(Duration(hours: hourUtc, minutes: open ? 20 : 0));
  return WorkoutSession(
    id: 's$offset-${day?.id}',
    routineId: 1,
    dayId: day?.id,
    datetimeStart: start,
    datetimeEnd: open ? null : start.add(Duration(minutes: minutes)),
    logs: [
      for (var i = 0; i < sets; i++) Log(exerciseId: 1, repetitions: 8, weight: 20, date: start),
    ],
  );
}

final dashSessions = [
  dashSession(-1, costas, minutes: 47, sets: 15),
  dashSession(-7, peito),
  dashSession(-5, pernas, minutes: 61),
  dashSession(-12, peito, minutes: 49),
  dashSession(-14, costas, minutes: 45),
];

NutritionalPlan dashPlan({bool goals = true, double grams = 1448}) => NutritionalPlan(
  id: 'plan',
  description: 'Plano de exemplo',
  creationDate: dashDay(-20),
  startDate: dashDay(-20),
  goalEnergy: goals ? 2400 : null,
  goalProtein: goals ? 160 : null,
  diaryEntries: [
    // Two today, and one of yesterday that must not count.
    for (final (amount, hours) in [(grams - 1000, 1), (1000.0, 2), (500.0, 24)])
      LogItem(
        planId: 'plan',
        ingredientId: 1,
        amount: amount,
        datetime: dashNow.subtract(Duration(hours: hours)),
        ingredient: Ingredient(
          remoteId: '1',
          sourceName: 'Exemplo',
          sourceUrl: 'https://example.com/1',
          id: 1,
          code: '1',
          name: 'Exemplo',
          brand: null,
          created: dashDay(-90),
          energy: 100,
          carbohydrates: 8,
          carbohydratesSugar: 1,
          protein: 6,
          fat: 4,
          fatSaturated: 1,
          fiber: 1,
          sodium: 0,
        ),
      ),
  ],
);

const cintura = 'cintura', sono = 'sono', pressao = 'pressao', passos = 'passos';

List<MeasurementCategory> get dashCategories => [
  getBodyWeightCategory(),
  MeasurementCategory(id: cintura, name: 'Cintura', unit: 'cm', order: 1),
  MeasurementCategory(id: sono, name: 'Sono', unit: 'h', order: 2),
  MeasurementCategory(id: pressao, name: 'Pressão', unit: 'mmHg', order: 3),
  MeasurementCategory(id: 'sis', name: 'Sistólica', unit: 'mmHg', parentId: pressao, order: 1),
  MeasurementCategory(id: 'dia', name: 'Diastólica', unit: 'mmHg', parentId: pressao, order: 2),
  MeasurementCategory(id: passos, name: 'Passos', unit: '', order: 4),
];

List<MeasurementEntry> _series(String id, List<num> values, {int step = 6}) => [
  for (final (i, v) in values.indexed)
    MeasurementEntry(
      id: '$id$i',
      categoryId: id,
      value: v,
      date: DateTime(2026, 12, 29 - step * (values.length - 1 - i), 7),
      notes: '',
    ),
];

Map<String, List<MeasurementEntry>> get dashEntries => {
  // The first is 36 days old: outside "em 30 dias".
  testBodyWeightCategoryId: _series(testBodyWeightCategoryId, [
    90,
    80.6,
    80.7,
    80.3,
    80.4,
    80.1,
    80.0,
  ]),
  cintura: _series(cintura, [85, 84.5, 84.6, 84]),
  sono: _series(sono, [7.1, 6.4, 7.5, 7.0], step: 1),
  'sis': _series('sis', [121, 119, 118]),
  'dia': _series('dia', [79, 78, 76]),
};

UserTrophy dashTrophy(int id, String name, DateTime at, {TrophyType type = TrophyType.count}) =>
    UserTrophy(
      id: id,
      trophy: Trophy(
        id: id,
        uuid: 't$id',
        name: name,
        description: '',
        image: '',
        type: type,
        isHidden: false,
        isProgressive: false,
      ),
      earnedAt: at,
      progress: 100,
      isNotified: true,
    );

List<UserTrophy> get dashTrophies => [
  dashTrophy(1, 'Primeiro treino', DateTime(2026, 10, 2)),
  dashTrophy(2, 'Semana completa', DateTime(2026, 12, 22)),
  dashTrophy(3, 'Recorde', DateTime(2026, 12, 28), type: TrophyType.pr),
];

class StubNutrition extends NutritionNotifier {
  StubNutrition(this._stream);

  final Stream<NutritionState> Function() _stream;

  @override
  Stream<NutritionState> build() => _stream();
}

class StubProfile extends UserProfileNotifier {
  StubProfile(this._profile);

  final UserProfile? _profile;

  @override
  Stream<UserProfile?> build() => Stream.value(_profile);
}

/// Routines whose stream fails while [_fails].
class FailingOnce extends StubRoutines {
  FailingOnce(this._fails, super._routines);

  final bool Function() _fails;

  @override
  Stream<RoutinesState> build() => _fails() ? Stream.error(StateError('no')) : super.build();
}

/// Offline; counts how often it is asked to look again.
class CountingNetwork extends NetworkStatus {
  int checks = 0;

  @override
  bool build() => false;

  @override
  Future<bool> check({Duration timeout = Duration.zero, bool optimistic = false}) async {
    checks++;
    return false;
  }
}

/// Today as [_day] says at the time it is asked.
class ComputedToday extends FreyaTodayNotifier {
  ComputedToday(this._day);

  final DateTime Function() _day;

  @override
  DateTime build() => _day();
}

/// What was pushed: the route's name and its arguments.
typedef Pushed = ({String? name, Object? arguments});

class Dash {
  final pushed = <Pushed>[];
  late final ProviderContainer container;
}

/// Everything the Dashboard reads, from the samples above unless given.
List<Override> dashOverrides({
  RoutinesRiverpod Function()? routines,
  Stream<List<WorkoutSession>>? sessions,
  Stream<NutritionState> Function()? nutrition,
  List<MeasurementCategory>? categories,
  Map<String, List<MeasurementEntry>>? entries,
  List<UserTrophy>? trophies,
  bool online = true,
  bool synced = true,
  bool reminders = true,
  bool metric = true,
  FreyaTodayNotifier Function()? today,
  Map<String, List<MeasurementBucket>> buckets = const {},
  String? timeZone = zone,
  NetworkStatus? network,
}) {
  final repo = MockMeasurementRepository();
  stubMeasurementReads(repo, categories ?? dashCategories, entries ?? dashEntries);
  when(repo.watchDailyBuckets()).thenAnswer((_) => Stream.value(buckets));
  return [
    routinesRiverpodProvider.overrideWith(routines ?? () => StubRoutines([dashRoutine()])),
    sessionsFrom(sessions ?? Stream.value(dashSessions)),
    nutritionProvider.overrideWith(
      () => StubNutrition(
        nutrition ?? () => Stream.value(NutritionState(plans: [dashPlan()])),
      ),
    ),
    userProfileProvider.overrideWith(
      () =>
          StubProfile(UserProfile(id: 1, weightUnitStr: metric ? 'kg' : 'lb', timeZone: timeZone)),
    ),
    measurementRepositoryProvider.overrideWithValue(repo),
    trophyStateProvider.overrideWithBuild(
      (ref, notifier) => TrophyState(userTrophies: trophies ?? dashTrophies),
    ),
    syncStatus.overrideWithValue(buildUninitializedSyncStatus()),
    if (network == null)
      networkStatusProvider.overrideWithValue(online)
    else
      networkStatusProvider.overrideWith(() => network),
    remindersFeatureOnProvider.overrideWithValue(reminders),
    ownerTimeZoneProvider.overrideWithValue(timeZone),
    freyaTodayProvider.overrideWith(today ?? () => FixedToday(dashToday)),
    freyaOpenedAtProvider.overrideWith(() => FixedOpenedAt(dashNow)),
    freyaLastSyncedAtProvider.overrideWithValue(synced ? dashNow : null),
  ];
}

const allCards = [
  DashboardWidget.routines,
  DashboardWidget.nutrition,
  DashboardWidget.weight,
  DashboardWidget.measurements,
  DashboardWidget.calendar,
  DashboardWidget.trophies,
];

/// The Dashboard with Freya's theme on an iPhone 15 Pro (393 pt wide).
Widget dashApp(
  Dash dash, {
  List<Override> overrides = const [],
  List<DashboardWidget> cards = allCards,
  double textScale = 1,
  bool dark = true,
  Key? boundary,
}) {
  dash.container = ProviderContainer.test(overrides: overrides);
  return UncontrolledProviderScope(
    container: dash.container,
    child: Builder(
      builder: (_) {
        final app =
            (testApp(null, container: dash.container, locale: ptBr) as UncontrolledProviderScope)
                    .child
                as MaterialApp;
        return RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: ptBr,
            localizationsDelegates: app.localizationsDelegates,
            supportedLocales: app.supportedLocales,
            theme: freyaTheme(dark ? Brightness.dark : Brightness.light),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
              child: app.builder!(context, child),
            ),
            home: FreyaDashboard(cards),
            onGenerateRoute: (settings) {
              dash.pushed.add((name: settings.name, arguments: settings.arguments));
              return MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => Scaffold(body: Text('route ${settings.name}')),
              );
            },
          ),
        );
      },
    ),
  );
}

Future<Dash> pumpDash(
  WidgetTester tester, {
  List<Override>? overrides,
  List<DashboardWidget> cards = allCards,
  double textScale = 1,
  bool dark = true,
  double width = 393,
  double height = 852,
  Key? boundary,
}) async {
  setTestViewSize(tester, Size(width, height));
  final dash = Dash();
  await tester.pumpWidget(
    dashApp(
      dash,
      overrides: overrides ?? dashOverrides(),
      cards: cards,
      textScale: textScale,
      dark: dark,
      boundary: boundary,
    ),
  );
  await tester.pumpAndSettle();
  return dash;
}

/// A test on the fixed clock.
void testDash(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) => withClock(Clock.fixed(dashNow), () => body(tester)));

/// The training days as the reminders store them.
Future<void> seedTrainingDays(WidgetTester tester, Set<int> weekdays, {DateTime? since}) =>
    tester.runAsync(
      () => seedSettings(
        ReminderSettings(
          trainingDays: TrainingDays(weekdays: weekdays, since: since ?? dashMonday),
        ),
      ),
    );
