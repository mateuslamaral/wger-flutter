// gym_ui: the end of the workout as one page (Freya direction A). It replaces upstream's session form and summary, so
// these tests pin everything those two pages save or do: feeling, comment, start and end time, the right session, the
// records request, clearing the workout and closing gym mode.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' as riverpod;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/widgets/datetime_input.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/exercises/providers/exercise_repository.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/features/routines/widgets/logs/exercises_expansion_card.dart';
import 'package:wger/features/trophies/models/user_trophy.dart';
import 'package:wger/features/trophies/models/user_trophy_context_data.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_stored_workout.dart';
import 'package:wger/lamaral/gym_ui/freya_exercise_tile.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/live_activity/live_activity.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../../test_data/trophies.dart';
import '../../features/routines/screens/gym_mode_test.mocks.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import 'finders.dart';

const _longName =
    'Hipertrofia de membros superiores com ênfase em peitoral, ombros e tríceps, fase dois do ciclo de verão';

void main() {
  installFakeConnectivity();
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  late MockWorkoutSessionRepository sessionRepo;
  late MockTrophyRepository trophyRepo;
  late riverpod.ProviderContainer container;
  late DateTime now;

  /// The running gym mode's session stream: add to it to have a session arrive late, or an error.
  late MultiStreamController<List<WorkoutSession>> stream;

  GymStateNotifier gym() => container.read(gymStateProvider.notifier);

  /// The test routine with [session] (default: running since 18:02, with the test routine's logs) as its only one.
  Routine routineWith({WorkoutSession? session, bool noSession = false, String? name}) {
    final routine = getTestRoutine();
    final logs = routine.sessions.first.logs;
    return routine.copyWith(
      name: name ?? routine.name,
      sessions: noSession
          ? const []
          : [
              session ??
                  WorkoutSession(
                    id: 's1',
                    routineId: 1,
                    dayId: 1,
                    datetimeStart: DateTime(2021, 5, 4, 18, 2),
                    logs: logs,
                  ),
            ],
    );
  }

  /// Opens gym mode in PT-BR on an iPhone-size screen, with [done] sets done.
  Future<void> openGym(
    WidgetTester tester, {
    Routine? routine,
    int done = 0,
    String? loggedIn,
    DateTime? loggedAt,
    bool online = true,
    double textScale = 1,
    Size size = const Size(390, 844),
    List<UserTrophy> Function()? trophies,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final r = routine ?? routineWith();
    sessionRepo = MockWorkoutSessionRepository();
    trophyRepo = MockTrophyRepository();
    final exerciseRepo = MockExerciseRepository();
    final routinesRepo = MockRoutinesRepository();
    final logRepo = MockWorkoutLogRepository();
    final profileRepo = MockUserProfileRepository();
    final notif = MockWorkoutNotificationService();
    when(notif.supportsControls).thenReturn(true);
    when(notif.requestPermissions(any)).thenAnswer((_) async {});
    when(profileRepo.watchDrift()).thenAnswer((_) => Stream.value(null));
    when(
      sessionRepo.watchAllDrift(),
    ).thenAnswer(
      (_) => Stream<List<WorkoutSession>>.multi((c) {
        stream = c;
        c.add(r.sessions);
      }),
    );
    when(sessionRepo.editLocalDrift(any)).thenAnswer((_) async {});
    when(
      sessionRepo.addLocalDrift(any),
    ).thenAnswer((inv) async => inv.positionalArguments.first as WorkoutSession);
    when(
      exerciseRepo.watchAllDrift(),
    ).thenAnswer((_) => Stream.value(ExerciseState(getTestExercises())));
    when(routinesRepo.watchAllDrift()).thenAnswer((_) => Stream.value([r]));
    when(routinesRepo.fetchAndSetRoutineFullServer(any)).thenAnswer((_) async => r);
    when(
      logRepo.watchLogsByExerciseDrift(
        routineId: anyNamed('routineId'),
        exerciseId: anyNamed('exerciseId'),
      ),
    ).thenAnswer((_) => Stream.value(const []));
    when(
      trophyRepo.fetchUserTrophies(
        filterQuery: anyNamed('filterQuery'),
        language: anyNamed('language'),
      ),
    ).thenAnswer((_) async => trophies?.call() ?? const []);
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
        Scaffold(
          body: TextButton(
            onPressed: () => key.currentState!.push(
              MaterialPageRoute<void>(
                settings: const RouteSettings(arguments: GymModeArguments(1, 1, 1)),
                builder: (_) => const GymModeScreen(),
              ),
            ),
            child: const Text('abrir'),
          ),
        ),
        overrides: [
          networkStatusProvider.overrideWithValue(online),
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
    // As the app: the routines are loaded before gym mode opens (offline it starts from them).
    container = riverpod.ProviderScope.containerOf(tester.element(find.text('abrir')));
    container.listen(routinesRiverpodProvider, (_, _) {});
    await tester.pumpAndSettle();
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    final sets = gym().state.pages
        .expand((p) => p.slotPages)
        .where((p) => p.type == SlotPageType.log)
        .toList();
    for (final s in sets.take(done)) {
      gym().markSlotPageAsDone(
        s.key,
        isDone: true,
        log: loggedIn == null
            ? null
            : makeLog(id: 'log-${s.key}', sessionId: loggedIn, date: loggedAt ?? clock.now()),
      );
    }
    await tester.pumpAndSettle();
  }

  int setCount() =>
      gym().state.pages.expand((p) => p.slotPages).where((p) => p.type == SlotPageType.log).length;

  /// The normal way to the end: next page until the sets are over.
  Future<void> goToEnd(WidgetTester tester) async {
    gym().goTo(gym().state.pageIndexOf('session')!);
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(spoken('Salvar treino'));
    await tester.pumpAndSettle();
  }

  void pickTime(WidgetTester tester, String key, int h, int m) => tester
      .widget<TimeInputWidget>(find.byKey(ValueKey(key)))
      .onChanged(TimeOfDay(hour: h, minute: m));

  WorkoutSession edited() =>
      verify(sessionRepo.editLocalDrift(captureAny)).captured.single as WorkoutSession;

  void at(String what, WidgetTesterCallback body, {bool skip = false}) =>
      testWidgets(what, (tester) async {
        now = DateTime(2021, 5, 4, 18, 54);
        await withClock(Clock(() => now), () => body(tester));
      }, skip: skip);

  group('gym mode end page', () {
    at('one tap on Salvar treino saves the session, clears the workout and closes gym mode', (
      tester,
    ) async {
      await openGym(tester);
      await goToEnd(tester);
      await save(tester);

      final saved = edited();
      expect(saved.id, 's1');
      expect(saved.impression, WorkoutImpression.neutral);
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 2)), isTrue);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 54)), isTrue);
      verifyNever(sessionRepo.addLocalDrift(any));
      expect(find.byType(GymModeScreen), findsNothing);
      expect(gym().state.isInitialized, isFalse);
      expect(find.text('Treino salvo'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: freyaIcon(Icons.check_circle_rounded),
        ),
        findsOneWidget,
      );
    });

    at('the feeling, the comment and both times reach the saved session', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      await tester.enterText(find.byKey(const ValueKey('end-notes')), 'Ombro ok');
      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-start')))
          .onChanged(const TimeOfDay(hour: 17, minute: 45));
      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-end')))
          .onChanged(const TimeOfDay(hour: 18, minute: 40));
      await tester.pumpAndSettle();
      // Folding the row away must not drop what was typed.
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      expect(find.byKey(const ValueKey('end-notes')), findsNothing);
      await save(tester);

      final saved = edited();
      expect(saved.impression, WorkoutImpression.good);
      expect(saved.notes, 'Ombro ok');
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 17, 45)), isTrue);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 40)), isTrue);
    });

    at('a saved comment, feeling and end time come back prefilled, and can be cleared', (
      tester,
    ) async {
      final old = WorkoutSession(
        id: 's1',
        routineId: 1,
        dayId: 1,
        datetimeStart: DateTime(2021, 5, 4, 17),
        datetimeEnd: DateTime(2021, 5, 4, 18),
        impression: WorkoutImpression.bad,
        notes: 'Antigo',
      );
      await openGym(
        tester,
        routine: routineWith(session: old),
        done: 1,
        loggedIn: 's1',
      );
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      expect(find.widgetWithText(TextFormField, 'Antigo'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('end-notes')), '');
      await tapVisible(tester, find.byTooltip('Limpar texto'));
      await save(tester);

      final saved = edited();
      expect(saved.impression, WorkoutImpression.bad);
      expect(saved.notes, '');
      expect(saved.datetimeEnd, isNull);
      expect(saved.datetimeStart.isAtSameMomentAs(old.datetimeStart), isTrue);
    });

    at('without a session yet, saving creates one from the start of the workout', (tester) async {
      now = DateTime(2021, 5, 4, 18, 10);
      await openGym(tester, routine: routineWith(noSession: true));
      now = DateTime(2021, 5, 4, 18, 54);
      await goToEnd(tester);
      await save(tester);

      final saved = verify(sessionRepo.addLocalDrift(captureAny)).captured.single as WorkoutSession;
      expect(saved.id, isNull);
      expect(saved.routineId, 1);
      expect(saved.dayId, 1);
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 10)), isTrue);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 54)), isTrue);
      verifyNever(sessionRepo.editLocalDrift(any));
    });

    at('a workout that crossed midnight saves to the running session', (tester) async {
      now = DateTime(2021, 5, 5, 0, 20);
      final running = routineWith().sessions.single.copyWith(
        datetimeStart: DateTime(2021, 5, 4, 23, 30),
      );
      await openGym(tester, routine: routineWith(session: running));
      await goToEnd(tester);
      expect(find.text('50\u00A0min'), findsOneWidget);
      await save(tester);
      final saved = edited();
      expect(saved.id, 's1');
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 5, 0, 20)), isTrue);
    });

    WorkoutSession session(String id, DateTime start, {DateTime? end, String? notes}) =>
        WorkoutSession(
          id: id,
          routineId: 1,
          dayId: 1,
          datetimeStart: start,
          datetimeEnd: end,
          notes: notes,
        );

    group("second workout of the day, the morning's session finished", () {
      final morning = WorkoutSession(
        id: 'morning',
        routineId: 1,
        dayId: 1,
        datetimeStart: DateTime(2021, 5, 4, 8),
        datetimeEnd: DateTime(2021, 5, 4, 9),
        notes: 'De manhã',
        logs: getTestRoutine().sessions.first.logs,
      );

      at('nothing logged: it can end without saving, and shows none of the morning', (
        tester,
      ) async {
        await openGym(tester, routine: routineWith(session: morning));
        await goToEnd(tester);
        expect(find.text('0 kg'), findsOneWidget);
        await tapVisible(tester, spoken('Terminar sem salvar'));
        verifyNever(sessionRepo.addLocalDrift(any));
        verifyNever(sessionRepo.editLocalDrift(any));
        expect(gym().state.isInitialized, isFalse);
      });

      at('nothing logged but saved: a session of its own', (tester) async {
        await openGym(tester, routine: routineWith(session: morning));
        await goToEnd(tester);
        await tapVisible(tester, spoken('Bom'));
        await save(tester);
        verifyNever(sessionRepo.editLocalDrift(any));
        final saved =
            verify(sessionRepo.addLocalDrift(captureAny)).captured.single as WorkoutSession;
        expect(saved.impression, WorkoutImpression.good);
        expect(saved.notes ?? '', isEmpty);
        expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 54)), isTrue);
      });

      at('sets done whose session is not here yet: still not the morning', (tester) async {
        await openGym(tester, routine: routineWith(session: morning), done: 1);
        await goToEnd(tester);
        await save(tester);
        verifyNever(sessionRepo.editLocalDrift(any));
      });

      at('sets logged into a session that has ended elsewhere: that one', (tester) async {
        final evening = session(
          'evening',
          DateTime(2021, 5, 4, 18, 2),
          end: DateTime(2021, 5, 4, 18, 50),
        );
        await openGym(
          tester,
          routine: routineWith().copyWith(sessions: [morning, evening]),
          done: 1,
          loggedIn: 'evening',
        );
        await goToEnd(tester);
        expect(spoken('Terminar sem salvar'), findsNothing);
        await save(tester);
        expect(edited().id, 'evening');
      });

      at(
        "step 5 §2.4: the watch's earlier end, then sets here in the same session: it ends at this page",
        (tester) async {
          final evening = session(
            'evening',
            DateTime(2021, 5, 4, 18, 2),
            end: DateTime(2021, 5, 4, 18, 50),
          );
          now = DateTime(2021, 5, 4, 19, 12);
          await openGym(
            tester,
            routine: routineWith().copyWith(sessions: [morning, evening]),
            done: 1,
            loggedIn: 'evening',
            loggedAt: DateTime(2021, 5, 4, 19, 5),
          );
          await goToEnd(tester);
          await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
          expect(
            tester.widget<TimeInputWidget>(find.byKey(const ValueKey('time-end'))).value,
            const TimeOfDay(hour: 19, minute: 12),
            reason: 'shown before it is saved',
          );
          await save(tester);
          final saved = edited();
          expect(saved.id, 'evening');
          expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 19, 12)), isTrue);
        },
      );

      at('sets here before its stored end: that end stays (a finished workout looked at again)', (
        tester,
      ) async {
        final evening = session(
          'evening',
          DateTime(2021, 5, 4, 18, 2),
          end: DateTime(2021, 5, 4, 18, 50),
        );
        now = DateTime(2021, 5, 4, 21);
        await openGym(
          tester,
          routine: routineWith().copyWith(sessions: [morning, evening]),
          done: 1,
          loggedIn: 'evening',
          loggedAt: DateTime(2021, 5, 4, 18, 40),
        );
        await goToEnd(tester);
        await save(tester);
        expect(edited().datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 50)), isTrue);
      });

      at('ended here, the Dashboard knows, also after a restart', (tester) async {
        final evening = session('evening', DateTime(2021, 5, 4, 18, 2));
        await openGym(
          tester,
          routine: routineWith().copyWith(sessions: [morning, evening]),
          done: 1,
          loggedIn: 'evening',
        );
        await goToEnd(tester);
        await save(tester);
        final restarted = riverpod.ProviderContainer.test();
        expect(await restarted.read(freyaEndedWorkoutsProvider.future), {'evening'});
      });

      at('begun elsewhere and only ended here: known as ended too', (tester) async {
        final evening = session('evening', DateTime(2021, 5, 4, 18, 2));
        await openGym(tester, routine: routineWith().copyWith(sessions: [morning, evening]));
        await goToEnd(tester);
        await save(tester);
        expect(edited().id, 'evening');
        final restarted = riverpod.ProviderContainer.test();
        expect(await restarted.read(freyaEndedWorkoutsProvider.future), {'evening'});
      });

      at('nothing logged: not even one that ended during this workout', (tester) async {
        final other = session(
          'other',
          DateTime(2021, 5, 4, 18, 2),
          end: DateTime(2021, 5, 4, 18, 58),
        );
        await openGym(tester, routine: routineWith(session: other));
        now = DateTime(2021, 5, 4, 19, 10);
        await goToEnd(tester);
        await save(tester);
        verifyNever(sessionRepo.editLocalDrift(any));
      });

      at('sets logged while an older session was left running: theirs, not that one', (
        tester,
      ) async {
        final forgotten = session('forgotten', DateTime(2021, 5, 4, 14));
        final evening = session('evening', DateTime(2021, 5, 4, 18, 2));
        await openGym(
          tester,
          routine: routineWith(session: forgotten),
          done: 1,
          loggedIn: 'evening',
        );
        await goToEnd(tester);
        stream.add([forgotten, evening]);
        await tester.pumpAndSettle();
        await save(tester);
        expect(edited().id, 'evening');
      });
    });

    at("second workout of the day: the running session arrives late and wins over the morning's", (
      tester,
    ) async {
      final morning = session(
        'morning',
        DateTime(2021, 5, 4, 8),
        end: DateTime(2021, 5, 4, 9),
        notes: 'De manhã',
      );
      await openGym(tester, routine: routineWith(session: morning));
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      expect(find.widgetWithText(TextFormField, 'De manhã'), findsNothing);
      stream.add([morning, session('evening', DateTime(2021, 5, 4, 18, 2))]);
      await tester.pumpAndSettle();
      expect(find.text('52\u00A0min'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'De manhã'), findsNothing);
      await save(tester);

      final saved = edited();
      expect(saved.id, 'evening');
      expect(saved.impression, WorkoutImpression.good);
      expect(saved.notes, isNull);
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 2)), isTrue);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 54)), isTrue);
    });

    at("this workout's session is kept when it ends elsewhere: the morning's is not picked up", (
      tester,
    ) async {
      final morning = session('morning', DateTime(2021, 5, 4, 8), end: DateTime(2021, 5, 4, 9));
      final evening = session('evening', DateTime(2021, 5, 4, 18, 2));
      await openGym(tester, routine: routineWith().copyWith(sessions: [morning, evening]));
      await goToEnd(tester);
      // Ended on the watch while the page is open.
      stream.add([morning, evening.copyWith(datetimeEnd: DateTime(2021, 5, 4, 18, 50))]);
      await tester.pumpAndSettle();
      await save(tester);
      final saved = edited();
      expect(saved.id, 'evening');
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 50)), isTrue);
    });

    at('ended elsewhere after midnight: still the same session, not a second one', (tester) async {
      now = DateTime(2021, 5, 5, 0, 20);
      final late = session('s1', DateTime(2021, 5, 4, 23, 30));
      await openGym(tester, routine: routineWith(session: late));
      await goToEnd(tester);
      stream.add([late.copyWith(datetimeEnd: DateTime(2021, 5, 5, 0, 15))]);
      await tester.pumpAndSettle();
      await save(tester);
      verifyNever(sessionRepo.addLocalDrift(any));
      expect(edited().datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 5, 0, 15)), isTrue);
    });

    at('times picked for a session left running do not move to the next one', (tester) async {
      final noon = session('noon', DateTime(2021, 5, 4, 14));
      await openGym(tester, routine: routineWith(session: noon));
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-start')))
          .onChanged(const TimeOfDay(hour: 7, minute: 50));
      await tester.pumpAndSettle();
      stream.add([
        noon.copyWith(datetimeEnd: DateTime(2021, 5, 4, 16)),
        session('evening', DateTime(2021, 5, 4, 18, 2)),
      ]);
      await tester.pumpAndSettle();
      await save(tester);
      final saved = edited();
      expect(saved.id, 'evening');
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 2)), isTrue);
    });

    at('nor when the sets were on screen in between', (tester) async {
      final noon = session('noon', DateTime(2021, 5, 4, 14));
      await openGym(tester, routine: routineWith(session: noon));
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      pickTime(tester, 'time-start', 14, 0);
      await tapVisible(tester, spoken(RegExp('^Voltar ao treino')));
      stream.add([
        session('evening', DateTime(2021, 5, 4, 18, 2)),
        noon.copyWith(datetimeEnd: DateTime(2021, 5, 4, 16)),
      ]);
      await tester.pumpAndSettle();
      await goToEnd(tester);
      await save(tester);
      final saved = edited();
      expect(saved.id, 'evening');
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 2)), isTrue);
    });

    for (final cleared in [true, false]) {
      at('an end time ${cleared ? 'cleared' : 'picked'} before more sets is not kept after them', (
        tester,
      ) async {
        await openGym(tester, done: 1);
        await goToEnd(tester);
        await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
        pickTime(tester, 'time-start', 17, 50);
        if (cleared) {
          await tapVisible(tester, find.byTooltip('Limpar texto'));
        } else {
          pickTime(tester, 'time-end', 18, 50);
        }
        await tester.pumpAndSettle();

        // Only looked at the sets: kept.
        await tapVisible(tester, spoken(RegExp('^Voltar ao treino')));
        await goToEnd(tester);
        expect(find.text(cleared ? '17:50–?' : '17:50–18:50'), findsOneWidget);

        await tapVisible(tester, spoken(RegExp('^Voltar ao treino')));
        final open = gym().state.pages
            .expand((p) => p.slotPages)
            .where((p) => p.type == SlotPageType.log)
            .elementAt(1);
        gym().markSlotPageAsDone(open.key, isDone: true);
        now = DateTime(2021, 5, 4, 19, 30);
        await goToEnd(tester);
        await save(tester);
        final saved = edited();
        expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 17, 50)), isTrue);
        expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 19, 30)), isTrue);
      });
    }

    at('workout started over: the comment field shows only what will be saved', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      // Focused, so the page stays alive behind the others.
      await tapVisible(tester, find.byKey(const ValueKey('end-notes')));
      await tester.enterText(find.byKey(const ValueKey('end-notes')), 'Ombro ok');
      gym().goTo(0);
      await tester.pumpAndSettle();
      now = DateTime(2021, 5, 4, 19);
      gym().startWorkout();
      await tester.pumpAndSettle();
      await goToEnd(tester);
      final shown = find.widgetWithText(TextFormField, 'Ombro ok').evaluate().isNotEmpty;
      await save(tester);
      expect(edited().notes == 'Ombro ok', shown);
    });

    at('a session that arrives late takes over what was already filled in', (tester) async {
      await openGym(tester, routine: routineWith(noSession: true));
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      await tester.enterText(find.byKey(const ValueKey('end-notes')), 'Ombro ok');
      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-end')))
          .onChanged(const TimeOfDay(hour: 18, minute: 40));
      await tester.pumpAndSettle();
      stream.add([session('s9', DateTime(2021, 5, 4, 18, 2))]);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Ombro ok'), findsOneWidget);
      await save(tester);

      final saved = edited();
      expect(saved.id, 's9');
      expect(saved.notes, 'Ombro ok');
      expect(saved.impression, WorkoutImpression.good);
      expect(saved.datetimeStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 2)), isTrue);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 18, 40)), isTrue);
    });

    at('back to the sets and here again: the edits are kept, the end time is the new one', (
      tester,
    ) async {
      await openGym(tester, done: 1);
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      await tester.enterText(find.byKey(const ValueKey('end-notes')), 'Ombro ok');
      await tapVisible(tester, spoken(RegExp('^Voltar ao treino')));
      now = DateTime(2021, 5, 4, 19, 30);
      await goToEnd(tester);
      expect(find.text('1h\u00A028min'), findsOneWidget);
      await save(tester);

      final saved = edited();
      expect(saved.notes, 'Ombro ok');
      expect(saved.impression, WorkoutImpression.good);
      expect(saved.datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 4, 19, 30)), isTrue);
    });

    at('closed and opened again: the edits are still there; the next workout starts clean', (
      tester,
    ) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      await tester.tap(freyaIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      await goToEnd(tester);
      await save(tester);
      expect(edited().impression, WorkoutImpression.good);

      now = DateTime(2021, 5, 4, 20);
      // Past the "Treino salvo" message, which lies over the button.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      await goToEnd(tester);
      await save(tester);
      expect(edited().impression, WorkoutImpression.neutral);
    });

    at('a picked end before the start is the next day; in the same minute it is the start', (
      tester,
    ) async {
      now = DateTime(2021, 5, 5, 0, 20);
      final start = DateTime(2021, 5, 4, 23, 30, 40);
      await openGym(tester, routine: routineWith(session: session('s1', start)));
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      void pick(int h, int m) => tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-end')))
          .onChanged(TimeOfDay(hour: h, minute: m));
      pick(23, 30);
      await tester.pumpAndSettle();
      expect(find.text('0\u00A0min'), findsOneWidget);
      pick(0, 10);
      await tester.pumpAndSettle();
      await save(tester);
      expect(edited().datetimeEnd!.isAtSameMomentAs(DateTime(2021, 5, 5, 0, 10)), isTrue);
    });

    at('a comment longer than the server takes is not saved', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      // One visible character each, so the field itself lets them through.
      await tester.enterText(find.byKey(const ValueKey('end-notes')), '👨‍👩‍👧‍👦' * 900);
      await save(tester);
      verifyNever(sessionRepo.editLocalDrift(any));
      expect(find.text('Comentário longo demais'), findsOneWidget);
      expect(freyaIcon(Icons.warning_rounded), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    at('sessions that fail to load: try again, or end the workout', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      stream.addError(StateError('db'));
      await tester.pumpAndSettle();
      expect(spoken('Salvar treino'), findsNothing);
      await tester.tap(spoken('Tentar de novo'));
      await tester.pumpAndSettle();
      expect(spoken('Salvar treino'), findsOneWidget);

      stream.addError(StateError('db'));
      await tester.pumpAndSettle();
      await tester.tap(spoken('Terminar sem salvar'));
      await tester.pumpAndSettle();
      expect(find.byType(GymModeScreen), findsNothing);
      expect(gym().state.isInitialized, isFalse);
    });

    at('times that cannot be right are not saved and the workout stays open', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-start')))
          .onChanged(const TimeOfDay(hour: 19, minute: 30));
      await tester.pumpAndSettle();
      await save(tester);
      verifyNever(sessionRepo.editLocalDrift(any));
      expect(find.text('Fim antes do início'), findsOneWidget);
      expect(freyaIcon(Icons.warning_rounded), findsOneWidget);
      expect(gym().state.isInitialized, isTrue);

      tester
          .widget<TimeInputWidget>(find.byKey(const ValueKey('time-start')))
          .onChanged(const TimeOfDay(hour: 10, minute: 0));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await save(tester);
      verifyNever(sessionRepo.editLocalDrift(any));
      expect(find.text('Mais de 5 h. Confira os horários'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    at('a save that fails keeps the page, the edits and the workout', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      await tapVisible(tester, spoken('Bom'));
      when(sessionRepo.editLocalDrift(any)).thenAnswer((_) async => throw StateError('disk'));
      await tester.tap(spoken('Salvar treino'));
      await tester.pumpAndSettle();
      expect(find.byType(GymModeScreen), findsOneWidget);
      expect(gym().state.isInitialized, isTrue);
      expect(find.text('Não salvou. Tente de novo.'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(SnackBar), matching: freyaIcon(Icons.warning_rounded)),
        findsOneWidget,
      );

      clearInteractions(sessionRepo);
      when(sessionRepo.editLocalDrift(any)).thenAnswer((_) async {});
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await save(tester);
      expect(edited().impression, WorkoutImpression.good);
      expect(find.byType(GymModeScreen), findsNothing);
    });

    at('a double tap saves once', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      final pending = Completer<void>();
      when(sessionRepo.editLocalDrift(any)).thenAnswer((_) => pending.future);
      final button = tester.widget<FreyaPrimaryButton>(find.byType(FreyaPrimaryButton));
      button.onPressed!();
      button.onPressed!();
      pending.complete();
      await tester.pumpAndSettle();
      verify(sessionRepo.editLocalDrift(any)).called(1);
      // Popped once: the screen below gym mode is still there.
      expect(find.text('abrir'), findsOneWidget);
    });

    at(
      'Terminar treino in the menu opens this page with the workout still there, not an empty summary',
      (tester) async {
        await openGym(tester, done: 2);
        final sets = gym().state.pages.expand((p) => p.slotPages);
        gym().goTo(sets.firstWhere((p) => p.type == SlotPageType.log).pageIndex);
        await tester.pumpAndSettle();
        await tester.tap(freyaIcon(Icons.more_horiz_rounded).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Terminar'));
        await tester.pumpAndSettle();

        expect(spoken('Salvar treino'), findsOneWidget);
        expect(gym().state.isInitialized, isTrue);
        expect(find.bySemanticsLabel('2 de ${setCount()} séries feitas'), findsOneWidget);
        await save(tester);
        expect(edited().datetimeEnd, isNotNull);
      },
    );

    at('stopped early: Voltar ao treino goes to the first set still open', (tester) async {
      await openGym(tester, done: 1);
      await goToEnd(tester);
      expect(spoken(RegExp('Treino concluído')), findsNothing);
      expect(spoken('Voltar ao treino, faltam ${setCount() - 1} séries'), findsOneWidget);
      await tapVisible(tester, spoken(RegExp('^Voltar ao treino')));
      expect(find.byType(FreyaLogPage), findsOneWidget);
      final open = gym().state.pages
          .expand((p) => p.slotPages)
          .where((p) => p.type == SlotPageType.log)
          .elementAt(1);
      expect(gym().state.currentPage, open.pageIndex);
    });

    at('all sets done: Treino concluído, and nothing to go back to', (tester) async {
      await openGym(tester, done: 99);
      await goToEnd(tester);
      expect(spoken(RegExp('Treino concluído')), findsOneWidget);
      expect(spoken(RegExp('^Voltar ao treino')), findsNothing);
      expect(
        find.bySemanticsLabel('${setCount()} de ${setCount()} séries feitas. Treino concluído'),
        findsOneWidget,
      );
    });

    at('it is the last page: a swipe on it neither moves on nor clears the workout', (
      tester,
    ) async {
      await openGym(tester);
      await goToEnd(tester);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();
      expect(spoken('Salvar treino'), findsOneWidget);
      expect(gym().state.isInitialized, isTrue);
    });

    at('nothing logged: Terminar sem salvar closes and clears without writing a session', (
      tester,
    ) async {
      await openGym(tester, routine: routineWith(noSession: true));
      await goToEnd(tester);
      await tapVisible(tester, spoken('Terminar sem salvar'));
      verifyNever(sessionRepo.addLocalDrift(any));
      verifyNever(sessionRepo.editLocalDrift(any));
      expect(find.byType(GymModeScreen), findsNothing);
      expect(gym().state.isInitialized, isFalse);
    });

    at('with sets logged there is no way to end without saving', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      expect(spoken('Salvar treino'), findsOneWidget);
      expect(spoken('Terminar sem salvar'), findsNothing);
    });

    at('the record of this session is named with its set', (
      tester,
    ) async {
      await openGym(
        tester,
        trophies: () => [
          getTestPrUserTrophy(sessionId: 's1', logId: '1'),
        ],
      );
      await goToEnd(tester);
      expect(spoken('Recorde pessoal'), findsOneWidget);
      expect(find.text('5\u00A0×\u00A0100\u00A0kg'), findsOneWidget);
    });

    at('every record of this session counts, by exercise; those of others do not', (tester) async {
      UserTrophy record(String log, num reps, num weight, {String from = 's1'}) {
        final base = getTestPrUserTrophy(id: log.hashCode, sessionId: from, logId: log);
        final data = base.contextData!;
        return UserTrophy(
          id: base.id,
          trophy: base.trophy,
          earnedAt: base.earnedAt,
          progress: base.progress,
          isNotified: true,
          contextData: ContextData(
            logId: log,
            date: data.date,
            sessionId: from,
            exerciseId: 1,
            repetitionsUnitId: 1,
            repetitions: reps,
            weightUnitId: 1,
            weight: weight,
            oneRepMaxEstimate: weight * (1 + reps / 30),
          ),
        );
      }

      await openGym(
        tester,
        trophies: () => [
          record('1', 10, 80),
          record('2', 12, 82.5),
          record('x', 9, 99, from: 'other'),
        ],
      );
      await goToEnd(tester);
      expect(spoken('2 recordes pessoais'), findsOneWidget);
      // One line for the exercise, the best first.
      expect(
        find.text('12\u00A0×\u00A082,5\u00A0kg · 10\u00A0×\u00A080\u00A0kg'),
        findsOneWidget,
      );
      expect(find.textContaining('99'), findsNothing);
    });

    for (final withLogs in [true, false]) {
      at('pounds: the volume and the record say lb (sets here: $withLogs)', (tester) async {
        final logs = [
          if (withLogs)
            for (final l in getTestRoutine().sessions.first.logs)
              l.copyWith(weightUnitId: 2)..weightUnit = const WeightUnit(id: 2, name: 'lb'),
        ];
        final base = getTestPrUserTrophy(sessionId: 's1');
        await openGym(
          tester,
          routine: routineWith(
            session: session('s1', DateTime(2021, 5, 4, 18, 2)).copyWith(logs: logs),
          ),
          trophies: () => [
            UserTrophy(
              id: 1,
              trophy: base.trophy,
              earnedAt: base.earnedAt,
              progress: 100,
              isNotified: true,
              contextData: ContextData(
                logId: '1',
                date: DateTime(2021, 5, 4),
                sessionId: 's1',
                exerciseId: 1,
                repetitionsUnitId: 1,
                repetitions: 5,
                weightUnitId: 2,
                weight: 225,
                oneRepMaxEstimate: 262.5,
              ),
            ),
          ],
        );
        await goToEnd(tester);
        expect(find.text('5\u00A0×\u00A0225\u00A0lb'), findsOneWidget);
        if (withLogs) {
          expect(find.text('220 lb'), findsOneWidget);
          expect(find.bySemanticsLabel(RegExp('220 libras')), findsOneWidget);
        }
      });
    }

    at('without an end time the duration is a dash', (tester) async {
      await openGym(tester);
      await goToEnd(tester);
      expect(find.text('52\u00A0min'), findsOneWidget);
      await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
      await tapVisible(tester, find.byTooltip('Limpar texto'));
      expect(find.text('–'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('sem horário de término')), findsOneWidget);
    });

    for (final saves in [true, false]) {
      at('Live Activity: ${saves ? 'saved is Treino concluído' : 'not saved goes at once'}', (
        tester,
      ) async {
        const channel = MethodChannel(kLaChannel);
        final calls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == kLaMethodSync ? {'status': 'started'} : null;
        });
        debugFreyaModules = [const LiveActivityModule()];
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          await openGym(tester, routine: routineWith(noSession: true));
          container.read(workoutNotificationControllerProvider).update();
          await goToEnd(tester);
          expect(calls.where((c) => c.method == kLaMethodSync), isNotEmpty);
          calls.clear();
          if (saves) {
            await save(tester);
          } else {
            await tapVisible(tester, spoken('Terminar sem salvar'));
          }
          final end = calls.singleWhere((c) => c.method == kLaMethodEnd).arguments as Map;
          expect(end['reason'], saves ? kLaReasonFinished : kLaReasonAbandoned);
        } finally {
          debugDefaultTargetPlatformOverride = null;
          debugFreyaModules = null;
          FreyaWorkoutSurfaces.debugLastCreated = null;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        }
      }, skip: !FreyaFeatures.liveActivity);
    }

    at('records that fail to load neither block the page nor the save', (tester) async {
      await openGym(tester, trophies: () => throw Exception('server'));
      await goToEnd(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('52\u00A0min'), findsOneWidget);
      expect(spoken('Recorde pessoal'), findsNothing);
      await save(tester);
      expect(edited().id, 's1');
    });

    at('a record from another session is not shown as this one', (tester) async {
      await openGym(
        tester,
        trophies: () => [getTestPrUserTrophy(sessionId: 'other', logId: 'x')],
      );
      await goToEnd(tester);
      expect(spoken(RegExp('^Duração, ')), findsOneWidget);
      expect(spoken('Recorde pessoal'), findsNothing);
    });

    at('a record the server works out late still shows up', (tester) async {
      var ready = false;
      await openGym(
        tester,
        trophies: () => ready ? [getTestPrUserTrophy(sessionId: 's1', logId: '1')] : const [],
      );
      await goToEnd(tester);
      expect(spoken('Recorde pessoal'), findsNothing);
      ready = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(spoken('Recorde pessoal'), findsOneWidget);
    });

    at('offline: no records request, the numbers are there and saving works', (tester) async {
      await openGym(tester, online: false);
      await goToEnd(tester);
      await tester.pump(const Duration(seconds: 5));
      verifyNever(
        trophyRepo.fetchUserTrophies(
          filterQuery: anyNamed('filterQuery'),
          language: anyNamed('language'),
        ),
      );
      expect(find.text('52\u00A0min'), findsOneWidget);
      expect(find.text('220 kg'), findsOneWidget); // 10 × 10 kg + 12 × 10 kg
      await tester.scrollUntilVisible(find.byType(ExercisesCard), 200, scrollable: _pageScroll());
      expect(find.byType(ExercisesCard), findsOneWidget);
      await save(tester);
      expect(edited().id, 's1');
    });

    for (final scale in [1.0, 2.0, 3.0]) {
      at('the comment can be typed with the keyboard open at ${scale}x text', (tester) async {
        await openGym(
          tester,
          routine: routineWith(name: _longName),
          done: 1,
          textScale: scale,
        );
        await goToEnd(tester);
        await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
        await tapVisible(tester, find.byKey(const ValueKey('end-notes')));
        tester.view.viewInsets = const FakeViewPadding(bottom: 336 * 3);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.testTextInput.enterText('Ombro ok');
        await tester.pumpAndSettle();
        final field = tester.getRect(find.byType(EditableText).last);
        expect(field.top, greaterThanOrEqualTo(0));
        expect(field.top + 24 * scale, lessThanOrEqualTo(844 - 336));
        expect(tester.testTextInput.isVisible, isTrue, reason: 'the field kept its focus');
        await tapVisible(tester, spoken('Salvar treino'));
        expect(edited().notes, 'Ombro ok');
      });

      at('no overflow at ${scale}x text: long name, record, stopped early, details open', (
        tester,
      ) async {
        await openGym(
          tester,
          routine: routineWith(name: _longName),
          done: 1,
          textScale: scale,
          trophies: () => [getTestPrUserTrophy(sessionId: 's1', logId: '1')],
        );
        await goToEnd(tester);
        expect(tester.takeException(), isNull, reason: 'top');
        expect(tester.getSemantics(spoken('Salvar treino')).label, 'Salvar treino');
        // The icons above the two numbers grow with the text, both of them.
        final grown = scale.clamp(1.0, 2.0);
        final card = find.byType(FreyaChamferCard).first;
        Finder icon(Type type) => find.descendant(of: card, matching: find.byType(type));
        expect(tester.getSize(icon(FreyaIcon)).width, 24 * grown);
        expect(tester.widget<FreyaDumbbellIcon>(icon(FreyaDumbbellIcon)).size, 20 * grown);
        await tapVisible(tester, spoken(RegExp('^Horário e comentário')));
        expect(tester.takeException(), isNull, reason: 'details');
        await tester.scrollUntilVisible(find.byType(ExercisesCard), 200, scrollable: _pageScroll());
        await tester.drag(_pageScroll(), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'bottom');
        await tapVisible(tester, find.byType(FreyaExerciseTile).first);
        expect(freyaIcon(Icons.expand_less_rounded), findsWidgets);
        expect(tester.takeException(), isNull, reason: 'an exercise opened');
        expect(spoken('Salvar treino').hitTestable(), findsOneWidget);
      });

      at('no overflow at ${scale}x text on the narrowest phone', (tester) async {
        await openGym(tester, done: 1, textScale: scale, size: const Size(320, 568));
        await goToEnd(tester);
        await tester.drag(_pageScroll(), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }, skip: !FreyaFeatures.gymUi);
}

Finder _pageScroll() => find
    .descendant(
      of: find.byKey(const ValueKey('freya-end-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;
