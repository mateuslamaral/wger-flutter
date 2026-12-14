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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §10.1 (L1–L5)

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/lamaral.dart';

void main() {
  test('L1 every wger://freya literal in the Swift snippets parses to the expected target', () {
    final src = [
      for (final f in Directory('tool/lamaral/swift/widget').listSync().whereType<File>())
        if (f.path.endsWith('.swift')) f.readAsStringSync(),
    ].join('\n');
    final literals = RegExp(
      r'"(wger://freya/[^"\\]*)',
    ).allMatches(src).map((m) => m.group(1)!).toSet();
    expect(literals, {'wger://freya/week', 'wger://freya/weight', 'wger://freya/routine/'});
    for (final l in literals) {
      final uri = Uri.parse(l == 'wger://freya/routine/' ? '${l}12' : l);
      final t = freyaTargetFromUri(uri);
      switch (l) {
        case 'wger://freya/week':
          expect(t, isA<FreyaWeekTarget>());
        case 'wger://freya/weight':
          expect(t, isA<FreyaWeightTarget>());
        default:
          expect((t! as FreyaRoutineTarget).routineId, 12);
      }
    }
  });

  test('L2 routine with a non-int id is rejected', () {
    for (final p in ['routine/abc', 'routine/-1', 'routine/', 'routine/0', 'routine/1.5']) {
      expect(freyaTargetFromUri(Uri.parse('wger://freya/$p')), isNull, reason: p);
    }
  });

  test(
    "L3 routine goes to G's default handler (unknown id → home, pinned in core/runtime_test)",
    () {
      expect(freyaDefaultRouteHandlers().keys, contains('routine'));
      expect(
        File('test/lamaral/core/runtime_test.dart').readAsStringSync(),
        contains('default routine handler: known → RoutineScreen, unknown → home'),
      );
    },
  );

  test('L4 app-auth untouched', () {
    expect(freyaTargetFromUri(Uri.parse('wger://app-auth#token=x')), isNull);
  });

  test('L5 week falls back to home without reminders', () {
    final h = freyaDefaultRouteHandlers();
    expect(h['week'], same(h['home']));
  });
}
