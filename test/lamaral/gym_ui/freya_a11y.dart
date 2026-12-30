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

// What every Freya screen owes a finger and VoiceOver.

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Everything on screen that can be tapped is at least 44 × 44 pt and has a name.
Future<void> expectTouchable(WidgetTester t, {String? reason}) async {
  final semantics = t.ensureSemantics();
  await t.pump();
  await expectLater(t, meetsGuideline(iOSTapTargetGuideline), reason: reason);
  await expectLater(t, meetsGuideline(labeledTapTargetGuideline), reason: reason);
  semantics.dispose();
}

/// The names of all that can be tapped, as VoiceOver says them.
List<String> tappableNames(WidgetTester t) {
  final names = <String>[];
  void walk(SemanticsNode node) {
    final data = node.getSemanticsData();
    if (data.hasAction(SemanticsAction.tap)) {
      names.add([data.label, data.tooltip].where((s) => s.isNotEmpty).join(' '));
    }
    node.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return names;
}
