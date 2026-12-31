import 'dart:async';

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

// gym_ui (health runbooks/freya-direction-A-PLAN.md): Freya's log and rest pages in the real gym mode, with the
// same repositories as upstream's gym_mode_test. Workout path for the gym build of 2026-12-29: today's routine →
// log a set → rest (skip / +30 s) → next set, in PT-BR, also at 2x text on an iPhone-size screen.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/exercises/providers/exercise_repository.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/features/routines/widgets/gym_mode/start_page.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rest_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../../test_data/trophies.dart';
import '../../features/routines/screens/gym_mode_test.mocks.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import 'finders.dart';

void main() {
  installFakeConnectivity();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  late MockWorkoutLogRepository logRepo;

  /// Opens gym mode for the test routine (PT-BR, iPhone 390×844) and moves to the first log page. With [args] as the
  /// Dashboard passes them it stays on the page it opens on.
  Future<riverpod.ProviderContainer Function()> openGym(
    WidgetTester tester, {
    double textScale = 1,
    GymModeArguments? args,
  }) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final routine = getTestRoutine();
    final sessionRepo = MockWorkoutSessionRepository();
    final exerciseRepo = MockExerciseRepository();
    final routinesRepo = MockRoutinesRepository();
    logRepo = MockWorkoutLogRepository();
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
    when(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).thenAnswer((_) async {});
    when(logRepo.updateLocalDrift(any)).thenAnswer((_) async {});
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

    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      testApp(
        TextButton(
          onPressed: () => key.currentState!.push(
            MaterialPageRoute<void>(
              settings: RouteSettings(arguments: args ?? const GymModeArguments(1, 1, 1)),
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
          routineRepetitionUnitProvider.overrideWith(
            (ref) => Stream<List<RepetitionUnit>>.value(testRepetitionUnits),
          ),
          routineWeightUnitProvider.overrideWith(
            (ref) => Stream<List<WeightUnit>>.value(testWeightUnits),
          ),
        ],
        locale: const Locale('pt', 'BR'),
        navigatorKey: key,
        routes: {RoutineScreen.routeName: (ctx) => const RoutineScreen()},
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    for (var i = 0; args == null && i < 10 && find.byType(FreyaLogPage).evaluate().isEmpty; i++) {
      final start = spoken('Começar treino');
      await tester.tap(start.evaluate().isEmpty ? freyaIcon(Icons.chevron_right).last : start);
      await tester.pumpAndSettle();
    }
    expect(find.byType(FreyaLogPage), findsOneWidget);
    return () => riverpod.ProviderScope.containerOf(tester.element(find.byType(GymModeScreen)));
  }

  test('keypad accepts only the upstream log range (else the server drops the upload)', () {
    expect(parseFreyaKeypad('62,5'), 62.5);
    expect(parseFreyaKeypad('62.25'), 62.25);
    expect(parseFreyaKeypad(' 100 '), 100);
    expect(parseFreyaKeypad('0'), 0);
    expect(parseFreyaKeypad('9999,99'), 9999.99);
    for (final bad in ['62,555', '12000', '1.000,5', '-5', '', 'abc', '5,']) {
      expect(parseFreyaKeypad(bad), isNull, reason: bad);
    }
  });

  group('gym mode', () {
    testWidgets('log page: "Série 1 de N" (never "Defina"), and Registrar saves the set', (
      tester,
    ) async {
      await withClock(Clock.fixed(DateTime(2021, 5, 4, 18)), () async {
        await openGym(tester);
        expect(find.bySemanticsLabel(RegExp(r'Série 1 de \d')), findsOneWidget);
        expect(find.textContaining('Defin'), findsNothing);
        await tester.tap(spoken('Registrar série'));
        await tester.pumpAndSettle();
        final saved =
            verify(logRepo.addLocalDrift(captureAny, dayId: anyNamed('dayId'))).captured.single
                as Log;
        expect(saved.repetitions, isNotNull);
        await tester.pump(const Duration(seconds: 3)); // the snackbar leaves
      });
    });

    testWidgets('rest page: +30 s extends the planned rest, Pular goes to the next set', (
      tester,
    ) async {
      var now = DateTime(2021, 5, 4, 18);
      await withClock(Clock(() => now), () async {
        final container = await openGym(tester);
        final gym = container().read(gymStateProvider.notifier);
        gym.markSlotPageAsDone(
          container().read(gymStateProvider).getSlotEntryPageByIndex()!.key,
          isDone: true,
        );
        gym.nextPage();
        await tester.pumpAndSettle();
        expect(find.byType(FreyaRestPage), findsOneWidget);
        final before = gym.state.restEndsAt;
        expect(before, isNotNull);
        await tester.tap(find.text('+30 s'));
        await tester.pump();
        expect(gym.state.restEndsAt, before!.add(const Duration(seconds: 30)));
        now = now.add(const Duration(seconds: 20));
        await tester.tap(spoken('Pular descanso'));
        await tester.pumpAndSettle();
        expect(find.byType(FreyaLogPage), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(r'Série 2 de \d')), findsOneWidget);
      });
    });

    testWidgets('from the Dashboard: begins at the first set, goes on after a restart', (
      tester,
    ) async {
      var now = DateTime(2021, 5, 4, 18);
      await withClock(Clock(() => now), () async {
        final container = await openGym(tester, args: const FreyaBeginWorkout(1, 1, 1));
        expect(find.bySemanticsLabel(RegExp(r'Série 1 de \d')), findsOneWidget);
        final gym = container().read(gymStateProvider.notifier);
        gym.markSlotPageAsDone(
          container().read(gymStateProvider).getSlotEntryPageByIndex()!.key,
          isDone: true,
        );
        await tester.pumpAndSettle();

        // iOS closed the app: a new one with the same storage.
        await tester.pumpWidget(const SizedBox());
        now = now.add(const Duration(minutes: 7));
        final again = await openGym(tester, args: const FreyaContinueWorkout(1, 1, 1));
        final state = again().read(gymStateProvider);
        expect(state.workoutStart, DateTime(2021, 5, 4, 18));
        final done = state.pages
            .expand((p) => p.slotPages)
            .where((s) => s.type == SlotPageType.log && state.progressOf(s.key).done);
        expect(done, hasLength(1));
        expect(find.byType(StartPage), findsNothing);
      });
    });

    for (final scale in [2.0, 3.0]) {
      testWidgets('no overflow at ${scale}x text on an iPhone screen (log and rest pages)', (
        tester,
      ) async {
        await withClock(Clock.fixed(DateTime(2021, 5, 4, 18)), () async {
          final container = await openGym(tester, textScale: scale);
          expect(tester.takeException(), isNull, reason: 'log page');
          final gym = container().read(gymStateProvider.notifier);
          gym.markSlotPageAsDone(
            container().read(gymStateProvider).getSlotEntryPageByIndex()!.key,
            isDone: true,
          );
          gym.nextPage();
          await tester.pumpAndSettle();
          expect(find.byType(FreyaRestPage), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'rest page');
        });
      });
    }

    testWidgets('a double tap on Registrar saves the set once', (tester) async {
      await withClock(Clock.fixed(DateTime(2021, 5, 4, 18)), () async {
        await openGym(tester);
        // The first save is still running when the second tap lands (no rebuild in between).
        final pending = Completer<void>();
        when(
          logRepo.addLocalDrift(any, dayId: anyNamed('dayId')),
        ).thenAnswer((_) => pending.future);
        final button = tester.widget<FreyaPrimaryButton>(
          find.ancestor(
            of: spoken('Registrar série'),
            matching: find.byType(FreyaPrimaryButton),
          ),
        );
        button.onPressed!();
        button.onPressed!();
        pending.complete();
        await tester.pumpAndSettle();
        verify(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).called(1);
        expect(spoken('Pular descanso'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
      });
    });

    testWidgets('swiping back to a logged set edits that set, not a new one', (tester) async {
      await withClock(Clock.fixed(DateTime(2021, 5, 4, 18)), () async {
        final container = await openGym(tester);
        when(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).thenAnswer((inv) async {
          (inv.positionalArguments.first as Log).id = 'saved-1';
        });
        Future<void> swipeBack() async {
          await tester.dragFrom(const Offset(60, 150), const Offset(300, 0));
          await tester.pumpAndSettle();
        }

        final logPage = container().read(gymStateProvider).currentPage;
        final reps = container().read(gymLogProvider)!.repetitions!;
        await tester.tap(spoken('Registrar série'));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing, reason: 'the diamonds show it');
        await tester.pumpAndSettle();
        expect(find.byType(FreyaRestPage), findsOneWidget);

        await swipeBack();
        expect(container().read(gymStateProvider).currentPage, logPage);
        expect(find.byType(FreyaLogPage), findsOneWidget);
        expect(spoken('Registrar série'), findsNothing);
        await tester.tap(find.bySemanticsLabel('Aumentar Repetições'));
        await tester.pump();
        expect(spoken('Adicionar série'), findsOneWidget);
        await tester.tap(find.text('Corrigir'));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsOneWidget, reason: 'an edit leaves no other trace');

        final updated = verify(logRepo.updateLocalDrift(captureAny)).captured.single as Log;
        expect(updated.id, 'saved-1');
        expect(updated.repetitions, reps + 1);
        verify(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).called(1);
        await tester.pump(const Duration(seconds: 5));
      });
    });

    testWidgets('+ steppers and the RiR chip reach the saved log', (tester) async {
      await withClock(Clock.fixed(DateTime(2021, 5, 4, 18)), () async {
        final container = await openGym(tester);
        final reps = container().read(gymLogProvider)!.repetitions ?? 0;
        await tester.tap(find.bySemanticsLabel('Aumentar Repetições'));
        await tester.pump();
        await tester.tap(find.text('2').last);
        await tester.pump();
        await tester.tap(spoken('Registrar série'));
        await tester.pumpAndSettle();
        final saved =
            verify(logRepo.addLocalDrift(captureAny, dayId: anyNamed('dayId'))).captured.single
                as Log;
        expect(saved.repetitions, reps + 1);
        expect(saved.rir, 2.5); // the test data starts at 1½, so the +½ toggle stays on
        await tester.pump(const Duration(seconds: 3));
      });
    });
  }, skip: !FreyaFeatures.gymUi);
}
