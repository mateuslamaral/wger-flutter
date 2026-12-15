// Scratch (spike/screens): training screens.
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/exercises/providers/exercise_repository.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_list_screen.dart';
import 'package:wger/features/routines/screens/routine_logs_screen.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/features/routines/widgets/gym_mode/exercise_overview.dart';
import 'package:wger/features/routines/widgets/gym_mode/log_page.dart';
import 'package:wger/features/routines/widgets/gym_mode/session_page.dart';
import 'package:wger/features/routines/widgets/gym_mode/summary.dart';
import 'package:wger/features/routines/widgets/gym_mode/timer.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../../test_data/screenshots/routines.dart';
import '../../../test_data/trophies.dart';
import '../../features/routines/screens/gym_mode_test.mocks.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import '../../screenshots/screenshots_02_workout.dart';
import 'shot.dart';

class _StubRoutines extends RoutinesRiverpod {
  _StubRoutines(this._routines);
  final List<Routine> _routines;
  @override
  Stream<RoutinesState> build() => Stream.value(RoutinesState(routines: _routines));
}

void main() {
  installFakeConnectivity();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  final unitOverrides = [
    routineRepetitionUnitProvider.overrideWith(
      (ref) => Stream<List<RepetitionUnit>>.value(testRepetitionUnits),
    ),
    routineWeightUnitProvider.overrideWith(
      (ref) => Stream<List<WeightUnit>>.value(testWeightUnits),
    ),
  ];

  shot('05-routine-detail', (tester, v) async {
    await tester.pumpWidget(boundary(createWorkoutDetailScreen(locale: ptBR)));
    await tester.tap(find.byType(TextButton));
    await settle(tester);
  });

  for (final empty in [false, true]) {
    shot(empty ? '04b-routines-list-empty' : '04-routines-list', (tester, v) async {
      final repo = MockRoutinesRepository();
      when(repo.watchAllDrift()).thenAnswer(
        (_) => Stream.value(empty ? <Routine>[] : [getScreenshotRoutine(), getTestRoutine()]),
      );
      await tester.pumpWidget(
        boundary(
          testApp(
            const RoutineListScreen(),
            overrides: [
              networkStatusProvider.overrideWithValue(true),
              routinesRepositoryProvider.overrideWithValue(repo),
            ],
            locale: ptBR,
            routes: {
              FormScreen.routeName: (ctx) => const FormScreen(),
              RoutineScreen.routeName: (ctx) => const RoutineScreen(),
            },
          ),
        ),
      );
      await settle(tester);
    }, variants: empty ? [light1] : allVariants);
  }

  // Gym mode flow: start → exercise overview → log set → rest timer → … → session end → summary.
  shot('06-gym', (tester, v) async {
    final key = GlobalKey<NavigatorState>();
    final routine = getTestRoutine();
    final sessionRepo = MockWorkoutSessionRepository();
    final exerciseRepo = MockExerciseRepository();
    final routinesRepo = MockRoutinesRepository();
    final logRepo = MockWorkoutLogRepository();
    final profileRepo = MockUserProfileRepository();
    final notif = MockWorkoutNotificationService();
    final trophyRepo = MockTrophyRepository();
    when(notif.supportsControls).thenReturn(true);
    when(notif.requestPermissions(any)).thenAnswer((_) async {});
    when(profileRepo.watchDrift()).thenAnswer((_) => Stream.value(null));
    when(sessionRepo.watchAllDrift()).thenAnswer(
      (_) => Stream<List<WorkoutSession>>.multi((c) => c.add(routine.sessions)),
    );
    when(exerciseRepo.watchAllDrift()).thenAnswer((_) => Stream.value(ExerciseState(getTestExercises())));
    when(routinesRepo.watchAllDrift()).thenAnswer((_) => Stream.value([routine]));
    when(routinesRepo.fetchAndSetRoutineFullServer(any)).thenAnswer((_) async => routine);
    when(
      logRepo.watchLogsByExerciseDrift(routineId: anyNamed('routineId'), exerciseId: anyNamed('exerciseId')),
    ).thenAnswer((inv) => Stream.value(routine.filterLogsByExercise(inv.namedArguments[#exerciseId] as int)));
    when(
      trophyRepo.fetchUserTrophies(filterQuery: anyNamed('filterQuery'), language: anyNamed('language')),
    ).thenAnswer((_) async => getUserTrophies());
    when(trophyRepo.fetchTrophies(language: anyNamed('language'))).thenAnswer((_) async => []);
    when(
      trophyRepo.fetchProgression(filterQuery: anyNamed('filterQuery'), language: anyNamed('language')),
    ).thenAnswer((_) async => []);

    await withClock(Clock.fixed(DateTime(2025, 3, 29, 14, 33)), () async {
      await tester.pumpWidget(
        boundary(
          testApp(
            TextButton(
              onPressed: () => key.currentState!.push(
                MaterialPageRoute<void>(
                  settings: const RouteSettings(arguments: GymModeArguments(1, 1, 1)),
                  builder: (_) => const GymModeScreen(),
                ),
              ),
              child: const SizedBox(),
            ),
            overrides: [
              networkStatusProvider.overrideWithValue(true),
              routinesRepositoryProvider.overrideWithValue(routinesRepo),
              exerciseRepositoryProvider.overrideWithValue(exerciseRepo),
              workoutSessionRepositoryProvider.overrideWithValue(sessionRepo),
              workoutLogRepositoryProvider.overrideWithValue(logRepo),
              userProfileRepositoryProvider.overrideWithValue(profileRepo),
              workoutNotificationServiceProvider.overrideWithValue(notif),
              trophyRepositoryProvider.overrideWithValue(trophyRepo),
              ...unitOverrides,
            ],
            locale: ptBR,
            navigatorKey: key,
            routes: {RoutineScreen.routeName: (ctx) => const RoutineScreen()},
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.byType(TextButton));
      await settle(tester);
      await snap(tester, '06a-gym-start');
      final done = <String>{};
      for (var i = 0; i < 40; i++) {
        if (find.byIcon(Icons.chevron_right).evaluate().isEmpty) break;
        await tester.tap(find.byIcon(Icons.chevron_right).last);
        await settle(tester);
        String? n;
        if (find.byType(ExerciseOverview).evaluate().isNotEmpty) n = '06b-gym-exercise-overview';
        if (find.byType(LogPage).evaluate().isNotEmpty) n = '06c-gym-log-set';
        if (find.byType(TimerCountdownWidget).evaluate().isNotEmpty ||
            find.byType(TimerWidget).evaluate().isNotEmpty) {
          n = '06d-gym-rest-timer';
        }
        if (find.byType(SessionPage).evaluate().isNotEmpty) n = '06e-gym-session-end';
        if (find.byType(WorkoutSummary).evaluate().isNotEmpty) n = '06f-gym-summary';
        if (n != null && done.add(n)) await snap(tester, n);
        if (n == '06f-gym-summary') break;
      }
    });
  }, autoCapture: false);

  shot('07-workout-logs-calendar', (tester, v) async {
    final key = GlobalKey<NavigatorState>();
    final routine = getTestRoutine();
    routine.sessions[0] = routine.sessions[0].copyWith(datetimeStart: DateTime(2025, 3, 29));
    final trophyRepo = MockTrophyRepository();
    when(
      trophyRepo.fetchUserTrophies(filterQuery: anyNamed('filterQuery'), language: anyNamed('language')),
    ).thenAnswer((_) async => getUserTrophies());
    final profileRepo = MockUserProfileRepository();
    when(profileRepo.watchDrift()).thenAnswer((_) => Stream.value(null));
    await withClock(Clock.fixed(DateTime(2025, 3, 29)), () async {
      await tester.pumpWidget(
        boundary(
          testApp(
            TextButton(
              onPressed: () => key.currentState!.push(
                MaterialPageRoute<void>(
                  settings: RouteSettings(arguments: routine.id),
                  builder: (_) => const WorkoutLogsScreen(),
                ),
              ),
              child: const SizedBox(),
            ),
            overrides: [
              networkStatusProvider.overrideWithValue(true),
              userProfileRepositoryProvider.overrideWithValue(profileRepo),
              workoutLogRepositoryProvider.overrideWithValue(MockWorkoutLogRepository()),
              trophyRepositoryProvider.overrideWithValue(trophyRepo),
              routinesRiverpodProvider.overrideWith(() => _StubRoutines([routine])),
              ...unitOverrides,
            ],
            locale: ptBR,
            navigatorKey: key,
          ),
        ),
      );
      await tester.tap(find.byType(TextButton));
      await settle(tester);
    });
  });
}
