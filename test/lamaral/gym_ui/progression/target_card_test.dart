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

// The card "daqui pra frente" in the real gym mode, over a fake server (sample numbers).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/exceptions/http_exception.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym_ui/progression/gym_targets.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';

import '../../../../test_data/exercises.dart';
import '../../../helpers/fake_connectivity.dart';
import 'gym_harness.dart';
import 'harness.dart';

const _use = 'daqui pra frente';

FakeWger _bench({int sets = 4}) => FakeWger([
  entryJson(exercise: 5, weight: 60, reps: 8, sets: sets, rest: 90),
  entryJson(id: 2, slot: 2, exercise: 6, reps: 10, sets: 2, rest: 90),
]);

Map<String, dynamic> _config({num startReps = 8}) => {
  'freya': {
    'v': 1,
    'exercise': 4,
    'start_reps': startReps,
    'free_press': false,
    'changes': <Object>[],
  },
};

void main() {
  installFakeConnectivity();
  setUpAll(loadRealFonts);
  setUp(
    () => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty(),
  );

  testGym('on target: no card. Above it: the card offers the load', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 60);
    expect(g.shows('A SEGUIR'), isTrue);
    expect(g.shows(_use), isFalse);
    await g.skipRest();
    await g.log(8, 62.5);
    expect(g.shows('Você fez 8 × 62,5 kg. A meta é 8 × 60 kg.'), isTrue);
    expect(g.texts, contains('Usar 62,5 kg daqui pra frente'));
    expect(g.texts, contains('Se não tocar, vale só para esta série.'));
    expect(g.server.writes, isEmpty, reason: 'nothing changes before the tap');
    await g.close();
  });

  testGym('the tap: the plan, the next sets and the open form follow; undo takes it back', (
    t,
  ) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.server.weightOf(1), 62.5);
    expect(g.server.weightOf(2), 40);
    expect(g.server.changes(1).single['set_nr'], 1);
    expect(g.texts, contains('Nova meta: 8 × 62,5 kg'));
    expect(g.texts, contains('Nas 3 séries que faltam e nos próximos treinos.'));
    expect(g.shows(_use), isFalse);
    await g.tap('Desfazer');
    expect(g.server.weightOf(1), 60);
    expect(g.texts, contains('Usar 62,5 kg daqui pra frente'));
    await g.tap('Usar 62,5~kg daqui pra frente');
    await g.skipRest();
    expect(g.texts, contains('Meta  8 × 62,5 kg'));
    expect(g.draft.weight, 62.5);
    expect(g.draft.weightTarget, 62.5);
    // The next rest offers nothing: he did the new target
    await g.log(8, null);
    expect(g.shows('A SEGUIR'), isTrue);
    expect(find.byType(FreyaTargetCard).hitTestable(), findsNothing);
    expect(g.shows('Nova meta'), isFalse);
    await g.close();
  });

  testGym('a number he typed in the open form stays when the target changes', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    await g.skipRest();
    g.h.container.read(gymLogProvider.notifier).setWeight(65);
    g.server.setValue(1, 'weight_configs', 62.5);
    g.server.setValue(1, 'repetitions_configs', 9);
    unawaited(g.h.load());
    await g.settle();
    expect(g.draft.weight, 65);
    expect(g.draft.weightTarget, 62.5);
    expect(g.draft.repetitions, 9);
    await g.close();
  });

  testGym('closed and opened again: the workout has the new target', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    await g.tap('Usar 62,5~kg daqui pra frente');
    await g.skipRest();
    await g.restart();
    expect(g.draft.weightTarget, 62.5);
    expect(
      g.state.pages
          .expand((p) => p.slotPages)
          .firstWhere((p) => p.key == 'log:1:4')
          .setConfigData!
          .weight,
      62.5,
    );
    await g.close();
  });

  testGym('fewer reps than the target: says what the button changes', (t) async {
    final g = await GymHarness.open(t, FakeWger([entryJson(rest: 90, config: _config())]));
    await g.log(10, 42.5);
    expect(g.texts, contains('Usar 10 × 42,5 kg daqui pra frente'));
    expect(g.texts, contains('As repetições da meta passam de 12 para 10.'));
    await g.skipRest();
    await g.log(7, 42.5);
    expect(g.texts, contains('Usar 8 × 42,5 kg daqui pra frente'));
    expect(g.texts, contains('Você começou este exercício com 8. A meta não desce disso.'));
    await g.close();
  });

  testGym('superset: nothing between the two, both after the round, each on its own', (t) async {
    final server = FakeWger([
      entryJson(exercise: 5, reps: 8, rest: 60),
      entryJson(id: 2, exercise: 6, reps: 10, rest: 60),
    ])..supersets = {1};
    final g = await GymHarness.open(t, server);
    await g.log(8, 42.5);
    if (g.shows('A SEGUIR')) {
      fail('a superset has no rest inside the round');
    }
    await g.log(10, 45);
    expect(g.shows('Supino reto: 8 × 42,5 kg'), isTrue);
    expect(g.shows('Remada baixa: 10 × 45 kg'), isTrue);
    expect(g.texts, contains('Se não tocar, vale só para estas séries.'));
    await g.tap('Usar 45~kg daqui pra frente');
    expect((server.weightOf(1), server.weightOf(2)), (40, 45));
    expect(g.texts, contains('Usar 42,5 kg daqui pra frente'));
    expect(g.texts, contains('Nova meta: 10 × 45 kg'));
    await g.close();
  });

  testGym('drop-set: only the load he raised, and it says the others stay', (t) async {
    final server = FakeWger([
      for (final (i, w) in [30, 25, 20].indexed)
        entryJson(
          id: i + 1,
          exercise: 7,
          type: 'dropset',
          weight: w,
          reps: 8,
          rest: i == 2 ? 90 : 0,
        ),
    ]);
    final g = await GymHarness.open(t, server);
    await g.log(8, 32.5);
    await g.tap('Começar série');
    await g.log(8, 25);
    await g.tap('Começar série');
    await g.log(8, 20);
    expect(g.shows('Na 1ª carga você fez 8 × 32,5 kg. A meta é 8 × 30 kg.'), isTrue);
    expect(g.texts, contains('As cargas de 25 e 20 kg não mudam.'));
    await g.tap('Usar 32,5~kg daqui pra frente');
    expect(
      [
        for (final i in [1, 2, 3]) server.weightOf(i),
      ],
      [32.5, 25, 20],
    );
    await g.close();
  });

  testGym('last set of an exercise: from the next workout', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 1));
    await g.log(8, 62.5);
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.texts, contains('Supino reto, a partir do próximo treino.'));
    await g.close();
  });

  testGym('rest screens off: the card is on the next set, the last one on the end page', (t) async {
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: 60, reps: 8, sets: 2, rest: 90)]),
      restPages: false,
    );
    expect(g.shows(_use), isFalse);
    await g.log(8, 62.5);
    expect(g.texts, contains('Usar 62,5 kg daqui pra frente'));
    expect(g.texts, contains('Registrar série'));
    await g.log(8, 65);
    expect(g.texts, contains('Usar 65 kg daqui pra frente'));
    expect(g.texts, isNot(contains('Registrar série')));
    await g.close();
  });

  testGym('offline: kept on the phone, said so, and sent when the network is back', (t) async {
    final g = await GymHarness.open(t, _bench());
    g.h.online(false);
    await g.log(8, 62.5);
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.texts, contains('Guardada no iPhone. Vai para a rotina quando a internet voltar.'));
    expect(g.server.writes, isEmpty);
    g.h.online(true);
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('Guardada no iPhone'), isFalse);
    expect(g.shows('Nas 3 séries que faltam'), isTrue);
    await g.close();
  });

  testGym('the server does not answer: waiting, and it tries again by itself', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 503));
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.shows('O servidor não respondeu, tento de novo sozinha.'), isTrue);
    g.server.beforeWrite = null;
    await t.pump(const Duration(minutes: 2, seconds: 1));
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('O servidor não respondeu'), isFalse);
    await g.close();
  });

  testGym('the server refuses: told so, no retry by itself, his retry works', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    var tries = 0;
    g.server.beforeWrite = (_, _) {
      tries++;
      throw WgerHttpException(http.Response('{}', 400));
    };
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(
      g.shows('Supino reto: o servidor recusou a nova meta de 62,5 kg. Ela está só neste iPhone.'),
      isTrue,
    );
    final before = tries;
    await t.pump(const Duration(minutes: 5));
    await g.settle();
    expect(tries, before);
    await g.tap('Tentar de novo');
    expect(tries, before + 1);
    expect(g.shows('O servidor recusou de novo.'), isTrue);
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    g.server.beforeWrite = null;
    await g.tap('Tentar de novo');
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('recusou'), isFalse);
    await g.close();
  });

  testGym('refused, then undone: the target is the old one again', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.tap('Usar 62,5~kg daqui pra frente');
    await g.tap('Desfazer');
    expect(g.shows('recusou'), isFalse);
    expect(g.texts, contains('8 × 60 kg'));
    expect(g.server.weightOf(1), 60);
    await g.close();
  });

  group('the plan was changed elsewhere meanwhile', () {
    Future<GymHarness> conflict(WidgetTester t, {bool restPages = true}) async {
      final g = await GymHarness.open(t, _bench(), restPages: restPages);
      g.h.online(false);
      await g.log(8, 62.5);
      await g.tap('Usar 62,5~kg daqui pra frente');
      g.server.setValue(1, 'weight_configs', 65);
      g.h.online(true);
      await g.settle();
      expect(
        g.shows('Supino reto: a meta já tinha mudado para 65 kg. Não troquei por 62,5 kg.'),
        isTrue,
      );
      expect(g.server.weightOf(1), 65);
      return g;
    }

    testGym('leaving it keeps the other number', (t) async {
      final g = await conflict(t);
      await g.tap('Deixar 65~kg');
      expect(g.server.weightOf(1), 65);
      expect(g.shows('já tinha mudado'), isFalse);
      expect(g.texts, contains('8 × 65 kg'));
      expect(g.shows(_use), isFalse, reason: 'he just answered that');
      // The next set can be offered again
      await g.skipRest();
      await g.log(8, 67.5);
      expect(g.texts, contains('Usar 67,5 kg daqui pra frente'));
      await g.close();
    });

    testGym('rest screens off: the next set is offered again', (t) async {
      final g = await conflict(t, restPages: false);
      await g.tap('Deixar 65~kg');
      expect(g.shows(_use), isFalse);
      await g.log(8, 67.5);
      expect(g.texts, contains('Usar 67,5 kg daqui pra frente'));
      await g.close();
    });

    testGym('using his anyway writes it', (t) async {
      final g = await conflict(t);
      await g.tap('Usar 62,5~kg mesmo assim');
      expect(g.server.weightOf(1), 62.5);
      expect(g.shows('já tinha mudado'), isFalse);
      expect(g.texts, contains('8 × 62,5 kg'));
      await g.close();
    });
  });

  testGym('a double tap changes the plan once', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    final button = find.text('Usar 62,5\u00A0kg daqui pra frente');
    await t.tap(button);
    await t.tap(button, warnIfMissed: false);
    await g.settle();
    expect(g.server.changes(1), hasLength(1));
    await g.close();
  });

  testGym('another weight unit: the card and the next set are in it', (t) async {
    // Unit 2 has this name in the shared fixtures
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: 100, reps: 8, weightUnit: 2, rest: 90)]),
    );
    await g.log(8, 105);
    expect(g.texts, contains('Usar 105 metric tonnes daqui pra frente'));
    await g.tap('Usar 105~metric tonnes daqui pra frente');
    expect(g.server.freya(1)!['weight_unit'], 'lb');
    await g.skipRest();
    expect(g.draft.weightUnitId, 2);
    await g.close();
  });

  group('the button is on screen: the ring shrinks, or the card goes first', () {
    for (final (name, size, scale, first) in [
      ('iPhone', const Size(393, 852), 1.0, false),
      ('small iPhone', const Size(375, 667), 1.0, true),
      ('large text', const Size(393, 852), 2.0, true),
    ]) {
      testGym(name, (t) async {
        final g = await GymHarness.open(t, _bench(), size: size, textScale: scale);
        await g.log(8, 62.5);
        final button = find.text('Usar 62,5\u00A0kg daqui pra frente');
        expect(button.hitTestable(at: const Alignment(0, 0.9)), findsOneWidget);
        if (scale == 1) {
          final last = find.text('Se não tocar, vale só para esta série.');
          expect(last.hitTestable(at: const Alignment(0, 0.9)), findsOneWidget);
        }
        expect(
          t.getTopLeft(button).dy < t.getTopLeft(find.text('A SEGUIR')).dy,
          first,
        );
        expect(t.takeException(), isNull);
        await g.close();
      });
    }
  });

  testGym('VoiceOver hears the new target and the undo', (t) async {
    final said = <String>[];
    t.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (m) async {
        final map = m as Map;
        if (map['type'] == 'announce') {
          said.add(((map['data'] as Map)['message'] as String).replaceAll('\u00A0', ' '));
        }
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
        SystemChannels.accessibility,
        null,
      ),
    );
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    said.clear();
    await g.tap('Usar 62,5~kg daqui pra frente');
    await g.tap('Desfazer');
    expect(said, ['Nova meta: 62,5 kg', 'Desfeito']);
    await g.close();
  });

  testGym('a swapped exercise never changes the plan', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 1));
    final gym = g.h.container.read(gymStateProvider.notifier);
    final other = g.state.pages
        .expand((p) => p.slotPages)
        .firstWhere((p) => p.key == 'log:2:1')
        .setConfigData!
        .exercise;
    gym.replaceExercises(originalExerciseId: 5, newExercise: other);
    await g.settle();
    await g.log(8, 62.5);
    expect(g.shows('A SEGUIR'), isTrue);
    expect(g.shows(_use), isFalse);
    expect(g.server.writes, isEmpty);
    await g.close();
  });

  testGym('an added exercise gives no card', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 1));
    final gym = g.h.container.read(gymStateProvider.notifier);
    final page = g.state.pages.firstWhere((p) => p.slotPages.any((s) => s.key == 'log:1:1'));
    final other = testCurls.copyWith(id: 7);
    gym.addExerciseAfterPage(page.key, newExercise: other);
    await g.settle();
    await g.log(8, 60);
    await g.skipRest();
    expect(g.draft.exerciseId, 7);
    await g.log(12, 30);
    expect(g.logs.last.exerciseId, 7);
    expect(g.shows(_use), isFalse);
    expect(g.server.writes, isEmpty);
    await g.close();
  });

  testGym('an added set of the same exercise: no target of the plan, and no card', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 1), restPages: false);
    final gym = g.h.container.read(gymStateProvider.notifier);
    final page = g.state.pages.firstWhere((p) => p.slotPages.any((s) => s.key == 'log:1:1'));
    gym.addExerciseAfterPage(page.key, newExercise: testCurls.copyWith(id: 5));
    await g.settle();
    await g.log(8, 60);
    g.server.setValue(1, 'weight_configs', 55);
    unawaited(g.h.load());
    await g.settle();
    final added = g.state.pages
        .expand((p) => p.slotPages)
        .firstWhere((p) => p.key.startsWith('added:'));
    expect(added.setConfigData!.weight, isNot(55));
    await g.log(8, 70);
    expect(g.logs, hasLength(2));
    expect(g.logs.last.slotEntryId, 1, reason: "it borrows the entry's id");
    expect(g.shows(_use), isFalse);
    expect([for (final l in freyaSetsToday(g.state, 5, g.logs)) l.weight], [60]);
    await g.close();
  });

  testGym('rest screens off, superset: no card before the round is over', (t) async {
    final server = FakeWger([
      entryJson(exercise: 5, reps: 8, rest: 60),
      entryJson(id: 2, exercise: 6, reps: 10, rest: 60),
    ])..supersets = {1};
    final g = await GymHarness.open(t, server, restPages: false);
    await g.log(8, 42.5);
    expect(g.texts, contains('Remada baixa'));
    expect(g.shows(_use), isFalse);
    await g.log(10, 40);
    expect(g.texts, contains('Usar 42,5 kg daqui pra frente'));
    await g.close();
  });

  testGym('with rest screens the set page has no card, also not for a refusal', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.shows('recusou'), isTrue);
    await g.skipRest();
    expect(g.texts, contains('Registrar série'));
    expect(g.shows('recusou'), isFalse);
    await g.close();
  });

  testGym('the network goes while the server was not answering: the card says so', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 503));
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.shows('O servidor não respondeu'), isTrue);
    g.h.online(false);
    await g.settle();
    expect(g.shows('Vai para a rotina quando a internet voltar.'), isTrue);
    await g.close();
  });

  testGym("the plan's unit changes while the form is open: the form is in it", (t) async {
    final g = await GymHarness.open(t, _bench());
    expect(g.draft.weightUnitId, 1);
    g.server.entry(1)['weight_unit'] = 2;
    unawaited(g.h.load());
    await g.settle();
    expect(g.draft.weightUnitId, 2);
    // A load he typed keeps the unit he typed it in
    g.h.container.read(gymLogProvider.notifier).setWeight(65);
    g.server.entry(1)['weight_unit'] = 1;
    unawaited(g.h.load());
    await g.settle();
    expect((g.draft.weight, g.draft.weightUnitId), (65, 2));
    await g.close();
  });

  testGym('back in a running workout: the target changed meanwhile is there', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 60);
    await g.skipRest();
    await g.leaveAndReturn(() async {
      g.server.setValue(1, 'weight_configs', 65);
      unawaited(g.h.load());
      await g.settle();
      // Nothing is loaded on the way back
      g.h.online(false);
    });
    expect(g.texts, contains('Meta  8 × 65 kg'));
    expect(g.draft.weightTarget, 65);
    await g.close();
  });

  testGym('opening gym mode leaves the other weeks of the plan alone', (t) async {
    final g = await GymHarness.open(t, _bench()..secondWeek = 70);
    void weeks(num first) {
      for (final days in [g.h.routine.dayData, g.h.routine.dayDataGym]) {
        expect(
          [for (final d in days) (d.iteration, d.slots.first.setConfigs.first.weight)],
          [(1, first), (2, 70)],
        );
      }
    }

    weeks(60);
    await g.log(8, 62.5);
    await g.tap('Usar 62,5~kg daqui pra frente');
    weeks(62.5);
    await g.close();
  });

  for (final restPages in [true, false]) {
    testGym('an added set stays out of the plan after a restart (rest pages $restPages)', (
      t,
    ) async {
      final g = await GymHarness.open(t, _bench(sets: 1), restPages: restPages);
      final gym = g.h.container.read(gymStateProvider.notifier);
      final page = g.state.pages.firstWhere((p) => p.slotPages.any((s) => s.key == 'log:1:1'));
      gym.addExerciseAfterPage(page.key, newExercise: testCurls.copyWith(id: 5));
      await g.settle();
      await g.log(8, 60);
      if (restPages) {
        await g.skipRest();
      }
      await g.log(8, 80);
      expect(g.logs.last.slotEntryId, 1);
      final next = g.state.pages
          .expand((p) => p.slotPages)
          .firstWhere((p) => p.key == (restPages ? 'timer:1:1' : 'log:2:1'));
      g.h.container.read(gymStateProvider.notifier).setCurrentPage(next.pageIndex);
      await g.settle();
      await g.restart();
      g.h.container
          .read(gymStateProvider.notifier)
          .setCurrentPage(
            g.state.pages.expand((p) => p.slotPages).firstWhere((p) => p.key == next.key).pageIndex,
          );
      await g.settle();
      expect(g.shows(_use), isFalse);
      await g.close();
    });
  }

  group('the server refuses the undo', () {
    Future<GymHarness> refused(WidgetTester t) async {
      final g = await GymHarness.open(t, _bench());
      await g.log(8, 62.5);
      await g.tap('Usar 62,5~kg daqui pra frente');
      g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 403));
      await g.tap('Desfazer');
      expect(g.shows('Supino reto: o servidor recusou voltar a meta para 60 kg.'), isTrue);
      expect(g.shows(_use), isFalse, reason: 'no new change behind a refused one');
      return g;
    }

    testGym('leaving it: the target is what the server has', (t) async {
      final g = await refused(t);
      g.server.beforeWrite = null;
      await g.tap('Deixar 62,5~kg');
      expect(g.shows('recusou'), isFalse);
      expect(g.shows(_use), isFalse);
      expect(g.texts, contains('8 × 62,5 kg'));
      expect(g.server.weightOf(1), 62.5);
      await g.skipRest();
      expect(g.draft.weight, 62.5);
      await g.close();
    });

    testGym('his retry puts the old target back', (t) async {
      final g = await refused(t);
      g.server.beforeWrite = null;
      await g.tap('Tentar de novo');
      expect(g.server.weightOf(1), 60);
      expect(g.shows('recusou'), isFalse);
      await g.close();
    });
  });

  testGym('a slower double tap low on the button does not undo it at once', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    final at = t.getCenter(find.text('Usar 62,5\u00A0kg daqui pra frente')) + const Offset(0, 18);
    await t.tapAt(at);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Desfazer'), findsOneWidget);
    await t.tap(find.text('Desfazer'));
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('Nova meta'), isTrue);
    await g.tap('Desfazer');
    expect(g.server.weightOf(1), 60);
    await g.close();
  });

  for (final size in const [Size(375, 667), Size(393, 852), Size(430, 932)]) {
    testGym('the card appears in its place on $size', (t) async {
      final g = await GymHarness.open(t, _bench(), size: size);
      g.h.container.read(gymLogProvider.notifier).setWeight(62.5);
      await t.pump();
      await t.tap(find.text('Registrar série'));
      final button = find.text('Usar 62,5\u00A0kg daqui pra frente');
      final seen = <double>{};
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 16));
        if (button.evaluate().isNotEmpty &&
            t
                .widgetList<Opacity>(find.ancestor(of: button, matching: find.byType(Opacity)))
                .every((o) => o.opacity == 1)) {
          seen.add(t.getCenter(button).dy.roundToDouble());
        }
      }
      expect(seen, hasLength(1));
      await g.close();
    });

    testGym('the number is not the one he just did: the card says why', (t) async {
      final g = await GymHarness.open(t, _bench());
      await g.log(9, 60);
      await g.skipRest();
      await g.log(11, 60);
      expect(g.texts, contains('Usar 9 repetições daqui pra frente'));
      expect(g.texts, contains('9 é o menor número de repetições de hoje com essa carga.'));
      await g.skipRest();
      await g.log(8, 63);
      expect(g.texts, contains('A carga da rotina muda de 2,5 em 2,5 kg.'));
      await g.close();
    });
  }

  testGym('a rep range is shown whole, and only the load changes', (t) async {
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: 60, reps: 8, maxReps: 12, rest: 90)]),
    );
    await g.log(10, 62.5);
    expect(g.shows('A meta é 8–12 × 60 kg.'), isTrue);
    await g.tap('Usar 62,5~kg daqui pra frente');
    expect(g.texts, contains('Nova meta: 8–12 × 62,5 kg'));
    expect(g.server.repsOf(1), 8);
    await g.close();
  });

  for (final unit in [1, null]) {
    testGym('a load in another unit than the target ($unit) stays as it is', (t) async {
      final g = await GymHarness.open(t, _bench()..entry(1)['weight_unit'] = unit);
      final form = g.h.container.read(gymLogProvider.notifier);
      form.editLog(g.draft.copyWith(weightUnitId: 2));
      g.server.setValue(1, 'weight_configs', 65);
      unawaited(g.h.load());
      await g.settle();
      expect((g.draft.weight, g.draft.weightUnitId, g.draft.weightTarget), (60, 2, 65));
      await g.close();
    });

    group('a finished page done once more counts both its sets', () {
      Future<GymHarness> again(WidgetTester t, List<num> reps, num more) async {
        final g = await GymHarness.open(t, _bench(sets: 3));
        for (final r in reps) {
          await g.log(r, 60);
          await g.skipRest();
        }
        final key = 'log:1:${reps.length}';
        final gym = g.h.container.read(gymStateProvider.notifier);
        final page = g.state.pages.expand((p) => p.slotPages).firstWhere((p) => p.key == key);
        gym.setCurrentPage(page.pageIndex);
        await g.settle();
        await g.tap('Adicionar séries');
        await g.log(more, 60);
        expect(g.logs, hasLength(reps.length + 1));
        return g;
      }

      testGym('the lowest of the day counts', (t) async {
        final g = await again(t, [8], 11);
        expect(g.shows(_use), isFalse);
        await g.close();
      });

      testGym('after the last planned set, the best planned number of them', (t) async {
        final g = await again(t, [10, 10, 10], 6);
        expect(g.texts, contains('Usar 10 repetições daqui pra frente'));
        await g.close();
      });
    });
  }

  testGym('after a refused change was undone, the next set is offered', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.tap('Usar 62,5~kg daqui pra frente');
    await g.tap('Desfazer');
    g.server.beforeWrite = null;
    await g.skipRest();
    await g.log(8, 65);
    await g.tap('Usar 65~kg daqui pra frente');
    expect(g.server.weightOf(1), 65);
    await g.close();
  });

  testGym('bodyweight: no word about a load', (t) async {
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: null, reps: 8, rest: 90)]),
    );
    await g.log(9, null);
    await g.skipRest();
    await g.log(11, null);
    expect(g.texts, contains('9 é o menor número de repetições de hoje.'));
    await g.close();
  });
}
