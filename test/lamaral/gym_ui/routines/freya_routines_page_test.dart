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
import 'package:wger/core/form_screen.dart';
import 'package:wger/features/exercises/screens/add_exercise_screen.dart';
import 'package:wger/features/exercises/screens/exercises_screen.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/screens/routine_list_screen.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/routines/freya_routines_page.dart';

import '../../reminders/helpers.dart' show LoadingRoutines, freshPrefs, initTz;
import '../finders.dart';
import '../freya_a11y.dart';
import 'routines_fixture.dart';

const _route = RoutineListScreen.routeName;

/// A routine whose loading the test ends.
class _SlowRoutines extends SampleRoutines {
  _SlowRoutines(super._routines);

  final gate = Completer<void>();

  @override
  Future<Routine> fetchAndSetRoutineFull(int routineId) async {
    await gate.future;
    return super.fetchAndSetRoutineFull(routineId);
  }
}

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testPage("today's routine is first and says how far it is; the others have their dates", (
    t,
  ) async {
    await pumpPage(t, _route, routines: sampleRoutines().reversed.toList());
    final names = ['Força 3x por semana', 'Hipertrofia, tronco e pernas', 'Adaptação'];
    final tops = [for (final n in names) t.getTopLeft(find.text(n)).dy];
    expect(tops, [...tops]..sort());
    expect(find.text('semana 1 de 9'), findsOneWidget);
    expect(find.textContaining('semana '), findsOneWidget);
    expect(find.text('28~dez – 27~fev~2027'.replaceAll('~', '\u00A0')), findsOneWidget);
    expect(find.text('10~out – 27~dez'.replaceAll('~', '\u00A0')), findsOneWidget);
    expect(spoken('de 10 de outubro a 27 de dezembro'), findsOneWidget);
    expect(spoken('de 28 de dezembro a 27 de fevereiro de 2027'), findsOneWidget);
  });

  testPage('in English the year has its comma', (t) async {
    await pumpPage(t, _route, locale: const Locale('en'));
    expect(find.text('Dec~28 – Feb~27,~2027'.replaceAll('~', '\u00A0')), findsOneWidget);
    expect(find.text('week 1 of 9'), findsOneWidget);
  });

  test('the bar is what is over: nothing on the first day, and not full on the last', () {
    final routine = sampleRoutine(from: 0, to: 9);
    expect(freyaRoutineShare(routine, dashDay(0)), 0);
    expect(freyaRoutineShare(routine, dashDay(5)), 0.5);
    expect(freyaRoutineShare(routine, dashDay(9)), 0.9);
    expect(freyaRoutineShare(routine, dashDay(30)), 1);
  });

  group('the week of a routine', () {
    Routine of(DateTime start, DateTime end) =>
        Routine(id: 1, name: 'x', start: start, end: end, created: start);
    for (final (name, start, end, today, expected) in [
      ('first day', DateTime(2026, 3, 2), DateTime(2026, 3, 29), DateTime.utc(2026, 3, 2), (1, 4)),
      ('seventh', DateTime(2026, 3, 2), DateTime(2026, 3, 29), DateTime.utc(2026, 3, 8), (1, 4)),
      ('eighth', DateTime(2026, 3, 2), DateTime(2026, 3, 29), DateTime.utc(2026, 3, 9), (2, 4)),
      // An hour less on the 29th in Berlin
      ('last', DateTime(2026, 3, 2), DateTime(2026, 3, 29), DateTime.utc(2026, 3, 29), (4, 4)),
      (
        'a started week',
        DateTime(2026, 3, 2),
        DateTime(2026, 3, 30),
        DateTime.utc(2026, 3, 30),
        (5, 5),
      ),
      ('one day', DateTime(2026, 3, 2), DateTime(2026, 3, 2), DateTime.utc(2026, 3, 2), (1, 1)),
    ]) {
      test(name, () => expect(freyaRoutineWeek(of(start, end), today), expected));
    }
  });

  testPage("the bar of today's routine shows how much of it is over", (t) async {
    await pumpPage(t, _route, routines: [sampleRoutine(from: -10, to: 9)]);
    expect(t.widget<FreyaBar>(find.byType(FreyaBar)).value, 0.5);
  });

  testPage('a tap loads the routine in full, then opens it', (t) async {
    final p = await pumpPage(t, _route);
    await t.tap(find.text('Adaptação'));
    await t.pumpAndSettle();
    expect(p.routines.calls, ['fetch 2']);
    expect(p.pushed.last, (name: RoutineScreen.routeName, arguments: 2));
  });

  testPage('while one loads it says so, and no second one starts', (t) async {
    final slow = _SlowRoutines(sampleRoutines());
    final p = await pumpPage(
      t,
      _route,
      notifier: () => slow,
    );
    await t.tap(find.text('Adaptação'));
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.tap(find.text('Força 3x por semana'));
    await t.pump();
    slow.gate.complete();
    await t.pumpAndSettle();
    expect(slow.calls, ['fetch 2']);
    expect(p.pushed.last.arguments, 2);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testPage('a routine that fails to load opens too, and says so', (t) async {
    final p = await pumpPage(
      t,
      _route,
      routines: [sampleRoutine(id: 2, name: 'Adaptação', hydrated: false)],
    );
    p.routines.failure = StateError('no');
    await t.tap(find.text('Adaptação'));
    await t.pumpAndSettle();
    expect(p.pushed.last.arguments, 2);
    expect(spoken('Rotina, não carregou'), findsOneWidget);
  });

  testPage('offline a routine opens without asking the server, and a missing one is marked', (
    t,
  ) async {
    final p = await pumpPage(
      t,
      _route,
      online: false,
      routines: [
        sampleRoutine(),
        sampleRoutine(id: 2, name: 'Adaptação', from: -80, to: -2, hydrated: false),
      ],
    );
    expect(find.text('Sem internet'), findsOneWidget);
    await t.tap(find.text('Adaptação'));
    await t.pumpAndSettle();
    expect(p.pushed.last.arguments, 2);
    expect(find.text('Rotina não baixada'), findsOneWidget);
    p.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.text('Força 3x por semana'));
    await t.pumpAndSettle();
    expect(p.pushed.last.arguments, 1);
    expect(p.routines.calls, isEmpty);
  });

  testPage('"+" opens the form; offline it is off, because the server numbers a routine', (
    t,
  ) async {
    var p = await pumpPage(t, _route);
    await t.tap(find.byTooltip('Nova rotina'));
    await t.pumpAndSettle();
    expect(p.pushed.last.name, FormScreen.routeName);
    await t.pumpWidget(const SizedBox());
    p = await pumpPage(t, _route, online: false);
    await t.tap(find.byTooltip('Nova rotina'));
    await t.pumpAndSettle();
    expect(p.pushed.length, 1);
  });

  testPage('the exercises are behind "Mais"; sending one needs the internet', (t) async {
    final p = await pumpPage(t, _route);
    for (final (item, route) in [
      ('Exercícios', ExercisesScreen.routeName),
      ('Enviar um exercício', AddExerciseScreen.routeName),
    ]) {
      await t.tap(find.byTooltip('Mais'));
      await t.pumpAndSettle();
      await t.tap(find.text(item));
      await t.pumpAndSettle();
      expect(p.pushed.last.name, route);
      p.navigator.currentState!.pop();
      await t.pumpAndSettle();
    }
    await t.pumpWidget(const SizedBox());
    await pumpPage(t, _route, online: false);
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    expect(find.text('Exercícios'), findsOneWidget);
    expect(find.text('Enviar um exercício'), findsNothing);
  });

  testPage('no routine, still loading and not loaded are three different things', (t) async {
    await pumpPage(t, _route, routines: const []);
    expect(find.text('Sem rotina'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await pumpPage(
      t,
      _route,
      notifier: LoadingRoutines.new,
    );
    expect(spoken('Rotinas, carregando'), findsOneWidget);
    expect(find.text('Sem rotina'), findsNothing);
    await t.pumpWidget(const SizedBox());
    final routines = FailingRoutines(sampleRoutines());
    await pumpPage(
      t,
      _route,
      notifier: () => routines,
    );
    expect(spoken('Rotinas, não carregou'), findsOneWidget);
    routines.failing = false;
    await t.tap(spoken('Tentar de novo'));
    await t.pumpAndSettle();
    expect(find.text('Adaptação'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testPage('everything can be touched and has a name, text at $scale', (t) async {
      await pumpPage(t, _route, textScale: scale, width: 375, height: 1400);
      await expectTouchable(t);
    });
  }
}
