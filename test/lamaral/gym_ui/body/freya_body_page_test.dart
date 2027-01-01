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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/features/measurements/screens/measurement_categories_screen.dart';
import 'package:wger/features/measurements/screens/measurement_category_sort_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/measurements/widgets/charts/spark_charts.dart';
import 'package:wger/features/measurements/widgets/forms/group_entry.dart';
import 'package:wger/features/measurements/widgets/helpers.dart' show MeasurementChartArea;

import '../../../../test_data/body_weight.dart';
import '../finders.dart';
import '../freya_a11y.dart';
import 'body_fixture.dart';

const _route = MeasurementCategoriesScreen.routeName;

/// A page so tall that the whole list is built.
Future<Body> _tall(WidgetTester t, {double textScale = 1, double width = 393, bool dark = true}) =>
    pumpBody(t, _route, height: 4200, textScale: textScale, width: width, dark: dark);

void main() {
  testBody('every measurement once, with its newest value; a part is inside its group', (t) async {
    await _tall(t);
    for (final name in [
      'Peso',
      'Pressão arterial',
      'Gordura corporal',
      'Cintura',
      'Passos',
      'Sono',
      'Frequência cardíaca em repouso',
      'IMC',
    ]) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('Sistólica'), findsNothing);
    expect(find.text('Body weight'), findsNothing);
    final said = spokenTexts(t);
    for (final value in [
      '77,6 kg',
      '112/72 mmHg',
      '17,7 %',
      '84 cm',
      '4.600',
      '7:10 h',
      '55 bpm',
    ]) {
      expect(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().replaceAll('\u00A0', ' ') == value,
        ),
        findsWidgets,
        reason: '$value in $said',
      );
    }
  });

  testBody('a value that is not from today says how old it is', (t) async {
    await _tall(t);
    expect(spoken('há 12 dias'), findsOneWidget);
    expect(find.text('hoje'), findsNothing);
  });

  testBody('steps and sleep show an average, a group of two values no change', (t) async {
    await _tall(t);
    expect(find.textContaining('média'), findsNWidgets(2));
  });

  testBody('each kind has its chart in small', (t) async {
    await _tall(t);
    // pressure, steps and sleep are bars; fat, waist, pulse and BMI lines
    expect(find.byType(SparkBarChart), findsNWidgets(3));
    expect(find.byType(SparkLineChart), findsNWidgets(4));
  });

  testBody('the rows open their pages', (t) async {
    final b = await _tall(t);
    await t.tap(find.text('Peso'));
    await t.pumpAndSettle();
    expect(b.pushed.last.name, WeightScreen.routeName);
    b.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.text('Cintura'));
    await t.pumpAndSettle();
    expect(b.pushed.last, (name: MeasurementEntriesScreen.routeName, arguments: 'cintura'));
    b.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Reordenar medidas'));
    await t.pumpAndSettle();
    expect(b.pushed.last.name, MeasurementCategorySortScreen.routeName);
  });

  testBody('"+" logs; what the server calculates has none', (t) async {
    final b = await _tall(t);
    expect(find.byTooltip('Registrar Cintura'), findsOneWidget);
    expect(find.byTooltip('Registrar IMC'), findsNothing);
    expect(spoken('Calculada'), findsOneWidget);
    await t.tap(find.byTooltip('Registrar peso'));
    await t.pumpAndSettle();
    expect(lastBodyForm(b), 'Registrar peso');
    b.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Registrar Pressão arterial'));
    await t.pumpAndSettle();
    expect(lastBodyForm(b), 'Registrar Pressão arterial');
    expect(find.byType(GroupMeasurementEntryForm), findsOneWidget);
  });

  testBody('a new measurement is picked from the list, in Portuguese', (t) async {
    await _tall(t);
    await t.tap(find.text('Nova medida'));
    await t.pumpAndSettle();
    expect(find.text('O que você quer acompanhar?'), findsOneWidget);
    expect(find.text('Distância'), findsOneWidget);
  });

  testBody('weight is shown in the unit of the profile', (t) async {
    await pumpBody(t, _route, overrides: (b) => bodyOverrides(b, metric: false));
    expect(find.textContaining('171,1', findRichText: true), findsOneWidget);
    expect(find.textContaining('lb', findRichText: true), findsWidgets);
  });

  testBody('without entries the rows stay, with a dash', (t) async {
    await pumpBody(
      t,
      _route,
      height: 1600,
      overrides: (b) => bodyOverrides(
        b,
        categories: [getBodyWeightCategory(), bodyWaist],
        entries: const {},
      ),
    );
    expect(find.text('Cintura'), findsOneWidget);
    // The dash, as VoiceOver says it
    expect(
      find.byWidgetPredicate(
        (w) => w is Text && w.textSpan?.toPlainText(includeSemanticsLabels: false) == '—',
      ),
      findsNWidgets(2),
    );
    expect(find.textContaining('Nenhum registro'), findsNWidgets(2));
    expect(find.text('Sem dados'), findsOneWidget);
    // One can't be reordered
    expect(find.byTooltip('Reordenar medidas'), findsNothing);
  });

  testBody('the small lines make room for large text', (t) async {
    await pumpBody(t, _route);
    expect(find.byType(MeasurementChartArea<Widget>), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await pumpBody(t, _route, textScale: 2);
    expect(find.text('Cintura'), findsOneWidget);
    expect(find.byType(MeasurementChartArea<Widget>), findsNothing);
  });

  testBody('a list that did not load can be tried again', (t) async {
    var fail = true;
    final b = await pumpBody(
      t,
      _route,
      overrides: (b) {
        final o = bodyOverrides(b);
        when(b.repo.watchAllWithoutEntries()).thenAnswer(
          (_) => fail ? Stream.error(Exception('x')) : Stream.value([bodyWaist]),
        );
        return o;
      },
    );
    expect(spoken('Medidas, não carregou'), findsOneWidget);
    fail = false;
    await t.tap(spoken('Tentar de novo').first);
    // No time passes: Riverpod tries again by itself a little later
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.text('Cintura'), findsOneWidget);
    expect(b.pushed, hasLength(1));
  });

  testBody('newest values that did not load can be tried again', (t) async {
    var fail = true;
    await pumpBody(
      t,
      _route,
      overrides: (b) {
        final o = bodyOverrides(b);
        when(b.repo.watchLatestEntries()).thenAnswer(
          (_) => fail
              ? Stream.error(Exception('x'))
              : Stream.value({'cintura': bodyEntry('cintura', 84, 12)}),
        );
        return o;
      },
    );
    expect(spoken('Medidas, não carregou'), findsOneWidget);
    fail = false;
    await t.tap(spoken('Tentar de novo').first);
    // No time passes: Riverpod tries again by itself a little later
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.textContaining('84', findRichText: true), findsOneWidget);
  });

  for (final (scale, width) in [(1.0, 393.0), (1.0, 375.0), (2.0, 375.0), (3.1, 320.0)]) {
    testBody('fits and can be touched at $scale on $width pt', (t) async {
      await _tall(t, textScale: scale, width: width);
      expect(t.takeException(), isNull);
      await expectTouchable(t);
    });
  }
}
