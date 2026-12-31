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
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/exercises/widgets/autocompleter.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/workout_menu.dart';
import 'package:wger/lamaral/gym_ui/freya_end_page.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/freya_workout_menu.dart';
import 'package:wger/lamaral/lamaral.dart';

import '../../helpers/fake_connectivity.dart';
import 'finders.dart';
import 'freya_a11y.dart';
import 'progression/gym_harness.dart';
import 'progression/harness.dart';

void main() {
  installFakeConnectivity();
  setUpAll(loadRealFonts);
  setUp(
    () => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty(),
  );

  FakeWger two() => FakeWger([
    entryJson(exercise: 5, weight: 60, reps: 8),
    entryJson(id: 2, slot: 2, exercise: 6, weight: 40, reps: 10),
  ]);

  Future<void> openMenu(GymHarness g) => g.tap('Menu do treino');
  Finder menu() => find.byType(FreyaWorkoutMenu);
  Finder inMenu(Finder f) => find.descendant(of: menu(), matching: f);

  group('the workout menu', () {
    testGym('one list: each exercise with its sets; a tap goes there', (t) async {
      final g = await GymHarness.open(t, two());
      await g.log(8, 60);
      await openMenu(g);
      expect(inMenu(find.byType(TabBar)), findsNothing);
      final sets = g.state.pages
          .expand((p) => p.slotPages)
          .where((s) => s.type == SlotPageType.log)
          .length;
      expect(inMenu(find.byType(FreyaSetDot)), findsNWidgets(sets));
      expect(
        t.widgetList<FreyaSetDot>(inMenu(find.byType(FreyaSetDot))).where((d) => d.done),
        hasLength(1),
      );
      expect(spoken(RegExp(r'^Ir para Supino reto\. 1 de \d séries feitas$')), findsOneWidget);
      await g.tap('Ir para Remada baixa. 0 de 3 séries feitas');
      expect(menu(), findsNothing);
      expect(g.shows('Remada baixa'), isTrue);
      final page = g.state.pages.firstWhere((p) => p.exercises.any((e) => e.id == 6));
      expect(g.state.currentPage, page.pageIndex);
      final rests = g.state.pages
          .expand((p) => p.slotPages)
          .where((s) => s.type == SlotPageType.timer && s.pageIndex < page.pageIndex);
      expect(rests.length, greaterThan(1));
      // Only the one after the set done
      expect(
        rests.skip(1).map((s) => g.state.progressOf(s.key).timerStartedAt),
        everyElement(isNull),
      );
      await g.close();
    });

    testGym('swap and add open in their place, one at a time', (t) async {
      final g = await GymHarness.open(t, two());
      await openMenu(g);
      await g.tap('Trocar exercício, só neste treino: Supino reto');
      expect(t.widget<ExerciseSwapWidget>(find.byType(ExerciseSwapWidget)).pageKey, _key(g, 5));
      await g.tap('Trocar exercício, só neste treino: Remada baixa');
      expect(t.widget<ExerciseSwapWidget>(find.byType(ExerciseSwapWidget)).pageKey, _key(g, 6));
      await g.tap('Adicionar exercício, só neste treino');
      expect(find.byType(ExerciseSwapWidget), findsNothing);
      // A new one goes to the end of the workout
      expect(t.widget<ExerciseAddWidget>(find.byType(ExerciseAddWidget)).pageKey, _key(g, 6));
      await g.tap('Trocar exercício, só neste treino: Supino reto');
      expect(find.byType(ExerciseAddWidget), findsNothing);
      // The same button again closes it
      await g.tap('Trocar exercício, só neste treino: Supino reto');
      expect(find.byType(ExerciseSwapWidget), findsNothing);
      await g.close();
    });

    testGym('an exercise with every set done can not be swapped', (t) async {
      final g = await GymHarness.open(t, two());
      final first = g.state.pages.firstWhere((p) => p.exercises.any((e) => e.id == 5));
      for (final s in first.slotPages.where((s) => s.type == SlotPageType.log)) {
        g.h.container.read(gymStateProvider.notifier).markSlotPageAsDone(s.key, isDone: true);
      }
      await openMenu(g);
      expect(spoken(RegExp('^Trocar exercício.*Supino')), findsNothing);
      expect(spoken(RegExp('^Trocar exercício.*Remada')), findsOneWidget);
      await g.close();
    });

    testGym('closing leaves the workout where it was; "Terminar" opens the end page', (t) async {
      final g = await GymHarness.open(t, two());
      final before = g.state.currentPage;
      await openMenu(g);
      await t.tap(inMenu(spoken('Fechar')).first);
      await g.settle();
      expect(menu(), findsNothing);
      expect(g.state.currentPage, before);
      await openMenu(g);
      await g.tap('Terminar');
      expect(menu(), findsNothing);
      expect(find.byType(FreyaEndPage), findsOneWidget);
      expect(g.state.isInitialized, isTrue, reason: 'still there to save');
      await g.close();
    });

    for (final (name, size, scale) in [
      ('iPhone', const Size(393, 852), 1.0),
      ('small iPhone, large text', const Size(375, 667), 2.0),
      ('small iPhone, the largest text', const Size(375, 667), 3.1),
    ]) {
      testGym('nothing overflows, all can be touched: $name', (t) async {
        final g = await GymHarness.open(t, two(), size: size, textScale: scale);
        await openMenu(g);
        expect(t.takeException(), isNull);
        await expectTouchable(t, reason: name);
        await g.close();
      });
    }

    for (final (name, size, scale) in [
      ('iPhone', const Size(393, 852), 1.0),
      ('the smallest, the largest text', const Size(320, 568), 3.1),
    ]) {
      testGym('a long workout: what opens comes into view, also over the keyboard: $name', (
        t,
      ) async {
        final many = FakeWger([
          for (var i = 1; i <= 12; i++) entryJson(id: i, slot: i, exercise: 4 + i % 4),
        ]);
        final g = await GymHarness.open(t, many, size: size, textScale: scale);
        await openMenu(g);
        final add = spoken('Adicionar exercício, só neste treino').first;
        await t.ensureVisible(add);
        await g.settle();
        await t.tap(add);
        await g.settle();
        final field = find.descendant(
          of: find.byType(ExerciseAddWidget),
          matching: find.byType(EditableText),
        );
        expect(field.hitTestable(), findsOneWidget);
        await t.tap(field);
        t.view.viewInsets = const FakeViewPadding(bottom: 260);
        await g.settle();
        expect(t.takeException(), isNull);
        await g.close();
      });
    }

    for (final (name, overview, emptySlot) in [
      ('sets only', false, false),
      ('overview pages', true, false),
      ('a day with an empty slot', false, true),
    ]) {
      testGym('an exercise added on the end page gets its own form: $name', (t) async {
        final g = await GymHarness.open(t, two()..emptySlot = emptySlot, restPages: false);
        expect(
          g.state.pages.where((p) => p.type == PageType.set && p.exercises.isEmpty),
          hasLength(emptySlot ? 1 : 0),
        );
        g.h.container.read(gymStateProvider.notifier).setShowExercisePages(overview);
        await g.settle();
        final sets = [
          for (final p in g.state.pages)
            for (final s in p.slotPages)
              if (s.type == SlotPageType.log) (p.exercises.first.id, s.key),
        ];
        for (final (_, key) in sets) {
          g.h.container
              .read(gymStateProvider.notifier)
              .goTo(g.state.getSlotPageByKey(key)!.pageIndex);
          await g.settle();
          await g.log(8, 60);
        }
        expect(find.byType(FreyaEndPage), findsOneWidget);
        final done = [for (final l in g.logs) (l.id, l.exerciseId, l.repetitions, l.weight)];
        expect(done, hasLength(sets.length));

        await openMenu(g);
        await g.tap('Adicionar exercício, só neste treino');
        await _pick(t, g, 7);
        expect(menu(), findsNothing);
        final page = g.state.pages.firstWhere((p) => p.exercises.any((e) => e.id == 7));
        expect(g.state.currentPage, page.pageIndex);
        if (overview) {
          g.h.container.read(gymStateProvider.notifier).nextPage();
          await g.settle();
        }
        expect(g.shows('Tríceps corda'), isTrue);
        await g.log(12, 25);

        expect(
          [for (final l in g.logs) (l.id, l.exerciseId, l.repetitions, l.weight)],
          [...done, ('log${done.length + 1}', 7, 12, 25)],
        );
        await g.close();
      });
    }

    testGym('an exercise added on the way leaves the open set where it is', (t) async {
      final g = await GymHarness.open(t, two());
      final before = g.state.currentPage;
      await openMenu(g);
      await g.tap('Adicionar exercício, só neste treino');
      await _pick(t, g, 7);
      expect(menu(), findsOneWidget);
      expect(find.byType(ExerciseAddWidget), findsNothing);
      expect(g.state.pages.any((p) => p.exercises.any((e) => e.id == 7)), isTrue);
      expect(g.state.currentPage, before);
      expect(g.draft.exerciseId, 5);
      await g.close();
    });

    testGym('on the end page there is nothing to finish', (t) async {
      final g = await GymHarness.open(t, two());
      await openMenu(g);
      await g.tap('Terminar');
      await openMenu(g);
      expect(menu(), findsOneWidget);
      expect(inMenu(find.text('Terminar')), findsNothing);
      await g.close();
    });

    testGym('in English', (t) async {
      final g = await GymHarness.open(t, two(), locale: const Locale('en'));
      await g.tap('Workout menu');
      expect(spoken(RegExp(r'^Go to .*\. 0 of 3 sets done$')), findsNWidgets(2));
      expect(spoken('Add exercise, only in this workout'), findsOneWidget);
      expect(find.text('Finish'), findsOneWidget);
      await g.close();
    });
  }, skip: !FreyaFeatures.gymUi);
}

String _key(GymHarness g, int exercise) =>
    g.state.pages.firstWhere((p) => p.exercises.any((e) => e.id == exercise)).key;

/// Picks an exercise in the open search, as a tap on a result does.
Future<void> _pick(WidgetTester t, GymHarness g, int id) async {
  final exercises = await g.h.container.read(exercisesProvider.future);
  t
      .widget<ExerciseAutocompleter>(find.byType(ExerciseAutocompleter))
      .onExerciseSelected(exercises.exercises.firstWhere((e) => e.id == id));
  await g.settle();
}
