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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_edit_screen.dart';
import 'package:wger/features/routines/screens/routine_logs_screen.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/gym_ui/routines/freya_routine_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../../reminders/helpers.dart' show LoadingRoutines, freshPrefs, initTz;
import '../dashboard/dash_fixture.dart' show CountingNetwork, dashSession;
import '../finders.dart';
import '../freya_a11y.dart';
import 'routines_fixture.dart';

const _route = RoutineScreen.routeName;

/// The day with the big button.
String? _big(WidgetTester t) =>
    t.widgetList<FreyaPrimaryButton>(find.byType(FreyaPrimaryButton)).singleOrNull?.label;

Future<void> _menu(WidgetTester t, String item) async {
  await t.tap(find.byTooltip('Mais'));
  await t.pumpAndSettle();
  await t.tap(find.text(item));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testPage('the days in their order, each with its sets and when it comes', (t) async {
    await pumpPage(t, _route, arguments: 1, height: 1600);
    expect(find.text('Força 3x por semana'), findsOneWidget);
    expect(find.textContaining('Três treinos por semana'), findsOneWidget);
    final tops = [
      for (final n in ['Costas e bíceps', 'Peito e tríceps', 'Descanso', 'Pernas'])
        t.getTopLeft(find.text(n)).dy,
    ];
    expect(tops, [...tops]..sort());
    // 4 + 3 + 1 + 3 + 3
    expect(spoken('14 séries'), findsOneWidget);
    expect(find.text('hoje'), findsOneWidget);
    expect(find.text('amanhã'), findsOneWidget);
    expect(spoken('quinta-feira'), findsOneWidget);
    // Yesterday's has no day to come
    expect(find.textContaining('seg'), findsNothing);
  });

  testPage("today's day has the big button, the others a small one; both begin it", (t) async {
    final p = await pumpPage(t, _route, arguments: 1, height: 1600);
    expect(_big(t), 'Começar Peito e tríceps');
    expect(find.byType(FreyaSquareButton), findsNWidgets(2));
    for (final (button, day) in [
      (find.byType(FreyaPrimaryButton), peito.id),
      (find.byTooltip('Começar Pernas'), pernas.id),
    ]) {
      await t.tap(button);
      await t.pumpAndSettle();
      expect(p.pushed.last.name, GymModeScreen.routeName);
      final args = p.pushed.last.arguments! as FreyaBeginWorkout;
      expect((args.routineId, args.dayId, args.iteration), (1, day, 1));
      p.navigator.currentState!.pop();
      await t.pumpAndSettle();
    }
  });

  for (final (name, sessions, big) in [
    ('done today: the next one', [dashSession(0, peito)], 'Começar Pernas'),
    ('still open: itself', [dashSession(0, peito, open: true)], 'Começar Peito e tríceps'),
    (
      'another day trained today: the next one, as on the Dashboard',
      [dashSession(0, costas)],
      'Começar Pernas',
    ),
    (
      'left without an end long ago: done all the same',
      // 04:20 in the morning; it is past noon now
      [dashSession(0, peito, open: true, hourUtc: 4)],
      'Começar Pernas',
    ),
    ('another day begun today: that one', [dashSession(0, pernas, open: true)], 'Começar Pernas'),
    ('done a week ago: itself', [dashSession(-7, peito)], 'Começar Peito e tríceps'),
  ]) {
    testPage('which day is next, $name', (t) async {
      await pumpPage(
        t,
        _route,
        arguments: 1,
        height: 1600,
        sessions: Stream.value(sessions),
      );
      expect(_big(t), big);
    });
  }

  testPage('the last of a round done: the first of the next one, with its own plan', (t) async {
    final cycle = [
      for (final (i, offset) in [(1, -2), (2, 2)])
        for (final (d, day) in [costas, pernas].indexed)
          DayData(
            iteration: i,
            date: dashDay(offset + 2 * d),
            day: day,
            slots: [
              slotOf([planned(bench, 3, weight: 50 + 10 * i)]),
            ],
          ),
    ];
    final p = await pumpPage(
      t,
      _route,
      arguments: 1,
      height: 1600,
      routines: [sampleRoutine(from: -2, days: cycle)],
      sessions: Stream.value([dashSession(0, pernas), dashSession(-2, costas)]),
    );
    expect(_big(t), 'Começar Costas e bíceps');
    expect(find.text('quinta'), findsNothing);
    expect(spokenTexts(t), contains('3 séries · 8–10 × 70 kg · 2 RiR · descanso 2 min'));
    // Last round's "done" is not the next one's
    expect(spoken('Feito'), findsOneWidget);
    await t.tap(find.byType(FreyaPrimaryButton));
    await t.pumpAndSettle();
    final args = p.pushed.last.arguments! as FreyaBeginWorkout;
    expect((args.dayId, args.iteration), (costas.id, 2));
  });

  testPage('a day trained in this round has a check', (t) async {
    await pumpPage(
      t,
      _route,
      arguments: 1,
      height: 1600,
      sessions: Stream.value([dashSession(-1, costas), dashSession(-5, pernas)]),
    );
    expect(spoken('Feito'), findsOneWidget);
    final check = t.getCenter(spoken('Feito')).dy;
    expect(check, lessThan(t.getTopLeft(find.text('Peito e tríceps')).dy));
  });

  testPage('only the routine of today has the big button', (t) async {
    for (final other in [
      sampleRoutine(id: 2, from: 3),
      sampleRoutine(id: 2, from: -30),
    ]) {
      await pumpPage(
        t,
        _route,
        arguments: 2,
        height: 1600,
        routines: [sampleRoutine(), other],
      );
      expect(_big(t), null);
      expect(find.byTooltip('Começar Pernas'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    }
  });

  testPage('a slot without exercises draws nothing', (t) async {
    await pumpPage(
      t,
      _route,
      arguments: 1,
      routines: [
        sampleRoutine(
          days: [
            DayData(
              iteration: 1,
              date: dashDay(0),
              day: peito,
              slots: [
                slotOf(const []),
                slotOf([planned(bench, 3)]),
              ],
            ),
          ],
        ),
      ],
    );
    expect(find.byType(Divider), findsOneWidget);
  });

  testPage('until the workouts arrive no day is the next', (t) async {
    final sessions = StreamController<List<WorkoutSession>>();
    addTearDown(() => unawaited(sessions.close()));
    await pumpPage(t, _route, arguments: 1, sessions: sessions.stream);
    expect(_big(t), null);
    sessions.add(const []);
    await t.pumpAndSettle();
    expect(_big(t), 'Começar Peito e tríceps');
  });

  testPage('a routine that is over has no next day', (t) async {
    await pumpPage(
      t,
      _route,
      arguments: 1,
      routines: [
        sampleRoutine(
          from: -40,
          to: -10,
          days: [
            DayData(iteration: 1, date: dashDay(-40), day: peito, slots: const []),
          ],
        ),
      ],
    );
    expect(_big(t), null);
    expect(find.byTooltip('Começar Peito e tríceps'), findsOneWidget);
  });

  testPage('an exercise has its plan, a line for each way it is planned', (t) async {
    await pumpPage(t, _route, arguments: 1, height: 1600);
    expect(find.text('Supino inclinado com halteres'), findsOneWidget);
    final said = spokenTexts(t);
    for (final line in [
      '4 séries · 8–10 × 22,5 kg · 2 RiR · descanso 2 min',
      '3 séries · 8–10 × 60 kg · 2 RiR · descanso 2 min',
      '1 série · 6–8 × 65 kg · 2 RiR · descanso 2 min',
    ]) {
      expect(said, contains(line));
    }
    expect(find.text('Supersérie · Sem descanso entre os dois'), findsOneWidget);
  });

  test('sets the plan allows on top are a range', () {
    SetConfigData of(num? sets, num? most) =>
        SetConfigData(exerciseId: 1, slotEntryId: 1, nrOfSets: sets, maxNrOfSets: most);
    expect(freyaSetCount(of(4, 5)), '4–5');
    expect(freyaSetCount(of(4, 4)), '4');
    expect(freyaSetCount(of(4, null)), '4');
    expect(freyaSetCount(of(null, null)), '1');
  });

  testPage('an exercise opens its page', (t) async {
    final p = await pumpPage(t, _route, arguments: 1, height: 1600);
    await t.tap(find.text('Crucifixo'));
    await t.pumpAndSettle();
    expect(p.pushed.last, (name: ExerciseDetailScreen.routeName, arguments: fly));
  });

  testPage('the logs and the edit page are behind "Mais"; editing needs the internet', (t) async {
    final p = await pumpPage(t, _route, arguments: 1);
    await _menu(t, 'Registros de treinos');
    expect(p.pushed.last, (name: WorkoutLogsScreen.routeName, arguments: 1));
    p.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await _menu(t, 'Editar rotina');
    expect(p.pushed.last, (name: RoutineEditScreen.routeName, arguments: 1));
    await t.pumpWidget(const SizedBox());
    await pumpPage(t, _route, arguments: 1, online: false);
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    expect(find.text('Editar rotina'), findsNothing);
    expect(find.text('Registros de treinos'), findsOneWidget);
    expect(find.text('Excluir rotina'), findsOneWidget);
  });

  testPage('deleting asks first, then leaves the page', (t) async {
    final p = await pumpPage(t, _route, arguments: 1);
    await _menu(t, 'Excluir rotina');
    expect(p.routines.calls, isEmpty);
    await t.tap(find.text('Cancelar'));
    await t.pumpAndSettle();
    expect(p.routines.calls, isEmpty);
    expect(find.byType(FreyaRoutinePage), findsOneWidget);
    await _menu(t, 'Excluir rotina');
    await t.tap(find.text('Excluir').last);
    await t.pumpAndSettle();
    expect(p.routines.calls, ['delete 1']);
    expect(find.text('home'), findsOneWidget);
  });

  testPage('a routine not loaded yet loads by itself; a failure can be tried again', (t) async {
    final routines = SampleRoutines([sampleRoutine(hydrated: false)])..failure = StateError('x');
    await pumpPage(t, _route, arguments: 1, notifier: () => routines);
    expect(routines.calls, ['fetch 1']);
    expect(spoken('Rotina, não carregou'), findsOneWidget);
    expect(find.text('Sem dias de treino'), findsNothing);
    routines.loaded = sampleRoutine();
    await t.tap(spoken('Tentar de novo'));
    await t.pumpAndSettle();
    expect(routines.calls, ['fetch 1', 'fetch 1']);
    expect(_big(t), 'Começar Peito e tríceps');
  });

  testPage('offline a routine not loaded says so, and asks the server nothing', (t) async {
    final network = CountingNetwork();
    final p = await pumpPage(
      t,
      _route,
      arguments: 1,
      network: network,
      routines: [sampleRoutine(hydrated: false)],
    );
    expect(find.text('Rotina não baixada'), findsOneWidget);
    await t.tap(spoken('Tentar de novo'));
    await t.pumpAndSettle();
    expect(network.checks, 1);
    expect(p.routines.calls, isEmpty);
    // It can still be deleted
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    await t.tap(find.text('Excluir rotina'));
    await t.pumpAndSettle();
    await t.tap(find.text('Excluir'));
    await t.pumpAndSettle();
    expect(p.routines.calls, ['delete 1']);
  });

  testPage('a routine without days leads to its edit page', (t) async {
    final p = await pumpPage(t, _route, arguments: 1, routines: [sampleRoutine(days: const [])]);
    expect(find.text('Sem dias de treino'), findsOneWidget);
    await t.tap(find.text('Editar rotina'));
    await t.pumpAndSettle();
    expect(p.pushed.last, (name: RoutineEditScreen.routeName, arguments: 1));
  });

  testPage('a day says what it is for and of which kind', (t) async {
    await pumpPage(
      t,
      _route,
      arguments: 1,
      routines: [
        sampleRoutine(
          days: [
            DayData(
              iteration: 1,
              date: dashDay(0),
              day: Day(
                id: 9,
                routineId: 1,
                name: 'Circuito',
                description: 'Sem parar',
                type: DayType.amrap,
              ),
              slots: const [],
            ),
          ],
        ),
      ],
    );
    expect(find.text('Sem parar'), findsOneWidget);
    expect(find.textContaining('AMRAP'), findsOneWidget);
  });

  testPage('loading and not loaded', (t) async {
    await pumpPage(
      t,
      _route,
      arguments: 1,
      notifier: LoadingRoutines.new,
    );
    expect(spoken('Rotina, carregando'), findsOneWidget);
    final routines = FailingRoutines([sampleRoutine()]);
    await t.pumpWidget(const SizedBox());
    await pumpPage(
      t,
      _route,
      arguments: 1,
      notifier: () => routines,
    );
    routines.failing = false;
    await t.tap(spoken('Tentar de novo'));
    await t.pumpAndSettle();
    expect(_big(t), 'Começar Peito e tríceps');
  });

  testPage('a routine that is gone closes the page', (t) async {
    await pumpPage(t, _route, arguments: 99);
    expect(find.text('home'), findsOneWidget);
  });

  testPage('the fields of the edit page do not touch each other', (t) async {
    await pumpPage(t, RoutineEditScreen.routeName, arguments: 1, height: 2000);
    Rect field(String key) => t.getRect(find.byKey(Key('field-$key')));
    final fields = [
      for (final k in ['name', 'description', 'start-date', 'end-date']) field(k),
    ];
    for (final (i, f) in fields.skip(1).indexed) {
      expect(f.top - fields[i].bottom, greaterThanOrEqualTo(6));
    }
  });

  for (final scale in [1.0, 2.0]) {
    testPage('everything can be touched and has a name, text at $scale', (t) async {
      await pumpPage(t, _route, arguments: 1, textScale: scale, width: 375, height: 3600);
      await expectTouchable(t);
    });
  }
}
