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
import 'package:wger/lamaral/gym_ui/freya_rir_picker.dart';

import '../../helpers/pump_app.dart';

const _pt = Locale('pt', 'BR');
const _en = Locale('en');

void main() {
  late List<num?> changes;
  num? value;

  setUp(() {
    changes = [];
    value = null;
  });

  Future<void> pump(
    WidgetTester t, {
    Locale locale = _pt,
    bool planned = true,
    bool enabled = true,
    Size size = const Size(390, 844),
    double scale = 1,
  }) => pumpApp(
    t,
    StatefulBuilder(
      builder: (context, setState) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: FreyaRirPicker(
              value: value,
              planned: planned,
              enabled: enabled,
              onChanged: (v) => setState(() {
                changes.add(v);
                value = v;
              }),
            ),
          ),
        ),
      ),
    ),
    locale: locale,
    size: size,
  );

  Finder chip(String n) => find.descendant(of: find.byType(InkWell), matching: find.text(n));

  for (final (locale, two, half, rirWord) in [
    (_pt, '2 repetições em reserva', 'Mais meia repetição em reserva', 'Repetições em reserva'),
    (_en, '2 reps in reserve', 'Half a rep more in reserve', 'Reps in reserve'),
  ]) {
    testWidgets(
      '${locale.languageCode}: one tap sets, a second tap on the chosen number clears it',
      (t) async {
        final semantics = t.ensureSemantics();
        await pump(t, locale: locale);
        expect(find.bySemanticsLabel(two), findsOneWidget);
        expect(find.bySemanticsLabel(rirWord), findsOneWidget);
        await t.tap(chip('2'));
        await t.pump();
        await t.tap(chip('2'));
        await t.pump();
        expect(changes, [2, null]);
        semantics.dispose();
      },
    );

    testWidgets(
      '${locale.languageCode}: +½ adds half to the chosen number and takes it off again',
      (t) async {
        final semantics = t.ensureSemantics();
        value = 1;
        await pump(t, locale: locale);
        await t.tap(find.bySemanticsLabel(half));
        await t.pump();
        expect(find.text('1½'), findsOneWidget);
        // Another number keeps the half; the chosen one (1½) clears it all.
        await t.tap(chip('3'));
        await t.pump();
        await t.tap(chip('3½'));
        await t.pump();
        await t.tap(chip('4'));
        await t.pump();
        await t.tap(find.bySemanticsLabel(half));
        await t.pump();
        expect(changes, [1.5, 3.5, null, 4, 4.5]);
        expect(
          find.text('4½'),
          findsOneWidget,
          reason: '4.5 is 4 with the +½ toggle, not a chip of its own',
        );
        semantics.dispose();
      },
    );
  }

  testWidgets('+½ does nothing without a number', (t) async {
    await pump(t);
    await t.tap(find.text('+½'));
    await t.pump();
    expect(changes, isEmpty);
  });

  testWidgets('not planned and none set: only "+ RiR", which opens the chips', (t) async {
    await pump(t, planned: false);
    expect(chip('2'), findsNothing);
    await t.tap(find.text('RiR'));
    await t.pump();
    await t.tap(chip('2'));
    await t.pump();
    expect(changes, [2]);
  });

  testWidgets('not planned but set: the chips show at once', (t) async {
    value = 2;
    await pump(t, planned: false);
    expect(chip('2'), findsOneWidget);
  });

  testWidgets('disabled: shown, nothing can be tapped, "+ RiR" included', (t) async {
    value = 2;
    await pump(t, enabled: false);
    await t.tap(chip('2'));
    await t.tap(find.text('+½'));
    await t.pump();
    expect(changes, isEmpty);
    value = null;
    await pump(t, planned: false, enabled: false);
    await t.tap(find.text('RiR'));
    await t.pump();
    expect(chip('2'), findsNothing);
  });

  for (final locale in [_pt, _en]) {
    testWidgets('${locale.languageCode}: a small iPhone at 200% text fits, half value shown', (
      t,
    ) async {
      value = 4.5;
      await pump(t, locale: locale, size: const Size(320, 568), scale: 2);
      expect(t.takeException(), isNull);
      expect(find.text('4½'), findsOneWidget);
    });
  }
}
