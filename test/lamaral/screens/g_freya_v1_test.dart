// Scratch (spike/screens): V1 mockups of the Freya rest and log-set pages (run with --dart-define=FREYA_V1=A|B).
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

import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym/freya_log_page.dart';
import 'package:wger/lamaral/gym/freya_rest_page.dart';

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

  shot('v1-gym', (tester, v) async {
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
    when(
      exerciseRepo.watchAllDrift(),
    ).thenAnswer((_) => Stream.value(ExerciseState(getTestExercises())));
    when(routinesRepo.watchAllDrift()).thenAnswer((_) => Stream.value([routine]));
    when(routinesRepo.fetchAndSetRoutineFullServer(any)).thenAnswer((_) async => routine);
    when(
      logRepo.watchLogsByExerciseDrift(
        routineId: anyNamed('routineId'),
        exerciseId: anyNamed('exerciseId'),
      ),
    ).thenAnswer(
      (inv) => Stream.value(routine.filterLogsByExercise(inv.namedArguments[#exerciseId] as int)),
    );
    when(
      trophyRepo.fetchUserTrophies(
        filterQuery: anyNamed('filterQuery'),
        language: anyNamed('language'),
      ),
    ).thenAnswer((_) async => getUserTrophies());
    when(trophyRepo.fetchTrophies(language: anyNamed('language'))).thenAnswer((_) async => []);
    when(
      trophyRepo.fetchProgression(
        filterQuery: anyNamed('filterQuery'),
        language: anyNamed('language'),
      ),
    ).thenAnswer((_) async => []);

    // Three days after the test data's last logs (01/05/2021), so the history line reads "há 3 dias".
    var now = DateTime(2021, 5, 4, 18, 0);
    Future<void> advance(Duration d) async {
      now = now.add(d);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
    }

    await withClock(Clock(() => now), () async {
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
      await snap(tester, 'v1-00-gym-start');
      riverpod.ProviderContainer container() =>
          riverpod.ProviderScope.containerOf(tester.element(find.byType(GymModeScreen)));
      // To the first log page
      for (var i = 0; i < 10 && find.byType(FreyaLogPage).evaluate().isEmpty; i++) {
        await tester.tap(find.byIcon(Icons.chevron_right).last);
        await settle(tester);
      }
      await advance(const Duration(minutes: 31, seconds: 25));
      await snap(tester, 'v1-06c-log-set-first');
      // Set 1 done (as a save would mark it), on to its rest
      final gym = container().read(gymStateProvider.notifier);
      final firstKey = container().read(gymStateProvider).getSlotEntryPageByIndex()!.key;
      gym.markSlotPageAsDone(firstKey, isDone: true);
      gym.nextPage();
      await settle(tester);
      await advance(const Duration(seconds: 45));
      await snap(tester, 'v1-06d-rest');
      await tester.tap(find.text('Pular descanso'));
      await settle(tester);
      await snap(tester, 'v1-06c-log-set');
      // Next rest, run out
      container().read(gymStateProvider.notifier).nextPage();
      await settle(tester);
      await advance(const Duration(minutes: 5));
      await snap(tester, 'v1-06d-rest-over');
      expect(find.byType(FreyaRestPage), findsWidgets);
    });
  }, autoCapture: false);
}
