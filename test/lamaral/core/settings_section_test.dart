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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/lamaral.dart';

import 'helpers.dart';

void main() {
  tearDown(() => debugFreyaModules = null);

  testWidgets('renders nothing with all features off', (tester) async {
    debugFreyaModules = [
      RecordingModule('reminders', enabled: false, tiles: const [Text('r')]),
    ];
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FreyaSettingsSection())));
    expect(
      find.descendant(of: find.byType(FreyaSettingsSection), matching: find.byType(SizedBox)),
      findsOneWidget,
    );
    expect(find.text('Freya'), findsNothing);
    expect(find.text('Lembretes'), findsNothing);
  });

  testWidgets("renders running modules' tiles in order", (tester) async {
    debugFreyaModules = [
      RecordingModule('a', tiles: const [Text('a')]),
      RecordingModule('b', enabled: false, tiles: const [Text('b')]),
      RecordingModule('c', tiles: const [Text('c')]),
    ];
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FreyaSettingsSection())));
    expect(find.text('Freya'), findsOneWidget);
    expect(find.text('b'), findsNothing);
    final ys = ['Freya', 'a', 'c'].map((t) => tester.getTopLeft(find.text(t)).dy).toList();
    expect(ys, orderedEquals([...ys]..sort()));
  });
}
