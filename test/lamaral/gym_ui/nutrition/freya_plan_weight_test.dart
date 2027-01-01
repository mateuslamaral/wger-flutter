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
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plans_screen.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../finders.dart';
import 'nutri_fixture.dart';

void main() {
  Future<String?> change(WidgetTester t, List<num> weights, {bool metric = true}) async {
    await pumpNutri(
      t,
      NutritionalPlansScreen.routeName,
      overrides: (n) => nutriOverrides(n, plans: [nutriPlan()], weights: weights, metric: metric),
    );
    return spokenTexts(t).where((s) => s.startsWith('Peso:')).firstOrNull;
  }

  // The averages of the first and last days, so a little less than between the readings
  testNutri('a gain has a plus', (t) async {
    expect(await change(t, [79.2, 79.5, 79.6, 79.9, 80.1, 80.3]), 'Peso: +1,0 kg no período');
  });
  testNutri('a loss has a minus', (t) async {
    expect(await change(t, [80.3, 80.1, 79.9, 79.6, 79.5, 79.2]), 'Peso: −0,9 kg no período');
  });
  testNutri('no change has no sign, nor has one that rounds to zero', (t) async {
    expect(await change(t, [80, 80, 80, 80, 80, 80]), 'Peso: 0,0 kg no período');
  });
  testNutri('a change that rounds to zero has no sign', (t) async {
    expect(await change(t, [80, 80, 80, 80, 80, 79.96]), 'Peso: 0,0 kg no período');
  });
  testNutri('in pounds for who weighs in pounds', (t) async {
    expect(
      await change(t, [79.2, 79.5, 79.6, 79.9, 80.1, 80.3], metric: false),
      allOf(startsWith('Peso: +2,'), contains('lb')),
    );
  });

  for (final weights in [
    [79.2, 80.3],
    [80.3, 79.2],
  ]) {
    testNutri('gain and loss look the same, neither is good or bad: $weights', (t) async {
      await change(t, weights);
      final shown = find.textContaining(RegExp(r'^[+−]\d'));
      expect(t.widget<Text>(shown).style?.color, freyaColors(Brightness.dark).label);
    });
  }

  testNutri('without readings there is no weight at all', (t) async {
    await pumpNutri(
      t,
      NutritionalPlanScreen.routeName,
      arguments: planId,
      overrides: (n) => nutriOverrides(n, weights: []),
    );
    expect(spokenTexts(t).where((s) => s.contains('Peso')), isEmpty);
  });

  testNutri('the card opens the weight page', (t) async {
    final n = await pumpNutri(t, NutritionalPlanScreen.routeName, arguments: planId, height: 3000);
    await t.tap(find.text('+1,0\u00A0kg'));
    await t.pumpAndSettle();
    expect(n.pushed.last.name, WeightScreen.routeName);
  });
}
