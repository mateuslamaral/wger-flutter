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
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/lamaral/lamaral.dart';

import '../../helpers/fake_connectivity.dart';
import 'finders.dart';
import 'progression/gym_harness.dart';
import 'progression/harness.dart';

void main() {
  installFakeConnectivity();
  setUpAll(loadRealFonts);
  setUp(
    () => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty(),
  );

  group('swiping back to a set already done', () {
    Future<GymHarness> openDone(WidgetTester t) async {
      final g = await GymHarness.open(t, FakeWger([entryJson(exercise: 5, weight: 60, reps: 8)]));
      final set = g.state.currentPage;
      await g.log(8, 60);
      expect(g.state.currentPage, set + 1);
      await t.fling(find.byType(PageView), const Offset(300, 0), 1500);
      await g.settle();
      expect(g.state.currentPage, set);
      expect(g.draft.id, 'log1');
      expect(spoken('Registrar série'), findsNothing);
      return g;
    }

    List<(String?, num?, num?)> saved(GymHarness g) => [
      for (final l in g.logs) (l.id, l.repetitions, l.weight),
    ];

    Future<void> oneMoreRep(WidgetTester t, GymHarness g) => g.tap('Aumentar Repetições');

    testGym('"Corrigir" changes that set', (t) async {
      final g = await openDone(t);
      await oneMoreRep(t, g);
      await g.tap('Corrigir');
      expect(saved(g), [('log1', 9, 60)]);
      await t.pump(const Duration(seconds: 3));
      await g.close();
    });

    testGym('"+ Série" logs one more and leaves that set', (t) async {
      final g = await openDone(t);
      await g.tap('Adicionar série');
      expect(g.draft.id, isNull);
      await oneMoreRep(t, g);
      await g.tap('Registrar série');
      expect(saved(g), [('log1', 8, 60), ('log2', 9, 60)]);
      expect(g.logs.map((l) => l.exerciseId), everyElement(5));
      await t.pump(const Duration(seconds: 3));
      await g.close();
    });
  }, skip: !FreyaFeatures.gymUi);

  // The watch link listens to the form (gymLogProvider): a change of RIR alone has to reach it like reps and weight.
  group('RIR', () {
    testGym("set, changed and cleared on the form, it goes through gym mode's form state", (
      t,
    ) async {
      final g = await GymHarness.open(t, FakeWger([entryJson(exercise: 5, weight: 60, reps: 8)]));
      final seen = <num?>[];
      final sub = g.h.container.listen(gymLogProvider, (_, l) => seen.add(l?.rir));
      addTearDown(sub.close);
      await g.tap('Repetições em reserva'); // the plan has no RIR: open it
      await g.tap('2 repetições em reserva');
      expect(g.draft.rir, 2);
      expect(seen, [2]);
      await g.tap('Mais meia repetição em reserva');
      expect(g.draft.rir, 2.5);
      expect(seen, [2, 2.5]);
      await g.tap('2 repetições em reserva'); // the chip that is on: cleared
      expect(g.draft.rir, isNull);
      expect(seen, [2, 2.5, null]);
      await g.close();
    });
  }, skip: !FreyaFeatures.gymUi);
}
