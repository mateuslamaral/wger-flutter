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
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/lamaral/gym_ui/freya_stepper_tile.dart';

import '../../helpers/pump_app.dart';
import 'finders.dart';

void main() {
  late List<num> changes;

  setUp(() => changes = []);

  Future<void> pump(
    WidgetTester t, {
    num? value = 8,
    num step = 1,
    bool enabled = true,
    Locale? locale,
  }) => pumpApp(
    t,
    Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: FreyaStepperTile(
          label: 'Repetições',
          short: 'Reps',
          value: value,
          onChanged: changes.add,
          step: step,
          unitForSpeech: 'repetições',
          enabled: enabled,
        ),
      ),
    ),
    locale: locale ?? const Locale('pt', 'BR'),
  );

  testWidgets('the number opens the keypad; OK sets it, and the keypad closes cleanly', (t) async {
    await pump(t);
    await t.tap(spoken(RegExp('^Repetições: 8 .*Toque para digitar')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('freya-keypad-field')), '12');
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(changes, [12]);
    // The keypad's text controller lives until its closing animation is over
    expect(t.takeException(), isNull);
  });

  testWidgets('a number out of range is said in the keypad and not taken', (t) async {
    await pump(t);
    await t.tap(spoken(RegExp('Toque para digitar')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('freya-keypad-field')), '12000');
    await t.tap(find.text('OK'));
    await t.pump();
    expect(find.textContaining('Use um número de 0 a'), findsOneWidget);
    // Cancel, the keypad's first action
    await t.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton)).first,
    );
    await t.pumpAndSettle();
    expect(changes, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('− and + by the step, never below 0 or above the log maximum', (t) async {
    await pump(t, value: 1, step: 2.5);
    await t.tap(spoken('Diminuir Repetições'));
    await t.tap(spoken('Aumentar Repetições'));
    await pump(t, value: Log.MAX_VALUE);
    await t.tap(spoken('Aumentar Repetições'));
    expect(changes, [0, 3.5, Log.MAX_VALUE]);
  });

  testWidgets('no number: − does nothing, + starts from 0', (t) async {
    await pump(t, value: null, step: 2.5);
    await t.tap(spoken('Diminuir Repetições'));
    await t.tap(spoken('Aumentar Repetições'));
    expect(changes, [2.5]);
  });

  testWidgets('disabled: shown, no keypad, no − or +', (t) async {
    await pump(t, enabled: false);
    await t.tap(spoken(RegExp('Toque para digitar')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('freya-keypad-field')), findsNothing);
    await t.tap(spoken('Diminuir Repetições'));
    await t.tap(spoken('Aumentar Repetições'));
    expect(changes, isEmpty);
  });
}
