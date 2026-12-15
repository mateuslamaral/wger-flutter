// Scratch (spike/screens): secondary screens (about, exercises, exercise detail, routine edit, plates).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/widgets/about.dart';
import 'package:wger/features/exercises/models/category.dart';
import 'package:wger/features/exercises/models/equipment.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/exercises/screens/exercises_screen.dart';
import 'package:wger/features/routines/screens/settings_plates_screen.dart';
import 'package:wger/core/settings_dashboard_widgets_screen.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/routine_edit_screen.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';
import 'package:wger/features/trophies/screens/trophy_screen.dart';
import 'package:mockito/mockito.dart';
import '../../../test_data/routines.dart';
import '../../../test_data/trophies.dart';
import '../../features/routines/screens/gym_mode_test.mocks.dart' show MockTrophyRepository;

import '../../../test_data/exercises.dart';
import '../../helpers/fake_auth_notifier.dart';
import '../../helpers/pump_app.dart';
import 'shot.dart';

class _StubRoutines extends RoutinesRiverpod {
  _StubRoutines(this._r);
  final List<Routine> _r;
  @override
  Stream<RoutinesState> build() => Stream.value(RoutinesState(routines: _r));
}

class _StubExercises extends Exercises {
  _StubExercises(this._exercises);
  final List<Exercise> _exercises;
  @override
  Stream<ExerciseState> build() => Stream.value(ExerciseState(_exercises));
}

Widget opener(WidgetBuilder b, {Object? args}) => Builder(
  builder: (context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(settings: RouteSettings(arguments: args), builder: b),
        ),
        child: const Text('OPEN'),
      ),
    ),
  ),
);

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  shot('29-about', (tester, v) async {
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const AboutPage()),
          overrides: [
            authProvider.overrideWith(
              () => FakeAuthNotifier(
                AuthState(
                  status: AuthStatus.loggedIn,
                  serverUrl: 'https://health.lamaral.org',
                  serverVersion: '2.5',
                  applicationVersion: PackageInfo(
                    appName: 'Freya',
                    packageName: 'org.lamaral.wger',
                    version: '1.2.3',
                    buildNumber: '45',
                  ),
                ),
              ),
            ),
            networkStatusProvider.overrideWithValue(true),
          ],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1]);

  final exOverrides = [
    networkStatusProvider.overrideWithValue(true),
    exercisesProvider.overrideWith(() => _StubExercises(getTestExercises())),
    exerciseCategoriesProvider.overrideWith((ref) => Stream<List<ExerciseCategory>>.value(testCategories)),
    exerciseEquipmentProvider.overrideWith((ref) => Stream<List<Equipment>>.value(testEquipment)),
  ];

  shot('30-exercises-list', (tester, v) async {
    await tester.pumpWidget(boundary(testApp(opener((_) => const ExercisesScreen()), overrides: exOverrides, locale: ptBR)));
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1, dark1]);

  shot('31-exercise-detail', (tester, v) async {
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const ExerciseDetailScreen(), args: testBenchPress),
          overrides: exOverrides,
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1, dark1]);

  shot('32-plates-settings', (tester, v) async {
    await tester.pumpWidget(
      boundary(testApp(opener((_) => const ConfigurePlatesScreen()), locale: ptBR)),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1]);

  shot('33-routine-edit', (tester, v) async {
    final r = getTestRoutine();
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const RoutineEditScreen(), args: r.id),
          overrides: [
            ...exOverrides,
            routinesRiverpodProvider.overrideWith(() => _StubRoutines([r])),
            routineRepetitionUnitProvider.overrideWith((ref) => Stream<List<RepetitionUnit>>.value(testRepetitionUnits)),
            routineWeightUnitProvider.overrideWith((ref) => Stream<List<WeightUnit>>.value(testWeightUnits)),
          ],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1, dark1]);

  shot('34-dashboard-widgets-config', (tester, v) async {
    await tester.pumpWidget(
      boundary(testApp(opener((_) => const ConfigureDashboardWidgetsScreen()), locale: ptBR)),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1]);

  shot('35-trophies', (tester, v) async {
    final repo = MockTrophyRepository();
    when(repo.fetchUserTrophies(filterQuery: anyNamed('filterQuery'), language: anyNamed('language')))
        .thenAnswer((_) async => getUserTrophies());
    when(repo.fetchTrophies(language: anyNamed('language'))).thenAnswer((_) async => getTestTrophies());
    when(repo.fetchProgression(filterQuery: anyNamed('filterQuery'), language: anyNamed('language')))
        .thenAnswer((_) async => getUserTrophyProgression());
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const TrophyScreen()),
          overrides: [trophyRepositoryProvider.overrideWithValue(repo), networkStatusProvider.overrideWithValue(true)],
          locale: ptBR,
        ),
      ),
    );
    await tester.tap(find.text('OPEN'));
    await settle(tester);
  }, variants: [light1]);
}
