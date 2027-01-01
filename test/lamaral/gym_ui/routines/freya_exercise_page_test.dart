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
import 'package:wger/core/consts.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/exercises/widgets/exercises.dart';
import 'package:wger/features/exercises/widgets/images.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../reminders/helpers.dart' show freshPrefs, initTz;
import '../finders.dart';
import '../freya_a11y.dart';
import 'routines_fixture.dart';

const _route = ExerciseDetailScreen.routeName;

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testPage('name, kind, how to do it, notes and muscles by their everyday names', (t) async {
    await pumpPage(t, _route, arguments: incline, height: 2400);
    for (final text in [
      'Supino inclinado com halteres',
      'Peito · Banco, Haltere',
      'Também: Supino 30 graus',
      'Como fazer',
      'Notas',
      'Ombros para trás e para baixo.',
      'Músculos',
      'Variações',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('Deite no banco', findRichText: true), findsOneWidget);
    expect(find.text('Principais: Peito', findRichText: true), findsOneWidget);
    expect(find.text('Secundários: Ombros, Tríceps', findRichText: true), findsOneWidget);
    expect(find.byType(ExerciseImageWidget), findsOneWidget);
    // Front and back
    expect(find.byType(MuscleWidget), findsNWidgets(2));
  });

  testPage('the signs beside the muscles have the colours of the figures', (t) async {
    await pumpPage(t, _route, arguments: incline, height: 2400);
    expect(
      [for (final i in t.widgetList<FreyaSetIcon>(find.byType(FreyaSetIcon))) i.color],
      [COLOR_MAIN_MUSCLES, COLOR_SECONDARY_MUSCLES],
    );
  });

  testPage('a variation opens its own page; the exercise itself is not one', (t) async {
    final p = await pumpPage(t, _route, arguments: incline, height: 2400);
    expect(find.text('Supino inclinado com halteres'), findsOneWidget);
    await t.tap(find.text('Supino reto com barra'));
    await t.pumpAndSettle();
    expect(p.pushed.last, (name: _route, arguments: bench));
    expect(find.text('Peito · Banco, Barra'), findsOneWidget);
  });

  testPage('what an exercise does not have takes no room', (t) async {
    await pumpPage(t, _route, arguments: pushdown, height: 2400);
    for (final title in ['Notas', 'Variações']) {
      expect(find.text(title), findsNothing, reason: title);
    }
    expect(find.textContaining('Também'), findsNothing);
    expect(find.byType(ExerciseImageWidget), findsNothing);
  });

  testPage('in English', (t) async {
    await pumpPage(t, _route, arguments: incline, height: 2400, locale: const Locale('en'));
    for (final text in ['Incline dumbbell press', 'How to do it', 'Muscles', 'Variations']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testPage('each of several pictures has paper under it, and its place said', (t) async {
    await pumpPage(t, _route, arguments: fly);
    Finder paper() => find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == Colors.white,
    );
    expect(paper(), findsOneWidget);
    expect(spoken('Crucifixo, imagem 1 de 2'), findsOneWidget);
    // The lit dot is the one of the picture shown
    List<bool> dots() => [
      for (final dot in t.widgetList<Container>(find.byType(Container)))
        if (dot.decoration case BoxDecoration(shape: BoxShape.circle, :final color))
          color == freyaColors(Brightness.dark).accentBright,
    ];
    expect(dots(), [true, false]);
    await t.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await t.pumpAndSettle();
    expect(spoken('Crucifixo, imagem 2 de 2'), findsOneWidget);
    expect(dots(), [false, true]);
    expect(paper(), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testPage('everything can be touched and has a name, text at $scale', (t) async {
      await pumpPage(t, _route, arguments: incline, textScale: scale, width: 375, height: 3600);
      await expectTouchable(t);
      expect(spoken('Supino inclinado com halteres'), findsOneWidget);
    });
  }
}
