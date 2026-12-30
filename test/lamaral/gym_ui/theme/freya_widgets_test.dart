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

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

void main() {
  testWidgets('FreyaScrollMore fades its lower edge only while there is more below', (t) async {
    const shot = Key('shot');
    Future<int> alphaAtTheEdge() async {
      final box = t.renderObject<RenderRepaintBoundary>(find.byKey(shot));
      return (await t.runAsync(() async {
        final image = await box.toImage();
        final data = await image.toByteData();
        // The last line, away from the scroll bar
        return data!.getUint8(((image.height - 1) * image.width + 20) * 4 + 3);
      }))!;
    }

    Future<void> pump(double height) async {
      await t.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.square(
              dimension: 200,
              child: RepaintBoundary(
                key: shot,
                child: FreyaScrollMore(
                  child: Container(height: height, color: Colors.red),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await pump(200);
    expect(await alphaAtTheEdge(), 255);
    await pump(400);
    expect(await alphaAtTheEdge(), lessThan(30));
    await t.drag(find.byType(FreyaScrollMore), const Offset(0, -400));
    await t.pumpAndSettle();
    expect(await alphaAtTheEdge(), 255);
  });
}
