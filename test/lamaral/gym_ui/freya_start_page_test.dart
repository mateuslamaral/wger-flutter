// gym_ui: the page before the workout (Freya direction A), shown inside upstream's StartPage: the plan in the app's
// language, one button that starts or continues, and upstream's settings in a sheet.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/start_page.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../features/routines/widgets/gym_mode/start_page_test.mocks.dart';
import '../../helpers/pump_app.dart';

const _longName =
    'Hipertrofia de membros superiores com ênfase em peitoral, ombros e tríceps, fase dois do ciclo de verão';

void main() {
  late ProviderContainer container;
  late DateTime now;

  GymStateNotifier gym() => container.read(gymStateProvider.notifier);
  List<SlotPageEntry> sets() => gym().state.pages
      .expand((p) => p.slotPages)
      .where((p) => p.type == SlotPageType.log)
      .toList();

  Future<void> open(
    WidgetTester tester, {
    Routine? routine,
    int done = 0,
    double textScale = 1,
    Size size = const Size(390, 844),
  }) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final notif = MockWorkoutNotificationService();
    when(notif.canScheduleExactAlarms()).thenAnswer((_) async => true);
    container = ProviderContainer(
      overrides: [workoutNotificationServiceProvider.overrideWithValue(notif)],
    );
    addTearDown(container.dispose);
    gym().initData(routine ?? getTestRoutine(), 1, 1);
    for (final s in sets().take(done)) {
      gym().markSlotPageAsDone(s.key, isDone: true);
    }
    await tester.pumpWidget(
      testApp(
        Scaffold(body: StartPage(PageController())),
        container: container,
        locale: const Locale('pt', 'BR'),
      ),
    );
    await tester.pumpAndSettle();
  }

  void at(String what, WidgetTesterCallback body) => testWidgets(what, (tester) async {
    now = DateTime(2021, 5, 4, 18);
    await withClock(Clock(() => now), () => body(tester));
  });

  group('gym mode start page', () {
    at('names the day and lists each exercise with its plan in Portuguese', (tester) async {
      await open(tester);
      expect(find.text('first day'), findsOneWidget);
      expect(find.text('Test routine'), findsNothing);
      expect(find.text(gym().state.routine.name), findsNothing, reason: 'he just tapped it');
      expect(
        find.bySemanticsLabel(
          RegExp('3.séries · 3.×.100.kg · 1,5.RiR · descanso.2.min'),
        ),
        findsOneWidget,
      );
      // On screen the diamonds are the sets, and the stopwatch is the rest
      expect(
        find.text('3\u00A0×\u00A0100\u00A0kg · 1,5\u00A0RiR   \uFFFC\u00A02\u00A0min'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.timer_outlined), findsOneWidget);
      expect(find.text('12\u00A0×\u00A010\u00A0kg'), findsOneWidget);
      // The server's own text is English.
      expect(find.textContaining('sets'), findsNothing);
      expect(find.textContaining('${sets().length}\u00A0séries'), findsOneWidget);
      expect(find.byType(FreyaSetDot), findsNWidgets(sets().length));
    });

    at('ranges, set types and odd rests are spelled out; sets planned alike are one line', (
      tester,
    ) async {
      final routine = getTestRoutine();
      final slot = routine.dayDataGym.first.slots.first;
      final plan = slot.setConfigs.first;
      slot.setConfigs = [
        plan,
        plan.copyWith(),
        plan.copyWith(
          type: SlotEntryType.dropset,
          repetitions: 8,
          maxRepetitions: 10,
          maxWeight: 102.5,
          restTime: 90,
          maxRestTime: 120,
        ),
      ];
      await open(tester, routine: routine);
      expect(find.textContaining('2\u00A0séries · 3\u00A0×\u00A0100\u00A0kg'), findsOneWidget);
      expect(
        find.text(
          '1\u00A0série · 8–10\u00A0×\u00A0100–102,5\u00A0kg (DROPSET) · 1,5\u00A0RiR   '
          '\uFFFC\u00A01:30\u00A0min–2\u00A0min',
        ),
        findsOneWidget,
      );
    });

    /// The first exercise's sets, each changed by [change].
    Routine planned(void Function(SetConfigData s) change) {
      final routine = getTestRoutine();
      routine.dayDataGym.first.slots.first.setConfigs.forEach(change);
      return routine;
    }

    at('no repetitions: the weight; without that too, the short server text', (tester) async {
      await open(
        tester,
        routine: planned(
          (s) => s
            ..repetitions = null
            ..textRepr = '1 Sets, 100 kg @ 1.5 RiR 120s rest',
        ),
      );
      const rest = '1,5\u00A0RiR   \uFFFC\u00A02\u00A0min';
      expect(find.text('100\u00A0kg · $rest'), findsOneWidget);
      container.dispose();
      await tester.pumpWidget(const SizedBox());
      await open(
        tester,
        routine: planned(
          (s) => s
            ..repetitions = null
            ..weight = null
            ..textRepr = '1 Sets, livre @ 1.5 RiR 120s rest'
            ..textReprShort = 'livre',
        ),
      );
      expect(find.text('livre · $rest'), findsOneWidget);
    });

    at('units are in Portuguese; until failure needs no number', (tester) async {
      SetConfigData unit(SetConfigData s, int id, String name) => s
        ..weight = null
        ..repetitions = 30
        ..repetitionsUnitId = id
        ..repetitionsUnit = RepetitionUnit(id: id, name: name);
      await open(tester, routine: planned((s) => unit(s, 3, 'Seconds')));
      expect(find.textContaining('30\u00A0segundos ·'), findsOneWidget);
      container.dispose();
      await tester.pumpWidget(const SizedBox());
      await open(tester, routine: planned((s) => unit(s, 2, 'Until Failure')));
      expect(find.textContaining('até a falha ·'), findsOneWidget);
      container.dispose();
      await tester.pumpWidget(const SizedBox());
      await open(tester, routine: planned((s) => unit(s, 7, 'Max Reps')));
      expect(find.textContaining('repetições máximas ·'), findsOneWidget);
    });

    at('a planned range of sets shows both ends', (tester) async {
      final routine = getTestRoutine();
      final plan = routine.dayData.first.slots.first;
      plan.setConfigs = [plan.setConfigs.first.copyWith(nrOfSets: 3, maxNrOfSets: 5)];
      // The first set is planned heavier: its own line, the range only on the other.
      routine.dayDataGym.first.slots.first.setConfigs.first.weight = 120;
      await open(tester, routine: routine);
      expect(find.textContaining('1\u00A0série · 3\u00A0×\u00A0120'), findsOneWidget);
      expect(find.textContaining('2–4\u00A0séries'), findsOneWidget);
      // An exercise added after it has its own four sets.
      final page = gym().state.pages.firstWhere((p) => p.type == PageType.set);
      gym().addExerciseAfterPage(page.key, newExercise: getTestExercises()[4]);
      await tester.pumpAndSettle();
      expect(find.text('4\u00A0séries'), findsOneWidget, reason: 'nothing else to say');
      expect(
        find.bySemanticsLabel(
          RegExp('^${getTestExercises()[4].getTranslation('pt').name}\n4.séries'),
        ),
        findsOneWidget,
      );
    });

    at('all sets alike and more allowed: the range stays, the diamonds show the least', (
      tester,
    ) async {
      final routine = getTestRoutine();
      final plan = routine.dayData.first.slots.first;
      plan.setConfigs = [plan.setConfigs.first.copyWith(nrOfSets: 3, maxNrOfSets: 5)];
      await open(tester, routine: routine);
      expect(find.textContaining(RegExp('3–5.séries')), findsOneWidget);
    });

    at('an exercise added or swapped during the workout is listed and counted', (tester) async {
      await open(tester);
      final exercises = getTestExercises();
      final page = gym().state.pages.firstWhere((p) => p.type == PageType.set);
      gym().addExerciseAfterPage(page.key, newExercise: exercises[4]);
      gym().replaceExercises(originalExerciseId: 1, newExercise: exercises[1]);
      await tester.pumpAndSettle();
      String name(int i) => exercises[i].getTranslation('pt').name;
      expect(find.text(name(4)), findsOneWidget);
      expect(find.text(name(1)), findsOneWidget);
      expect(find.text(name(0)), findsNothing);
      expect(find.textContaining('${sets().length}\u00A0séries'), findsOneWidget);
      expect(find.byType(FreyaSetDot), findsNWidgets(sets().length));
    });

    at('a day without exercises: zeros, no list, and starting goes to the end page', (
      tester,
    ) async {
      final routine = getTestRoutine();
      routine.dayData.first.slots = [];
      routine.dayDataGym.first.slots = [];
      await open(tester, routine: routine);
      expect(tester.takeException(), isNull);
      expect(find.text('first day'), findsOneWidget);
      expect(find.text('0\u00A0séries'), findsOneWidget);
      expect(
        find.byType(FreyaChamferCard),
        findsOneWidget,
        reason: 'the settings',
      );
      await tester.tap(find.text('Começar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(gym().state.currentPage, gym().state.pageIndexOf('session'));
    });

    at('Terminar treino is in the menu', (tester) async {
      await open(tester, done: 1);
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terminar treino'));
      await tester.pumpAndSettle();
      expect(gym().state.currentPage, gym().state.pageIndexOf('session'));
      expect(gym().state.isInitialized, isTrue);
    });

    at('the phone on its side: the button stays in view', (tester) async {
      await open(tester, size: const Size(844, 390));
      expect(find.text('Começar').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    at('VoiceOver: an hour and a minute, in the singular', (tester) async {
      await open(
        tester,
        routine: getTestRoutine().copyWith(
          sessions: [
            WorkoutSession(
              id: 'a',
              routineId: 1,
              dayId: 1,
              datetimeStart: DateTime(2021, 5, 1, 10),
              datetimeEnd: DateTime(2021, 5, 1, 11, 1),
            ),
          ],
        ),
      );
      expect(find.bySemanticsLabel(RegExp('última vez 1 hora e 1 minuto')), findsOneWidget);
    });

    at('a special day says what it is', (tester) async {
      final routine = getTestRoutine();
      routine.dayData.first.day!.type = DayType.amrap;
      await open(tester, routine: routine);
      expect(find.textContaining('AMRAP: '), findsOneWidget);
    });

    at("Última vez is this day's last finished workout", (tester) async {
      WorkoutSession s(String id, int dayId, int day, int? minutes) => WorkoutSession(
        id: id,
        routineId: 1,
        dayId: dayId,
        datetimeStart: DateTime(2021, 5, day, 10),
        datetimeEnd: minutes == null
            ? null
            : DateTime(2021, 5, day, 10).add(Duration(minutes: minutes)),
      );
      await open(
        tester,
        routine: getTestRoutine().copyWith(
          sessions: [s('a', 1, 1, 40), s('b', 1, 2, 52), s('c', 2, 3, 33), s('d', 1, 4, null)],
        ),
      );
      expect(find.textContaining('última: 52\u00A0min'), findsOneWidget);
    });

    at('never done before: no Última vez', (tester) async {
      await open(tester, routine: getTestRoutine().copyWith(sessions: []));
      expect(find.textContaining('última'), findsNothing);
      expect(find.textContaining('\u00A0séries'), findsWidgets);
    });

    at('Começar starts the clock and goes to the next page', (tester) async {
      await open(tester);
      now = DateTime(2021, 5, 4, 18, 10);
      await tester.tap(find.text('Começar'));
      await tester.pumpAndSettle();
      expect(gym().state.workoutStart.isAtSameMomentAs(now), isTrue);
      expect(gym().state.currentPage, 1);
    });

    at('with sets done it continues at the first open set and keeps the clock', (tester) async {
      await open(tester, done: 1);
      expect(find.text('Começar'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('1 de 3 feitas')), findsOneWidget);
      now = DateTime(2021, 5, 4, 18, 30);
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(gym().state.workoutStart.isAtSameMomentAs(DateTime(2021, 5, 4, 18)), isTrue);
      expect(gym().state.currentPage, sets()[1].pageIndex);
    });

    at('with every set done it continues at the end page', (tester) async {
      await open(tester, done: 99);
      await tester.tap(find.text('Continuar'));
      await tester.pumpAndSettle();
      expect(gym().state.currentPage, gym().state.pageIndexOf('session'));
    });

    at('Ajustes opens all of the settings, and they work', (tester) async {
      await open(tester);
      await tester.ensureVisible(find.text('Ajustes'));
      await tester.tap(find.text('Ajustes'));
      await tester.pumpAndSettle();
      final timer = find.byKey(const ValueKey('gym-mode-option-show-timer'));
      expect(timer.hitTestable(), findsOneWidget);
      final before = gym().state.showTimerPages;
      await tester.tap(timer);
      await tester.pumpAndSettle();
      expect(gym().state.showTimerPages, !before);
      final last = find.byKey(const ValueKey('gym-mode-sticky-set-values'));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('gym-mode-options-tile')), findsNothing);
    });

    for (final scale in [1.0, 2.0, 3.0]) {
      at('no overflow at ${scale}x text: long name, settings open with the keyboard', (
        tester,
      ) async {
        await open(
          tester,
          routine: getTestRoutine().copyWith(name: _longName),
          done: 1,
          textScale: scale,
        );
        expect(find.text('Continuar').hitTestable(), findsOneWidget);
        await tester.ensureVisible(find.text('Ajustes'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'page');
        await tester.tap(find.text('Ajustes'));
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 336 * 3);
        await tester.pumpAndSettle();
        final exception = tester.takeException();
        expect(exception, isNull, reason: 'settings');
      });
    }
  }, skip: !FreyaFeatures.gymUi);
}
