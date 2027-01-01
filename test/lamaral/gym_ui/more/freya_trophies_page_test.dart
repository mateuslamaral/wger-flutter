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

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/trophies/models/user_trophy_progression.dart';
import 'package:wger/features/trophies/screens/trophy_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';

import '../../../helpers/fake_connectivity.dart';
import '../../reminders/helpers.dart' show freshPrefs;
import 'more_fixture.dart';

void main() {
  installFakeConnectivity();
  setUp(freshPrefs);

  double top(WidgetTester tester, String text) => tester.getRect(find.text(text)).top;

  testMore('those won first, the newest on top, then the others by how far they are', (
    tester,
  ) async {
    await pumpMore(tester, TrophyScreen.routeName);
    expect(find.text('Ganhos · 3'), findsOneWidget);
    expect(find.text('A ganhar · 3'), findsOneWidget);
    final order = [
      'Ganhos · 3',
      'Return to training',
      'Elephant lifter',
      'Beginner',
      'A ganhar · 3',
      'Space Station',
      'Unstoppable',
      'Early Bird',
    ];
    expect([
      for (final s in order) top(tester, s),
    ], orderedEquals([for (final s in order) top(tester, s)]..sort()));
    expect(find.text('5 nov 2026'), findsOneWidget);
  });

  testMore('only one that counts up has a bar, with its numbers', (tester) async {
    await pumpMore(tester, TrophyScreen.routeName);
    expect(
      [for (final bar in tester.widgetList<FreyaBar>(find.byType(FreyaBar))) bar.value],
      [0.62, 0.4],
    );
    expect(find.text('12 / 30'), findsOneWidget);
    // As numbers are written here, not as the server wrote them
    expect(find.text('279.000 / 450.000'), findsOneWidget);
  });

  testMore('VoiceOver hears each as one, with the day it was won', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpMore(tester, TrophyScreen.routeName);
    expect(
      find.semantics.byLabel(
        RegExp(r'^Beginner\nComplete your first workout\nganho em 1 de novembro de 2026$'),
      ),
      findsOne,
    );
    semantics.dispose();
  });

  testMore('they are on their way, then there', (tester) async {
    final answer = Completer<List<UserTrophyProgression>>();
    await pumpMore(
      tester,
      TrophyScreen.routeName,
      trophies: () => answer.future,
      settle: false,
    );
    await tester.pump();
    expect(find.byType(FreyaLoadingCard), findsOneWidget);
    answer.complete(sampleTrophies);
    await tester.pumpAndSettle();
    expect(find.text('Ganhos · 3'), findsOneWidget);
    expect(find.byType(FreyaLoadingCard), findsNothing);
  });

  for (final (name, first) in <(String, Future<List<UserTrophyProgression>> Function())>[
    ('an error', () async => throw StateError('x')),
    ('nothing', () async => []),
  ]) {
    testMore('$name in place of them can be tried again', (tester) async {
      var answer = first;
      await pumpMore(
        tester,
        TrophyScreen.routeName,
        trophies: () => answer(),
      );
      expect(find.text('Não carregou'), findsOneWidget);
      answer = () async => sampleTrophies;
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Ganhos · 3'), findsOneWidget);
    });
  }

  testMore('opened again it asks again: a workout may have won one', (tester) async {
    var answer = sampleTrophies.sublist(1);
    final m = await pumpMore(tester, TrophyScreen.routeName, trophies: () async => answer);
    expect(find.text('Ganhos · 2'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    answer = sampleTrophies;
    unawaited(m.navigator.currentState!.pushNamed(TrophyScreen.routeName));
    await tester.pumpAndSettle();
    expect(find.text('Ganhos · 3'), findsOneWidget);
  });

  testMore('without internet it does not say there are none', (tester) async {
    await pumpMore(tester, TrophyScreen.routeName, trophies: () async => [], online: false);
    expect(find.byType(FreyaLoadingCard), findsNothing);
    expect(find.text('Sem internet'), findsOneWidget);
  });

  testMore('nothing is cut at 200 % on a small iPhone', (tester) async {
    await pumpMore(tester, TrophyScreen.routeName, textScale: 2, width: 320, height: 568);
    expect(tester.takeException(), isNull);
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      expect(text.maxLines, isNull);
    }
  });
}
