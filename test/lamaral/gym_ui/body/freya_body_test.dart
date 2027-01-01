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
import 'package:wger/features/measurements/charts/range.dart';
import 'package:wger/features/measurements/charts/series.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/chart_range_setting.dart';
import 'package:wger/features/measurements/screens/measurement_categories_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/lamaral/gym_ui/body/freya_body.dart';

import '../../../../test_data/body_weight.dart';
import '../../../helpers/pump_app.dart';
import '../finders.dart';
import 'body_fixture.dart';

const FreyaUnit _kg = (unit: 'kg', label: 'kg', decimals: 1);

Future<String?> _note(
  WidgetTester t,
  List<(num, int)> values, {
  bool summed = false,
  bool spoken = false,
}) async {
  ({String shown, String span, String spoken})? note;
  await t.pumpWidget(
    testApp(
      Builder(
        builder: (context) {
          note = freyaPeriodNote(context, _kg, [
            for (final (v, ago) in values) MeasurementChartEntry(v, bodyDay(ago)),
          ], summed: summed);
          return const SizedBox();
        },
      ),
      locale: ptBr,
    ),
  );
  return (spoken || note == null ? note?.spoken : '${note!.shown}   ${note!.span}'.trim())
      ?.replaceAll('\u00A0', ' ');
}

void main() {
  group('what the period did', () {
    testBody('from the oldest to the newest value, whatever their order', (t) async {
      expect(await _note(t, [(77.6, 0), (80, 20), (78.2, 10)]), '−2,4 kg   20 d');
      expect(await _note(t, [(80, 20), (80.5, 0)], spoken: true), '+0,5 kg em 20 dias');
    });

    testBody('a change too small to show is none', (t) async {
      expect(await _note(t, [(80, 20), (80.04, 0)]), '=   20 d');
      expect(await _note(t, [(80, 1), (80, 0)], spoken: true), 'sem mudança em 1 dia');
    });

    testBody('one value, or one day, says nothing', (t) async {
      expect(await _note(t, [(80, 2)]), isNull);
      expect(await _note(t, [(80, 0), (81, 0)]), isNull);
      expect(await _note(t, [], summed: true), isNull);
    });

    testBody('what is added up per day has an average', (t) async {
      expect(await _note(t, [(10, 1), (20, 0)], summed: true), 'média 15 kg');
    });
  });

  testBody('the change is to the value shown, not to the average of its day', (t) async {
    await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          testBodyWeightCategoryId: [
            bodyEntry(testBodyWeightCategoryId, 80, 10),
            bodyEntry(testBodyWeightCategoryId, 78, 0),
            bodyEntry(testBodyWeightCategoryId, 76, 0, hour: 12),
          ],
        },
      ),
    );
    expect(find.textContaining('−4~kg'.replaceAll('~', '\u00A0')), findsOneWidget);
  });

  testBody('the average of what is added up counts whole days, not the last entry of one', (
    t,
  ) async {
    await pumpBody(
      t,
      MeasurementEntriesScreen.routeName,
      arguments: 'passos',
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          'passos': [
            bodyEntry('passos', 10000, 1),
            bodyEntry('passos', 3000, 0),
            bodyEntry('passos', 2000, 0, hour: 12),
          ],
        },
      ),
    );
    expect(find.textContaining('média 7.500', findRichText: true), findsOneWidget);
  });

  testBody('the change keeps to the period, whatever chart was chosen', (t) async {
    await pumpBody(
      t,
      MeasurementCategoriesScreen.routeName,
      overrides: (b) => bodyOverrides(
        b,
        range: ChartRange.lastWeek,
        categories: [
          getBodyWeightCategory(),
          bodyWaist.copyWith(chartType: ChartType.heatmap),
        ],
        entries: {
          'cintura': [
            bodyEntry('cintura', 90, 20),
            bodyEntry('cintura', 85, 6),
            bodyEntry('cintura', 84, 0),
          ],
        },
      ),
    );
    expect(spoken('−1\u00A0cm em 6 dias'), findsOneWidget);
  });

  group('the average sleep', () {
    Future<void> sleep(WidgetTester t, Map<String, List<MeasurementEntry>> entries) => pumpBody(
      t,
      MeasurementEntriesScreen.routeName,
      arguments: 'sono',
      overrides: (b) => bodyOverrides(b, entries: entries),
    );

    testBody('is of the totals', (t) async {
      await sleep(t, {
        'total': [bodyEntry('total', 480, 1), bodyEntry('total', 420, 0)],
      });
      expect(find.text('média 7:30\u00A0h'), findsOneWidget);
    });

    testBody('leaves the time awake out when there are only parts', (t) async {
      await sleep(t, {
        'leve': [bodyEntry('leve', 300, 0)],
        'rem': [bodyEntry('rem', 120, 0)],
        'acordado': [bodyEntry('acordado', 60, 0)],
      });
      expect(find.text('média 7:00\u00A0h'), findsOneWidget);
    });
  });

  testBody('a ratio keeps its two decimals', (t) async {
    await pumpBody(
      t,
      MeasurementCategoriesScreen.routeName,
      overrides: (b) => bodyOverrides(
        b,
        categories: [
          getBodyWeightCategory(),
          bodyBmi.copyWith(id: 'rca', dynamicType: 'WHTR'),
        ],
        entries: {
          'rca': [bodyEntry('rca', 0.53, 9), bodyEntry('rca', 0.48, 0)],
        },
      ),
    );
    expect(find.textContaining('0,48', findRichText: true), findsWidgets);
    expect(find.textContaining('−0,05'), findsOneWidget);
  });

  testBody('a value that is still coming, or did not come, is not "no entries"', (t) async {
    await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) {
        final o = bodyOverrides(b);
        when(b.repo.watchLatestEntries()).thenAnswer((_) => const Stream.empty());
        return o;
      },
    );
    expect(find.textContaining('carregando'), findsOneWidget);
    expect(find.textContaining('Nenhum registro'), findsNothing);
  });

  testBody('the period is one for all pages', (t) async {
    final b = await pumpBody(t, MeasurementCategoriesScreen.routeName);
    await t.tap(find.text('3~meses'.replaceAll('~', '\u00A0')));
    await t.pumpAndSettle();
    expect(b.container.read(chartRangeSettingProvider), ChartRange.last3Months);
    b.navigator.currentState!.pushNamed(WeightScreen.routeName);
    await t.pumpAndSettle();
    final semantics = t.ensureSemantics();
    expect(
      t.getSemantics(find.bySemanticsLabel('Período, 3 meses')),
      isSemantics(isSelected: true, isButton: true, hasTapAction: true),
    );
    expect(
      t.getSemantics(find.bySemanticsLabel('Período, 1 mês')),
      isSemantics(isSelected: false, isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testBody('a longer period has its own change', (t) async {
    await pumpBody(t, WeightScreen.routeName);
    expect(find.textContaining('30~d'.replaceAll('~', '\u00A0')), findsOneWidget);
    await t.tap(find.text('Tudo'));
    await t.pumpAndSettle();
    expect(find.textContaining('78~d'.replaceAll('~', '\u00A0')), findsOneWidget);
    expect(spoken(RegExp('em 78 dias')), findsWidgets);
  });
}
