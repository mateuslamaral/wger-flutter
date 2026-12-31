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
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym_ui/progression/gym_targets.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../../../../test_data/exercises.dart';
import '../../../helpers/fake_connectivity.dart';
import '../finders.dart';
import '../freya_a11y.dart';
import 'gym_harness.dart';
import 'harness.dart';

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
    expect(g.shows('A seguir'), isTrue);
    expect(g.offers, isEmpty);
    await g.skipRest();
    await g.log(8, 62.5);
    expect(g.offers, contains('Atualizar carga: 62,5 kg'));
    expect(g.server.writes, isEmpty, reason: 'nothing changes before the tap');
    await g.close();
  });

  testGym('the tap: the plan, the next sets and the open form follow; undo takes it back', (
    t,
  ) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    await g.update('62,5~kg');
    expect(g.server.weightOf(1), 62.5);
    expect(g.server.weightOf(2), 40);
    expect(g.server.changes(1).single['set_nr'], 1);
    expect(g.shows('Plano atualizado: 62,5 kg. Vale para as próximas séries e treinos.'), isTrue);
    expect(g.texts, contains('8 × 62,5 kg'));
    expect(g.offers, isEmpty);
    await g.undo();
    expect(g.server.weightOf(1), 60);
    expect(g.offers, contains('Atualizar carga: 62,5 kg'));
    await g.update('62,5~kg');
    await g.skipRest();
    expect(g.texts, contains('\uFFFC 8 × 62,5 kg'), reason: 'with the sign for a changed plan');
    expect(g.draft.weight, 62.5);
    expect(g.draft.weightTarget, 62.5);
    // The next rest offers nothing: he did the new target
    await g.log(8, null);
    expect(g.shows('A seguir'), isTrue);
    expect(find.byType(FreyaTargetCard).hitTestable(), findsNothing);
    expect(g.shows('Plano atualizado: '), isFalse);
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
    await g.update('62,5~kg');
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
    expect(g.offers, contains('Atualizar: 10 × 42,5 kg'));
    expect(find.bySemanticsLabel(RegExp('Agora é 12.×.40.kg')), findsOne);
    await g.skipRest();
    await g.log(7, 42.5);
    expect(g.offers, contains('Atualizar: 8 × 42,5 kg'));
    expect(g.shows('Mínimo: 8 reps.'), isTrue);
    await g.close();
  });

  testGym('superset: nothing between the two, both after the round, each on its own', (t) async {
    final server = FakeWger([
      entryJson(exercise: 5, reps: 8, rest: 60),
      entryJson(id: 2, exercise: 6, reps: 10, rest: 60),
    ])..supersets = {1};
    final g = await GymHarness.open(t, server);
    await g.log(8, 42.5);
    if (g.shows('A seguir')) {
      fail('a superset has no rest inside the round');
    }
    await g.log(10, 45);
    expect(g.texts, containsAllInOrder(['Supino reto', 'Atualizar carga:', '42,5 kg']));
    expect(g.texts, containsAllInOrder(['Remada baixa', 'Atualizar carga:', '45 kg']));
    await g.update('45~kg');
    expect((server.weightOf(1), server.weightOf(2)), (40, 45));
    expect(g.offers, contains('Atualizar carga: 42,5 kg'));
    expect(g.shows('Plano atualizado: 45 kg. Vale para as próximas séries e treinos.'), isTrue);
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
    expect(g.texts, contains('30 → 32,5 kg'));
    expect(find.bySemanticsLabel(RegExp('carga: 32,5.kg. Tríceps corda, 1ª carga. ')), findsOne);
    await g.update('30 → 32,5~kg');
    expect(
      [
        for (final i in [1, 2, 3]) server.weightOf(i),
      ],
      [32.5, 25, 20],
    );
    expect(g.shows('Plano atualizado: 32,5 kg. 1ª carga. '), isTrue);
    await g.close();
  });

  testGym('drop-set: more reps and more load, both old numbers', (t) async {
    final server = FakeWger([
      for (final (i, w) in [30, 25].indexed)
        entryJson(id: i + 1, exercise: 7, type: 'dropset', weight: w, reps: 8, rest: i * 90),
    ]);
    final g = await GymHarness.open(t, server);
    await g.log(8, 30);
    await g.tap('Começar série');
    await g.log(10, 27.5);
    expect(g.texts, contains('8 × 25 → 10 × 27,5 kg'));
    await g.update('8~×~25 → 10~×~27,5~kg');
    expect(g.texts, contains('8 × 25 → 10 × 27,5 kg'));
    await g.close();
  });

  testGym('drop-set: a later load, taken offline and refused, still says which', (t) async {
    final server = FakeWger([
      for (final (i, w) in [30, 25].indexed)
        entryJson(id: i + 1, exercise: 7, type: 'dropset', weight: w, reps: 8, rest: i * 90),
    ]);
    final g = await GymHarness.open(t, server);
    await g.log(8, 30);
    await g.tap('Começar série');
    await g.log(8, 27.5);
    expect(g.shows('2ª carga'), isTrue);
    g.h.online(false);
    await g.update('25 → 27,5~kg');
    expect(g.shows('Plano atualizado: 27,5 kg. 2ª carga. '), isTrue);
    expect(g.shows('Envia quando houver internet'), isTrue);
    server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    g.h.online(true);
    await g.settle();
    expect(g.shows('Tríceps corda, 2ª carga'), isTrue);
    expect(g.texts, contains('Carga não atualizada: 27,5 kg'));
    await g.close();
  });

  testGym('lighter: the arrow and the word go down', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 55);
    expect(g.offers, contains('Atualizar carga: 55 kg'));
    expect(freyaIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(freyaIcon(Icons.arrow_upward_rounded), findsNothing);
    await g.close();
  });

  testGym('the name is on the button only when the next set is of another exercise', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 2));
    List<String> card() => [
      for (final w in t.widgetList<RichText>(
        find.descendant(of: find.byType(FreyaTargetCard), matching: find.byType(RichText)),
      ))
        w.text.toPlainText(),
    ];
    await g.log(8, 62.5);
    expect(card(), isNot(contains('Supino reto')));
    await g.skipRest();
    await g.log(8, 65);
    expect(card(), contains('Supino reto'));
    await g.close();
  });

  for (final (name, size, scale) in [
    ('iPhone', const Size(393, 852), 1.0),
    ('small iPhone', const Size(375, 667), 1.0),
    ('large text', const Size(393, 852), 2.0),
  ]) {
    testGym('44 pt and a name for all that can be tapped: $name', (t) async {
      final g = await GymHarness.open(t, _bench(), size: size, textScale: scale);
      await expectTouchable(t, reason: 'set');
      await g.log(8, 62.5);
      await expectTouchable(t, reason: 'offer');
      await g.update('62,5~kg');
      await expectTouchable(t, reason: 'taken');
      final semantics = t.ensureSemantics();
      await t.pump();
      expect(tappableNames(t), contains('Desfazer'));
      semantics.dispose();
      g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
      await g.undo();
      expect(g.shows('Não desfez'), isTrue);
      await expectTouchable(t, reason: 'problem');
      await g.close();
    });
  }

  for (final scale in [1.0, 1.3, 2.0, 3.0]) {
    testGym('the open history at ${scale}x: an old set with its date, today without', (t) async {
      final g = await GymHarness.open(t, _bench(), textScale: scale);
      g.logs.add(
        Log(
          id: 'old',
          exerciseId: 5,
          routineId: 7,
          repetitions: 8,
          weight: 57.5,
          date: DateTime(2025, 11, 28, 18),
        ),
      );
      await g.log(8, 60);
      await g.skipRest();
      final row = freyaIcon(Icons.history_rounded);
      await t.dragUntilVisible(row, find.byType(ListView).first, const Offset(0, -100));
      await t.ensureVisible(row);
      await g.settle();
      expect(find.bySemanticsLabel(RegExp('Última vez')), findsOne);
      await t.tap(row);
      await g.settle();
      await t.dragUntilVisible(
        find.byKey(const ValueKey('freya-past-log-old')),
        find.byType(ListView).first,
        const Offset(0, -100),
      );
      await g.settle();
      expect(t.takeException(), isNull);
      final old = find.descendant(
        of: find.byKey(const ValueKey('freya-past-log-old')),
        matching: find.textContaining('8\u00A0×\u00A057,5'),
      );
      expect(t.getSize(old).width, greaterThan(60));
      expect(find.text('28 nov 2025'), findsOneWidget);
      expect(g.shows('em 28 de novembro de 2025'), isTrue);
      expect(find.text('hoje'), findsNothing);
      await g.close();
    });
  }

  testGym('large text: what is cut at the bottom fades out, until he scrolls there', (t) async {
    final g = await GymHarness.open(t, _bench(), size: const Size(375, 667), textScale: 2);
    await g.log(8, 62.5);
    final more = find.byType(FreyaScrollMore);
    bool hint() => t
        .widget<Scrollbar>(find.descendant(of: more, matching: find.byType(Scrollbar)))
        .thumbVisibility!;
    final scroll = t.state<ScrollableState>(
      find.descendant(of: more, matching: find.byType(Scrollable)),
    );
    expect(scroll.position.extentAfter, greaterThan(14));
    expect(hint(), isTrue);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await t.pump();
    await t.pump();
    expect(hint(), isFalse);
    await g.close();
  });

  testGym('all of it fits: no hint', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    final bar = find.descendant(of: find.byType(FreyaScrollMore), matching: find.byType(Scrollbar));
    expect(t.widget<Scrollbar>(bar).thumbVisibility, isFalse);
    await g.close();
  });

  testGym('last set of an exercise: from the next workout', (t) async {
    final g = await GymHarness.open(t, _bench(sets: 1));
    await g.log(8, 62.5);
    await g.update('62,5~kg');
    expect(
      g.texts,
      containsAllInOrder(['Supino reto', '62,5 kg']),
    );
    expect(
      g.shows('Plano atualizado: 62,5 kg'),
      isTrue,
    );
    await g.close();
  });

  testGym('rest screens off: the card is on the next set, the last one on the end page', (t) async {
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: 60, reps: 8, sets: 2, rest: 90)]),
      restPages: false,
    );
    expect(g.offers, isEmpty);
    await g.log(8, 62.5);
    expect(g.offers, contains('Atualizar carga: 62,5 kg'));
    expect(g.shows('Registrar série'), isTrue);
    await g.log(8, 65);
    expect(g.offers, contains('Atualizar carga: 65 kg'));
    expect(g.shows('Registrar série'), isFalse);
    await g.close();
  });

  testGym('offline: kept on the phone, said so, and sent when the network is back', (t) async {
    final g = await GymHarness.open(t, _bench());
    g.h.online(false);
    await g.log(8, 62.5);
    await g.update('62,5~kg');
    expect(g.shows('Envia quando houver internet'), isTrue);
    expect(g.server.writes, isEmpty);
    g.h.online(true);
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('Envia quando houver internet'), isFalse);
    expect(g.shows('Plano atualizado: 62,5 kg'), isTrue);
    await g.close();
  });

  testGym('the server does not answer: waiting, and it tries again by itself', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 503));
    await g.update('62,5~kg');
    expect(g.shows('Envia quando houver internet'), isTrue);
    g.server.beforeWrite = null;
    await t.pump(const Duration(minutes: 2, seconds: 1));
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('Envia quando houver internet'), isFalse);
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
    await g.update('62,5~kg');
    expect(
      g.texts,
      containsAllInOrder(['Supino reto', 'Carga não atualizada: 62,5 kg']),
    );
    final before = tries;
    await t.pump(const Duration(minutes: 5));
    await g.settle();
    expect(tries, before);
    await g.tap('Reenviar');
    expect(tries, before + 1);
    expect(g.shows('Não deu de novo.'), isTrue);
    expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    g.server.beforeWrite = null;
    await g.tap('Reenviar');
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('não atualizada'), isFalse);
    await g.close();
  });

  testGym('refused, then undone: the target is the old one again', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.update('62,5~kg');
    await g.tap('Desfazer');
    expect(g.shows('não atualizada'), isFalse);
    expect(g.texts, contains('8 × 60 kg'));
    expect(g.server.weightOf(1), 60);
    await g.close();
  });

  group('the plan was changed elsewhere meanwhile', () {
    Future<GymHarness> conflict(WidgetTester t, {bool restPages = true}) async {
      final g = await GymHarness.open(t, _bench(), restPages: restPages);
      g.h.online(false);
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      g.server.setValue(1, 'weight_configs', 65);
      g.h.online(true);
      await g.settle();
      expect(
        g.texts,
        containsAllInOrder(['Supino reto', 'A carga mudou em outro lugar']),
      );
      expect(g.server.weightOf(1), 65);
      return g;
    }

    testGym('leaving it keeps the other number', (t) async {
      final g = await conflict(t);
      await g.tap('Manter 65~kg');
      expect(g.server.weightOf(1), 65);
      expect(g.shows('em outro lugar'), isFalse);
      expect(g.texts, contains('8 × 65 kg'));
      expect(g.offers, isEmpty, reason: 'he just answered that');
      // The next set can be offered again
      await g.skipRest();
      await g.log(8, 67.5);
      expect(g.offers, contains('Atualizar carga: 67,5 kg'));
      await g.close();
    });

    testGym('nothing to write over: the plan stays, also on screen when the reload fails', (
      t,
    ) async {
      final g = await GymHarness.open(t, _bench());
      g.h.online(false);
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      expect(g.texts, contains('8 × 62,5 kg'), reason: 'A seguir has the new target');
      // The plan got a second number, for later weeks
      final loads = g.server.entry(1)['weight_configs'] as List;
      loads.add({...loads.single as Map<String, dynamic>, 'id': 777, 'iteration': 2});
      var reads = 0;
      g.server.duringRead = () async {
        if (++reads > 1) {
          throw http.ClientException('gone again');
        }
      };
      g.h.online(true);
      await g.settle();
      expect(reads, greaterThan(1));
      expect(g.texts, contains('A rotina mudou. Carga não atualizada: 62,5 kg'));
      expect(g.texts, contains('8 × 60 kg'));
      expect(g.texts, isNot(contains('8 × 62,5 kg')));
      g.server.duringRead = null;
      await g.tap('OK');
      expect(g.shows('não atualizada'), isFalse);
      expect(g.texts, contains('8 × 60 kg'));
      await g.skipRest();
      expect(g.draft.weightTarget, 60);
      await g.close();
    });

    testGym('undone and taken again offline: what waits behind the conflict shows nowhere', (
      t,
    ) async {
      final g = await GymHarness.open(t, _bench());
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      expect(g.server.weightOf(1), 62.5);
      g.h.online(false);
      await g.undo();
      await g.update('62,5~kg');
      g.server.setValue(1, 'weight_configs', 70);
      var reads = 0;
      g.server.duringRead = () async {
        if (++reads > 1) {
          throw http.ClientException('gone again');
        }
      };
      g.h.online(true);
      await g.settle();
      expect(g.texts, contains('A carga mudou em outro lugar'));
      expect(g.texts, contains('8 × 70 kg'));
      expect(g.shows('62,5 kg'), isFalse);
      expect(find.byTooltip('Desfazer'), findsNothing, reason: 'nothing was saved');
      await t.pump(const Duration(seconds: 30)); // the app's own retries
      await g.close();
    });

    for (final (answer, weight) in [('Manter 70~kg', 70), ('Usar 62,5~kg', 62.5)]) {
      testGym('$answer: the repetitions behind it are sent and stay, without any reload', (
        t,
      ) async {
        final g = await GymHarness.open(t, _bench());
        await g.log(8, 62.5);
        g.h.online(false);
        await g.update('62,5~kg');
        gymNow = gymNow.add(const Duration(days: 1));
        final next = [set(9, 62.5, exercise: g.logs.first.exerciseId, session: 's2')];
        final offer = await g.h.offer(next);
        await g.h.progression.accept(offer!, sessionId: 's2');
        await g.settle();
        expect(g.h.shown(1), (9, 62.5));
        g.server.setValue(1, 'weight_configs', 70);
        var reads = 0;
        g.server.duringRead = () async {
          if (++reads > 1) {
            throw http.ClientException('gone again');
          }
        };
        g.h.online(true);
        await t.pump(const Duration(seconds: 40)); // the app's own retries run out
        await g.settle();
        expect(g.h.shown(1), (8, 70));
        g.server.duringRead = () async {
          if (g.server.repsOf(1) == 9) {
            throw http.ClientException('gone again');
          }
        };
        await g.tap(answer);
        await t.pump(const Duration(seconds: 40));
        await g.settle();
        expect((g.server.repsOf(1), g.server.weightOf(1)), (9, weight));
        expect(g.h.shown(1), (9, weight));
        await g.close();
      });
    }

    testGym('an undo that met another number: the reload fails, that number shows', (t) async {
      final g = await GymHarness.open(t, _bench());
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      g.h.online(false);
      await g.undo();
      expect(g.texts, contains('8 × 60 kg'));
      g.server.setValue(1, 'weight_configs', 70);
      var reads = 0;
      g.server.duringRead = () async {
        if (++reads > 1) {
          throw http.ClientException('gone again');
        }
      };
      g.h.online(true);
      await g.settle();
      expect(g.texts, contains('8 × 70 kg'));
      expect(g.texts, isNot(contains('8 × 60 kg')));
      await t.pump(const Duration(seconds: 30)); // the app's own retries
      await g.close();
    });

    testGym('the reload fails: the number found shows, then his when he uses it', (t) async {
      final g = await GymHarness.open(t, _bench());
      g.h.online(false);
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      g.server.setValue(1, 'weight_configs', 65);

      // Only the check before the write gets an answer, no reload
      var reads = 0;
      g.server.duringRead = () async {
        if (++reads > 1) {
          throw http.ClientException('gone again');
        }
      };
      g.h.online(true);
      await g.settle();
      expect(g.texts, contains('8 × 65 kg'));
      await t.pump(const Duration(seconds: 30)); // the app's own retries
      g.server.duringRead = () async {
        if (g.server.writes.isNotEmpty) {
          throw http.ClientException('gone again');
        }
      };
      await g.tap('Usar 62,5~kg');
      expect(g.server.weightOf(1), 62.5);
      expect(g.texts, contains('8 × 62,5 kg'));
      expect(g.texts, isNot(contains('8 × 65 kg')));
      await t.pump(const Duration(seconds: 30)); // the app's own retries
      await g.close();
    });

    testGym('rest screens off: the next set is offered again', (t) async {
      final g = await conflict(t, restPages: false);
      await g.tap('Manter 65~kg');
      expect(g.offers, isEmpty);
      await g.log(8, 67.5);
      expect(g.offers, contains('Atualizar carga: 67,5 kg'));
      await g.close();
    });

    testGym('using his anyway writes it', (t) async {
      final g = await conflict(t);
      await g.tap('Usar 62,5~kg');
      expect(g.server.weightOf(1), 62.5);
      expect(g.shows('em outro lugar'), isFalse);
      expect(g.texts, contains('8 × 62,5 kg'));
      await g.close();
    });
  });

  testGym('a double tap changes the plan once', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    final button = find.text('62,5\u00A0kg');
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
    expect(g.offers, contains('Atualizar carga: 105 metric tonnes'));
    await g.update('105~metric tonnes');
    expect(g.server.freya(1)!['weight_unit'], 'lb');
    await g.skipRest();
    expect(g.draft.weightUnitId, 2);
    await g.close();
  });

  group('the button is on screen: the ring shrinks, or the card goes first', () {
    for (final (name, size, scale, first) in [
      ('iPhone', const Size(393, 852), 1.0, false),
      ('small iPhone', const Size(375, 667), 1.0, false),
      ('large text', const Size(393, 852), 2.0, false),
      ('small iPhone, large text', const Size(375, 667), 2.0, true),
    ]) {
      testGym(name, (t) async {
        final g = await GymHarness.open(t, _bench(), size: size, textScale: scale);
        await g.log(8, 62.5);
        final button = find.text('62,5\u00A0kg');
        expect(button.hitTestable(at: const Alignment(0, 0.9)), findsOneWidget);
        expect(
          t.getTopLeft(button).dy < t.getTopLeft(spoken(RegExp('^A seguir'))).dy,
          first,
        );
        expect(t.takeException(), isNull);
        await g.close();
      });
    }
  });

  testGym("the button's name for VoiceOver says how far the change reaches", (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    expect(
      find.bySemanticsLabel(
        RegExp('Atualizar carga: 62,5.kg. Supino reto. Vale para as próximas séries e treinos.'),
      ),
      findsOneWidget,
    );
    await g.close();
  });

  testGym('in English: the words of the button, the undo and a done set', (t) async {
    final g = await GymHarness.open(t, _bench(), locale: const Locale('en'));
    final page = g.state.currentPage;
    await g.log(8, 62.5);
    expect(g.shows('Update load: 62.5 kg. Supino reto. For the next sets and workouts.'), isTrue);
    await g.update('62.5~kg');
    expect(g.shows('Plan updated: 62.5 kg'), isTrue);
    await t.tap(find.byTooltip('Undo'));
    await g.settle();
    expect(g.shows('Update load: 62.5 kg'), isTrue);
    g.h.container.read(gymStateProvider.notifier).goTo(page);
    await g.settle();
    expect(find.text('Edit'), findsOneWidget);
    expect(g.shows('Save set'), isFalse);
    await g.close();
  });

  testGym('VoiceOver says which of the numbers is the plan', (t) async {
    final g = await GymHarness.open(t, _bench());
    expect(find.bySemanticsLabel(RegExp('Plano: 8.×.60.kg')), findsOneWidget);
    await g.close();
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
    await g.update('62,5~kg');
    await g.undo();
    expect(said, ['Plano atualizado: 62,5 kg', 'Desfeito']);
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
    expect(g.shows('A seguir'), isTrue);
    expect(g.offers, isEmpty);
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
    expect(g.offers, isEmpty);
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
    expect(g.offers, isEmpty);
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
    expect(g.offers, isEmpty);
    await g.log(10, 40);
    expect(g.offers, contains('Atualizar carga: 42,5 kg'));
    await g.close();
  });

  testGym('with rest screens the set page has no card, also not for a refusal', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.update('62,5~kg');
    expect(g.shows('não atualizada'), isTrue);
    await g.skipRest();
    expect(g.shows('Registrar série'), isTrue);
    expect(g.shows('não atualizada'), isFalse);
    await g.close();
  });

  testGym('the network goes while the server was not answering: the card says so', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 503));
    await g.update('62,5~kg');
    expect(g.shows('Envia quando houver internet'), isTrue);
    g.h.online(false);
    await g.settle();
    expect(g.shows('Envia quando houver internet'), isTrue);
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
    expect(g.texts, contains('8 × 65 kg'));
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
    await g.update('62,5~kg');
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
      expect(g.offers, isEmpty);
      await g.close();
    });
  }

  group('the server refuses the undo', () {
    Future<GymHarness> refused(WidgetTester t) async {
      final g = await GymHarness.open(t, _bench());
      await g.log(8, 62.5);
      await g.update('62,5~kg');
      g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 403));
      await g.undo();
      expect(g.shows('Não desfez'), isTrue);
      expect(g.offers, isEmpty, reason: 'no new change behind a refused one');
      return g;
    }

    testGym('leaving it: the target is what the server has', (t) async {
      final g = await refused(t);
      g.server.beforeWrite = null;
      await g.tap('Manter 62,5~kg');
      expect(g.shows('Não desfez'), isFalse);
      expect(g.offers, isEmpty);
      expect(g.texts, contains('8 × 62,5 kg'));
      expect(g.server.weightOf(1), 62.5);
      await g.skipRest();
      expect(g.draft.weight, 62.5);
      await g.close();
    });

    testGym('his retry puts the old target back', (t) async {
      final g = await refused(t);
      g.server.beforeWrite = null;
      await g.tap('Reenviar');
      expect(g.server.weightOf(1), 60);
      expect(g.shows('Não desfez'), isFalse);
      await g.close();
    });
  });

  testGym('a slower double tap low on the button does not undo it at once', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    final at = t.getCenter(find.text('62,5\u00A0kg')) + const Offset(0, 18);
    await t.tapAt(at);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.tap(find.byTooltip('Desfazer'));
    await g.settle();
    expect(g.server.weightOf(1), 62.5);
    expect(g.shows('Plano atualizado: 62,5 kg. Vale para as próximas séries e treinos.'), isTrue);
    await g.undo();
    expect(g.server.weightOf(1), 60);
    await g.close();
  });

  for (final size in const [Size(375, 667), Size(393, 852), Size(430, 932)]) {
    testGym('the card appears in its place on $size', (t) async {
      final g = await GymHarness.open(t, _bench(), size: size);
      g.h.container.read(gymLogProvider.notifier).setWeight(62.5);
      await t.pump();
      await t.tap(spoken('Registrar série'));
      final button = find.text('62,5\u00A0kg');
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
  }

  testGym('the number is not the one he just did: the card says why', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(9, 60);
    await g.skipRest();
    await g.log(11, 60);
    expect(g.offers, contains('Atualizar reps: 9'));
    expect(g.shows('Menor série de hoje.'), isTrue);
    await g.skipRest();
    await g.log(8, 63);
    expect(g.shows('De 2,5 em 2,5 kg.'), isTrue);
    expect(find.bySemanticsLabel(RegExp(r'Agora é .*\. De 2,5 em 2,5.kg\.$')), findsOne);
    await g.close();
  });

  testGym('a rep range is shown whole, and only the load changes', (t) async {
    final g = await GymHarness.open(
      t,
      FakeWger([entryJson(exercise: 5, weight: 60, reps: 8, maxReps: 12, rest: 90)]),
    );
    await g.log(10, 62.5);
    expect(find.bySemanticsLabel(RegExp('Agora é 8–12.×.60.kg')), findsOne);
    await g.update('62,5~kg');
    expect(g.shows('Plano atualizado: 62,5 kg. Vale para as próximas séries e treinos.'), isTrue);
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
  }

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
      await g.tap('Adicionar série');
      await g.log(more, 60);
      expect(g.logs, hasLength(reps.length + 1));
      return g;
    }

    testGym('the lowest of the day counts', (t) async {
      final g = await again(t, [8], 11);
      expect(g.offers, isEmpty);
      await g.close();
    });

    testGym('after the last planned set, the best planned number of them', (t) async {
      final g = await again(t, [10, 10, 10], 6);
      expect(g.offers, contains('Atualizar reps: 10'));
      await g.close();
    });
  });

  testGym('after a refused change was undone, the next set is offered', (t) async {
    final g = await GymHarness.open(t, _bench());
    await g.log(8, 62.5);
    g.server.beforeWrite = (_, _) => throw WgerHttpException(http.Response('{}', 400));
    await g.update('62,5~kg');
    await g.tap('Desfazer');
    g.server.beforeWrite = null;
    await g.skipRest();
    await g.log(8, 65);
    await g.update('65~kg');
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
    expect(g.shows('Menor série de hoje.'), isTrue);
    await g.close();
  });
}
