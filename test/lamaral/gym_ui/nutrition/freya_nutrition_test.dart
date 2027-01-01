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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/nutrition/models/nutritional_goals.dart';
import 'package:wger/features/nutrition/models/nutritional_values.dart';
import 'package:wger/lamaral/gym_ui/nutrition/freya_nutrition.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../../helpers/pump_app.dart';

void main() {
  final values = NutritionalValues.values(1070, 88, 127, 13, 22, 6, 11, 0.68);

  test('a goal of zero or none is no goal', () {
    final goals = NutritionalGoals(energy: 2400, protein: 0);
    final [energy, protein, carbs, ...] = freyaMainNutrients(const FreyaTexts(true), values, goals);
    expect((energy.value, energy.goal), (1070, 2400));
    expect((protein.value, protein.goal), (88, null));
    expect((carbs.value, carbs.goal), (127, null));
  });

  test('sodium keeps a decimal: half a gram matters', () {
    final sodium = freyaOtherNutrients(
      const FreyaTexts(true),
      values,
      NutritionalGoals(sodium: 2.4),
    ).last;
    expect((sodium.value, sodium.goal, sodium.decimals), (0.68, 2.4, 1));
  });

  testWidgets('numbers and days follow the language', (t) async {
    late BuildContext context;
    final page = Builder(
      builder: (c) {
        context = c;
        return const SizedBox();
      },
    );
    await pumpApp(t, page, locale: const Locale('pt', 'BR'));
    expect(freyaAmount(context, 1070.4), '1.070');
    expect(freyaAmount(context, 0.68, decimals: 1), '0,7');
    expect(freyaPortion(context, 112.5, null), '112,5\u00A0g');
    expect(freyaPortion(context, 2, 'fatia'), '2\u00A0× fatia');
    await pumpApp(t, page, locale: const Locale('en'));
    expect(freyaAmount(context, 1070.4), '1,070');
  });

  testWidgets('a plan of another year says which', (t) async {
    late BuildContext context;
    await pumpApp(
      t,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
      locale: const Locale('pt', 'BR'),
    );
    final year = DateTime.now().year;
    expect(freyaPlanDay(context, DateTime(year, 3, 9)), '9 mar');
    expect(freyaPlanDay(context, DateTime(year - 1, 3, 9)), '9 mar ${year - 1}');
  });

  testWidgets('a goal met but for the decimals is met, not passed', (t) async {
    Future<double> bar(double value) async {
      final row = FreyaNutrientRow((
        label: 'Fibra',
        value: value,
        goal: 30,
        unit: 'g',
        decimals: 0,
      ));
      await pumpApp(t, Theme(data: freyaTheme(Brightness.dark), child: row));
      return t.widget<FreyaGoalBar>(find.byType(FreyaGoalBar)).value;
    }

    expect(await bar(30.4), 1);
    expect(await bar(30.6), greaterThan(1));
    expect(await bar(29.6), lessThan(1));
  });

  group('the bar', () {
    Future<void> bar(WidgetTester t, double value) => pumpApp(
      t,
      Theme(
        data: freyaTheme(Brightness.dark),
        child: Center(
          child: SizedBox(width: 200, child: FreyaGoalBar(value: value)),
        ),
      ),
    );
    final c = freyaColors(Brightness.dark);

    testWidgets('fills up to the goal', (t) async {
      await bar(t, 0.5);
      expect(
        find.byType(FreyaGoalBar),
        paints
          ..rrect(color: c.fill)
          ..rrect(
            rrect: RRect.fromLTRBR(0, 0, 100, 8, const Radius.circular(4)),
            color: c.accentBright,
          ),
      );
      expect(find.byType(FreyaGoalBar), isNot(paints..rect(color: c.label)));
    });

    testWidgets('past the goal is full, with a mark where the goal was', (t) async {
      await bar(t, 1.25);
      expect(
        find.byType(FreyaGoalBar),
        paints
          ..rrect(color: c.fill)
          ..rrect(
            rrect: RRect.fromLTRBR(0, 0, 200, 8, const Radius.circular(4)),
            color: c.accentBright,
          )
          ..rect(color: c.fill)
          ..rect(rect: const Rect.fromLTWH(159, 0, 2, 8), color: c.label),
      );
    });

    testWidgets('has nothing to fill at zero, and survives no goal at all', (t) async {
      for (final none in [0.0, double.nan, double.infinity]) {
        await bar(t, none);
        expect(t.takeException(), isNull);
        expect(find.byType(FreyaGoalBar), isNot(paints..rrect(color: c.accentBright)));
      }
    });
  });
}
