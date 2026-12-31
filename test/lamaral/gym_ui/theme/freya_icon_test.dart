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

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';

void main() {
  test("every icon of Freya's screens has Apple's drawing, or was kept on purpose", () {
    final names = RegExp(r'(?<!Cupertino)Icons\.(\w+)');
    final icons = File('lib/lamaral/gym_ui/theme/freya_icon.dart').readAsStringSync();
    final decided = names.allMatches(icons).map((m) => m[1]).toSet();
    final used = {
      for (final f in Directory('lib/lamaral/gym_ui').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.endsWith('freya_icon.dart'))
          for (final m in names.allMatches(f.readAsStringSync())) m[1],
    };
    expect(used, contains('add_rounded'));
    expect(used.difference(decided), isEmpty);
  });

  test('all of them are drawn by FreyaIcon, so they grow with the text', () {
    for (final f in Directory('lib/lamaral/gym_ui').listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.dart') && !f.path.endsWith('freya_icon.dart')) {
        expect(RegExp(r'\bIcon\(').hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
      }
    }
  });

  test('an icon is decided once', () {
    final apple = freyaAppleIcons.keys.toSet();
    expect(apple.intersection(freyaKeptIcons), isEmpty);
    expect(apple.intersection(freyaDrawnIcons), isEmpty);
    expect(freyaKeptIcons.intersection(freyaDrawnIcons), isEmpty);
  });

  for (final (name, icon) in [
    ('drawn by Apple', Icons.add_rounded),
    ("Material's", Icons.history_rounded),
  ]) {
    testWidgets('it grows with the text, up to its limit: $name', (tester) async {
      Future<double> side(double scale, {double max = 2}) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Center(child: FreyaIcon(icon, size: 20, max: max)),
            ),
          ),
        );
        return tester.getSize(find.byType(FreyaIcon)).width;
      }

      expect(await side(0.8), 20);
      expect(await side(1), 20);
      expect(await side(1.5), 30);
      expect(await side(3), 40);
      expect(await side(3, max: 1.3), 26);
    });
  }

  testWidgets("upstream's tests find it by Material's icon, once, and its colour is kept", (
    tester,
  ) async {
    for (final icon in [Icons.chevron_right, Icons.history_rounded]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: FreyaIcon(icon, color: Colors.green)),
        ),
      );
      expect(find.byIcon(icon), findsOneWidget);
      final drawn = tester.widget<RichText>(
        find.descendant(of: find.byType(FreyaIcon), matching: find.byType(RichText)),
      );
      expect(drawn.text.style!.color, Colors.green);
    }
  });

  testWidgets('VoiceOver says its name once, whoever drew it', (tester) async {
    final semantics = tester.ensureSemantics();
    for (final icon in [Icons.add_rounded, Icons.history_rounded, Icons.fitness_center_rounded]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(child: FreyaIcon(icon, semanticLabel: 'Nome')),
        ),
      );
      expect(find.bySemanticsLabel('Nome'), findsOneWidget, reason: '$icon');
    }
    semantics.dispose();
  });
}
