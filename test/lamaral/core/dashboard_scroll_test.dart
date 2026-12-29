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

// Freya (lamaral fork) — hook H11 (tool/lamaral/patches/20_hooks.py): the Dashboard scroll got stuck and bounced
// back (Mateus, build 2026122804). The measurements carousel has a fixed height and each chart card scrolls inside
// it; a card ~100 px taller than its box took every vertical drag that started on it.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../screenshots/screenshots_01_dashboard.dart';

/// A spinner on the Dashboard animates forever, so settle by time instead of pumpAndSettle.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Scrolls to the bottom, then drags back to the top from the middle of the screen in 20 px steps, and returns
/// every step where the list did not follow the finger.
Future<List<String>> scrollDownAndBackUp(WidgetTester tester, double physicalWidth) async {
  tester.view.physicalSize = Size(physicalWidth, 2556);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(createDashboardScreen());
  await settle(tester);

  final list = find.byType(Scrollable).first;
  ScrollPosition pos() => tester.state<ScrollableState>(list).position;
  final stuck = <String>[];

  for (var i = 0; i < 40 && pos().pixels < pos().maxScrollExtent; i++) {
    final before = pos().pixels;
    await tester.dragFrom(tester.getCenter(list), const Offset(0, -300));
    await settle(tester);
    if (pos().pixels == before) {
      stuck.add(
        'down: stuck at ${before.toStringAsFixed(0)} of ${pos().maxScrollExtent.toStringAsFixed(0)} px',
      );
      break;
    }
  }

  final gesture = await tester.startGesture(tester.getCenter(list));
  await gesture.moveBy(const Offset(0, 30)); // past the drag slop
  await tester.pump();
  for (var i = 0; i < 400 && pos().pixels > 0; i++) {
    final before = pos().pixels;
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump(const Duration(milliseconds: 16));
    final moved = before - pos().pixels;
    if (pos().pixels > 0 && (moved - 20).abs() > 0.5) {
      stuck.add(
        'up: at ${before.toStringAsFixed(0)} px the list moved ${moved.toStringAsFixed(1)} px for 20 px',
      );
      if (stuck.length > 5) {
        break;
      }
    }
  }
  await gesture.up();
  await settle(tester);
  return stuck;
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS; // bouncing physics, as on the iPhone
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final width in [1179.0, 1125.0]) {
    testWidgets('the Dashboard follows the finger down and back up (${width ~/ 3} pt wide)', (
      tester,
    ) async {
      expect(await scrollDownAndBackUp(tester, width), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('no card on the Dashboard scrolls inside the list', (tester) async {
    await scrollDownAndBackUp(tester, 1179);
    final inner = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .skip(1)
        .where((s) => s.position.axis == Axis.vertical && s.position.maxScrollExtent > 0.5)
        .map(
          (s) =>
              '${s.widget.runtimeType} overflows by ${s.position.maxScrollExtent.toStringAsFixed(0)} px',
        );
    expect(inner, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });
}
