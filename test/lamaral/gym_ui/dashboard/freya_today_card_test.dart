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

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../reminders/helpers.dart' hide routine;
import 'dash_fixture.dart';

const _cards = [DashboardWidget.routines];

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  Future<Dash> pump(
    WidgetTester tester, {
    List<WorkoutSession>? sessions,
    bool online = true,
    bool synced = true,
    bool reminders = true,
    StubRoutines Function()? routines,
  }) => pumpDash(
    tester,
    cards: _cards,
    overrides: dashOverrides(
      sessions: Stream.value(sessions ?? dashSessions),
      online: online,
      synced: synced,
      reminders: reminders,
      routines: routines,
    ),
  );

  (bool, int, int, int) gymArgs(Dash dash) {
    final route = dash.pushed.single;
    expect(route.name, GymModeScreen.routeName);
    final a = route.arguments! as GymModeArguments;
    return (a is FreyaBeginWorkout, a.routineId, a.dayId, a.iteration);
  }

  testDash('planned: the button begins, the name shows the exercises', (tester) async {
    final dash = await pump(tester);
    expect(find.text('Treino de hoje'), findsOneWidget);
    expect(find.textContaining('4\u00A0exercícios'), findsOneWidget);
    expect(find.textContaining('18\u00A0séries'), findsOneWidget);
    expect(find.textContaining('52\u00A0min'), findsOneWidget);

    await tester.tap(find.text('Começar treino'));
    await tester.pumpAndSettle();
    expect(gymArgs(dash), (true, 1, peito.id, 1));

    dash.pushed.clear();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Peito e tríceps'));
    await tester.pumpAndSettle();
    expect(gymArgs(dash), (false, 1, peito.id, 1));
  });

  testDash('open and stored: goes on in the same workout', (tester) async {
    await tester.runAsync(
      () => SharedPreferencesAsync().setString(
        PREFS_WORKOUT_PROGRESS,
        json.encode(
          WorkoutProgress(
            dayId: pernas.id!,
            iteration: 1,
            currentPageKey: 'start',
            workoutStart: dashNow.subtract(const Duration(minutes: 21)),
            validUntil: dashNow.add(const Duration(hours: 4)),
            pages: {for (var i = 0; i < 7; i++) '$i': const StoredPageProgress(done: true)},
          ).toJson(),
        ),
      ),
    );
    final dash = await pump(tester, sessions: [dashSession(0, pernas, sets: 7, open: true)]);
    expect(find.text('Treino aberto'), findsOneWidget);
    expect(find.text('7 de 24\u00A0séries'), findsOneWidget);
    expect(tester.widget<FreyaBar>(find.byType(FreyaBar)).value, 7 / 24);
    expect(find.text('Começar treino'), findsNothing);
    expect(find.text('Outro treino'), findsNothing);
    await tester.tap(find.text('Continuar treino'));
    await tester.pumpAndSettle();
    expect(dash.pushed.single.arguments, isA<FreyaContinueWorkout>());
    expect(gymArgs(dash), (false, 1, pernas.id, 1));
  });

  testDash('ended without an end time: done, today and in the week', (tester) async {
    await seedTrainingDays(tester, {1, 2, 5});
    final s = dashSession(0, peito, sets: 7, open: true);
    await tester.runAsync(
      () => SharedPreferencesAsync().setStringList('freyaEndedWorkouts', [s.id!]),
    );
    await pump(tester, sessions: [...dashSessions, s]);
    expect(find.text('Treino de hoje feito'), findsOneWidget);
    expect(find.text('2 de 3\u00A0dias de treino'), findsOneWidget);
  });

  testDash('what was stored does not come back once gym mode was opened', (tester) async {
    await tester.runAsync(
      () => SharedPreferencesAsync().setString(
        PREFS_WORKOUT_PROGRESS,
        json.encode(
          WorkoutProgress(
            dayId: peito.id!,
            iteration: 1,
            currentPageKey: 'start',
            workoutStart: dashNow.subtract(const Duration(minutes: 21)),
            validUntil: dashNow.add(const Duration(hours: 4)),
            pages: const {'a': StoredPageProgress(done: true)},
          ).toJson(),
        ),
      ),
    );
    await pump(tester, sessions: []);
    expect(find.text('Treino aberto'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(FreyaTodayCard)));
    final gym = container.read(gymStateProvider.notifier)..initData(dashRoutine(), peito.id!, 1);
    await tester.pumpAndSettle();
    gym.clear();
    await tester.pumpAndSettle();
    expect(find.text('Começar treino'), findsOneWidget);
  });

  testDash("the plan's days fail to load: it can be tried again", (tester) async {
    var tries = 0;
    await pumpDash(
      tester,
      cards: _cards,
      overrides: [
        ...dashOverrides(routines: () => StubRoutines([dashRoutine(hydrated: false)])),
        routineHydrationProvider(1).overrideWith((ref) async {
          tries++;
          throw StateError('no');
        }),
      ],
    );
    final before = tries;
    await tester.tap(find.text('Tentar de novo').first);
    await tester.pumpAndSettle();
    expect(tries, greaterThan(before));
  });

  testDash('open but begun elsewhere: shows it, never "Continuar"', (tester) async {
    final dash = await pump(tester, sessions: [dashSession(0, pernas, sets: 7, open: true)]);
    expect(find.text('7 de 24\u00A0séries'), findsOneWidget);
    expect(find.text('Continuar treino'), findsNothing);
    await tester.tap(find.text('Abrir treino'));
    await tester.pumpAndSettle();
    expect(dash.pushed.single.arguments, isNot(isA<FreyaContinueWorkout>()));
    expect(gymArgs(dash), (false, 1, pernas.id, 1));
  });

  testDash("open in a routine that isn't here", (tester) async {
    await pump(
      tester,
      sessions: [dashSession(0, null, sets: 3, open: true).copyWith(routineId: 9)],
    );
    expect(find.text('Treino aberto'), findsOneWidget);
    expect(find.text('3\u00A0séries registradas'), findsOneWidget);
    await tester.tap(find.text('Escolher treino'));
    await tester.pumpAndSettle();
    expect(find.byType(FreyaWorkoutsScreen), findsOneWidget);
  });

  testDash('the next program does not hide the workout of today', (tester) async {
    await pump(
      tester,
      routines: () => StubRoutines([
        Routine(id: 2, name: 'Depois', start: dashDay(61), end: dashDay(120)),
        dashRoutine(),
      ]),
    );
    expect(find.text('Peito e tríceps'), findsOneWidget);
    await tester.tap(find.text('Outro treino'));
    await tester.pumpAndSettle();
    expect(find.text('Pernas'), findsOneWidget);
  });

  testDash('done: no start button, the next workout named', (tester) async {
    await pump(tester, sessions: [dashSession(0, peito)]);
    expect(find.text('Treino de hoje feito'), findsOneWidget);
    expect(find.text('18\u00A0séries · 52\u00A0min'), findsOneWidget);
    expect(find.text('Começar treino'), findsNothing);
    await tester.tap(find.text('Próximo: Pernas · sexta'));
    await tester.pumpAndSettle();
    expect(find.byType(FreyaWorkoutsScreen), findsOneWidget);
  });

  testDash('rest day, and a day outside the routine', (tester) async {
    await pump(tester, routines: () => StubRoutines([dashRoutine(todayDay: descanso)]));
    expect(find.text('Dia de descanso'), findsOneWidget);
    expect(find.text('Próximo treino: Pernas · sexta'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, routines: () => StubRoutines([dashRoutine(today: false)]));
    expect(find.text('Nenhum treino marcado'), findsOneWidget);
    expect(find.text('Escolher treino'), findsOneWidget);
  });

  testDash('offline before the plan was loaded: says so, keeps the name', (tester) async {
    await pump(
      tester,
      online: false,
      routines: () => StubRoutines([dashRoutine(hydrated: false)]),
    );
    expect(find.text('Força 3x por semana'), findsOneWidget);
    expect(find.textContaining('Sem internet.'), findsOneWidget);
    expect(find.text('Tentar de novo'), findsOneWidget);
  });

  testDash('loading and failing', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, routines: LoadingRoutines.new);
    expect(find.bySemanticsLabel('Treino de hoje, carregando'), findsOneWidget);
    expect(find.text('Nenhuma rotina ativa'), findsNothing);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    await pump(tester, routines: ErrorRoutines.new);
    expect(find.text('Não foi possível carregar.'), findsWidgets);
    expect(find.text('Tentar de novo'), findsNWidgets(2)); // today and the week
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1)); // riverpod's retries
  });

  testDash('"Tentar de novo" does try again', (tester) async {
    var builds = 0;
    await pump(
      tester,
      routines: () => FailingOnce(() => builds++ == 0, [dashRoutine()]),
    );
    await tester.tap(find.text('Tentar de novo').first);
    await tester.pumpAndSettle();
    expect(find.text('Peito e tríceps'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));

    // Offline it asks the network again.
    final network = CountingNetwork();
    await pumpDash(
      tester,
      cards: _cards,
      overrides: dashOverrides(
        network: network,
        routines: () => StubRoutines([dashRoutine(hydrated: false)]),
      ),
    );
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(network.checks, 1);
  });

  testDash('until the sessions arrive it never offers to begin', (tester) async {
    final sessions = StreamController<List<WorkoutSession>>();
    addTearDown(() => unawaited(sessions.close()));
    await pumpDash(
      tester,
      cards: _cards,
      overrides: dashOverrides(sessions: sessions.stream),
    );
    expect(find.text('Começar treino'), findsNothing);
    sessions.add([dashSession(0, peito)]);
    await tester.pumpAndSettle();
    expect(find.text('Treino de hoje feito'), findsOneWidget);
  });

  group('the other workouts', () {
    testDash("without today's, in the routine's order", (tester) async {
      await pump(tester);
      await tester.tap(find.text('Outro treino'));
      await tester.pumpAndSettle();
      expect(find.text('Costas e bíceps'), findsOneWidget);
      expect(find.text('Pernas'), findsOneWidget);
      expect(find.text('Peito e tríceps'), findsNothing);
      expect(find.text('Descanso'), findsNothing);
    });

    testDash('the play button begins, the row shows; both close the list', (tester) async {
      for (final begin in [true, false]) {
        await tester.pumpWidget(const SizedBox());
        final dash = await pump(tester);
        await tester.tap(find.text('Outro treino'));
        await tester.pumpAndSettle();
        await tester.tap(begin ? find.byTooltip('Começar Pernas') : find.text('Pernas'));
        await tester.pumpAndSettle();
        expect(gymArgs(dash), (begin, 1, pernas.id, 1));
        expect(find.byType(FreyaWorkoutsScreen, skipOffstage: false), findsNothing);
      }
    });

    testDash('the routine is one tap away', (tester) async {
      final dash = await pump(tester);
      await tester.tap(find.text('Outro treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver rotina'));
      await tester.pumpAndSettle();
      expect(dash.pushed.single, (name: RoutineScreen.routeName, arguments: 1));
    });
  });

  group('the week', () {
    testDash('counts days trained of days set, a mark and a name per day', (tester) async {
      final semantics = tester.ensureSemantics();
      await seedTrainingDays(tester, {1, 2, 5});
      await pump(tester);
      expect(find.text('1 de 3\u00A0dias de treino'), findsOneWidget);
      for (final label in [
        RegExp('^segunda.*, feito', caseSensitive: false),
        RegExp('^terça.*hoje', caseSensitive: false),
        RegExp('^sexta', caseSensitive: false),
      ]) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: '$label');
      }
      expect(find.text('Definir dias de treino'), findsNothing);
      semantics.dispose();
      await tester.tap(find.byKey(const ValueKey('freya-week-open')));
      await tester.pumpAndSettle();
      expect(find.byType(FreyaWeeklySummaryScreen), findsOneWidget);
    });

    testDash('a missed day only once synced, with the notice; dismissed for good', (tester) async {
      await seedTrainingDays(tester, {1, 5});
      final past = [dashSession(-7, peito)];
      await pump(tester, sessions: past, synced: false);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
      expect(find.text('Dispensar'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await pump(tester, sessions: past);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.text(bannerMissed(ReminderLang.ptBr, 1)), findsOneWidget);
      await tester.tap(find.text('Dispensar'));
      await tester.pumpAndSettle();
      expect(find.text('Dispensar'), findsNothing);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget); // the day stays marked

      await tester.pumpWidget(const SizedBox());
      await pump(tester, sessions: past);
      expect(find.text('Dispensar'), findsNothing);
    });

    testDash('a workout still open is not a day trained yet', (tester) async {
      await seedTrainingDays(tester, {1, 2, 5});
      await pump(tester, sessions: [...dashSessions, dashSession(0, peito, sets: 7, open: true)]);
      expect(find.text('1 de 3\u00A0dias de treino'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, sessions: [...dashSessions, dashSession(0, peito)]);
      expect(find.text('2 de 3\u00A0dias de treino'), findsOneWidget);
    });

    testDash('the summary behind it says the same while a workout is open', (tester) async {
      await seedTrainingDays(tester, {1, 2, 5});
      Future<String> summary(WorkoutSession today) async {
        await tester.pumpWidget(const SizedBox());
        await pump(tester, sessions: [...dashSessions, today]);
        await tester.tap(find.byKey(const ValueKey('freya-week-open')));
        await tester.pumpAndSettle();
        return tester.widget<Text>(find.byKey(const ValueKey('freya-week-headline'))).data!;
      }

      expect(await summary(dashSession(0, peito, sets: 7, open: true)), contains('1 de 3'));
      expect(await summary(dashSession(0, peito)), contains('2 de 3'));
    });

    testDash('without training days an open workout is not counted, a finished one is', (
      tester,
    ) async {
      await pump(
        tester,
        sessions: [...dashSessions, dashSession(0, peito, sets: 7, open: true)],
      );
      expect(find.text('1\u00A0treino nesta semana'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testDash('a workout on another day is a plus, explained', (tester) async {
      await seedTrainingDays(tester, {5});
      await pump(tester);
      expect(find.byIcon(Icons.add_rounded), findsOneWidget);
      expect(find.textContaining('é um treino extra'), findsOneWidget);
    });

    testDash('without days set it counts, and offers to set them', (tester) async {
      await pump(tester);
      expect(find.text('1\u00A0treino nesta semana'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.textContaining('treino extra'), findsNothing);
      await tester.tap(find.text('Definir dias de treino'));
      await tester.pumpAndSettle();
      expect(find.byType(FreyaTrainingDaysScreen), findsOneWidget);
    });

    testDash('with the reminders off there is nothing to set', (tester) async {
      await pump(tester, reminders: false);
      expect(find.text('Definir dias de treino'), findsNothing);
    });
  });
}
