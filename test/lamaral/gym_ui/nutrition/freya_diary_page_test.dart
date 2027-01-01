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
import 'package:mockito/mockito.dart';
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';

import '../finders.dart';
import '../freya_a11y.dart';
import 'nutri_fixture.dart';

const _route = NutritionalDiaryScreen.routeName;

void main() {
  Future<Nutri> open(
    WidgetTester t, {
    DateTime? day,
    Stream<List<LogItem>>? logs,
    List<LogItem>? list,
    double scale = 1,
    double width = 393,
  }) => pumpNutri(
    t,
    _route,
    arguments: NutritionalDiaryArguments(
      nutriPlan().copyWith(meals: nutriMeals(), diaryEntries: list ?? nutriLogs()),
      day ?? DateTime(2026, 12, 29),
    ),
    height: 4000,
    textScale: scale,
    width: width,
    overrides: (n) => nutriOverrides(n, logsFrom: logs, logs: list),
  );

  testNutri('the day: its sums against the goals and the meals in the order they were eaten', (
    t,
  ) async {
    await open(t);
    expect(find.text('Ter, 29 dez'), findsOneWidget);
    expect(spoken('1.070 de 2.400~kcal'), findsOneWidget);
    expect(find.text('Açúcar'), findsOneWidget);
    final tops = [
      for (final m in ['Café da manhã', 'Fora das refeições', 'Almoço'])
        t.getTopLeft(find.text(m)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(find.text('Antes do treino'), findsOneWidget);
  });

  testNutri('only that day', (t) async {
    await open(t, day: DateTime(2026, 12, 28));
    expect(find.text('Filé de tilápia assado'), findsOneWidget);
    expect(find.text('Ovo mexido'), findsNothing);
  });

  testNutri('one time is said once, different ones on their rows', (t) async {
    await open(t);
    expect(find.text('07:42'), findsOneWidget);
    final late = nutriLogs()[1].copyWith(datetime: DateTime(2026, 12, 29, 8, 15));
    await open(t, list: [nutriLogs()[0], late]);
    expect(find.text('07:42'), findsOneWidget);
    expect(find.text('08:15'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('08:15')).dy,
      greaterThan(t.getTopLeft(find.text('Ovo mexido')).dy),
    );
  });

  testNutri('an entry is deleted after a question, and goes', (t) async {
    final logs = StreamController<List<LogItem>>();
    addTearDown(logs.close);
    logs.add(nutriLogs());
    final n = await open(t, logs: logs.stream);
    when(
      n.repo.deleteLogLocalDrift(any),
    ).thenAnswer(
      (i) async => logs.add(nutriLogs()..removeWhere((l) => l.id == i.positionalArguments[0])),
    );
    await t.tap(find.byTooltip('Excluir Ovo mexido'));
    await t.pumpAndSettle();
    verifyNever(n.repo.deleteLogLocalDrift(any));
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(n.repo.deleteLogLocalDrift('2-29-7')).called(1);
    expect(find.text('Ovo mexido'), findsNothing);
    expect(spoken('890 de 2.400~kcal'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testNutri('an entry that a sync takes away while the question is open', (t) async {
    final logs = StreamController<List<LogItem>>();
    addTearDown(logs.close);
    logs.add(nutriLogs());
    final n = await open(t, logs: logs.stream);
    await t.tap(find.byTooltip('Excluir Ovo mexido'));
    await t.pumpAndSettle();
    logs.add([nutriLogs().first]);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(AlertDialog), findsNothing);
    verify(n.repo.deleteLogLocalDrift('2-29-7')).called(1);
  });

  testNutri('entries of a deleted meal stand with those of no meal', (t) async {
    await pumpNutri(
      t,
      _route,
      arguments: NutritionalDiaryArguments(nutriPlan(), DateTime(2026, 12, 29)),
      height: 4000,
      overrides: (n) => nutriOverrides(n, meals: [nutriMeals().first]),
    );
    expect(find.text('Fora das refeições'), findsOneWidget);
    expect(find.text('640\u00A0kcal'), findsOneWidget);
  });

  testNutri('a day without entries says so', (t) async {
    await open(t, list: []);
    expect(find.text('Nada registrado'), findsOneWidget);
    expect(find.text('Energia'), findsNothing);
  });

  for (final (scale, width) in [(1.0, 393.0), (2.0, 375.0), (2.0, 320.0), (3.1, 375.0)]) {
    testNutri('fits at $scale on $width', (t) async {
      await open(t, scale: scale, width: width);
      expect(t.takeException(), isNull);
      await expectTouchable(t);
    });
  }
}
