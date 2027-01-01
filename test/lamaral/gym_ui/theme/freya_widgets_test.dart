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

  testWidgets('FreyaTopBar: the chip for the time, the status, both or none', (t) async {
    final semantics = t.ensureSemantics();
    const status = ValueKey('freya-top-bar-status');
    Future<void> pump({String? elapsed, IconData? icon}) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FreyaTopBar(
            elapsed: elapsed,
            elapsedLabel: elapsed == null ? null : 'Treino, 12 minutos',
            status: icon,
            statusLabel: icon == null ? null : 'Relógio acompanhando',
            actions: const [],
          ),
        ),
      ),
    );

    await pump(elapsed: '12:00');
    expect(find.text('12:00'), findsOneWidget);
    expect(find.byKey(status), findsNothing);
    expect(find.bySemanticsLabel('Treino, 12 minutos'), findsOneWidget);

    await pump(elapsed: '12:00', icon: Icons.watch);
    expect(find.byKey(status), findsOneWidget);
    expect(find.bySemanticsLabel('Treino, 12 minutos. Relógio acompanhando'), findsOneWidget);

    await pump(icon: Icons.watch);
    expect(find.byKey(status), findsOneWidget, reason: 'the time hidden: the status alone');
    expect(find.byType(Text), findsNothing);
    expect(find.bySemanticsLabel('Relógio acompanhando'), findsOneWidget);

    await pump();
    expect(find.byType(Container), findsNothing, reason: 'no chip');
    semantics.dispose();
  });

  testWidgets('FreyaTopBar: at 200 % on a 320 pt iPhone the chip never touches the first button', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FreyaTopBar(
            elapsed: '1:23:45',
            status: Icons.watch,
            statusLabel: 'Relógio acompanhando',
            actions: [
              FreyaSquareButton(
                key: const ValueKey('menu'),
                icon: Icons.more_horiz,
                tooltip: 'Menu',
                onPressed: () {},
              ),
              FreyaSquareButton(icon: Icons.close, tooltip: 'Fechar', onPressed: () {}),
            ],
          ),
        ),
      ),
    );
    final chip = t.getRect(
      find
          .ancestor(
            of: find.byKey(const ValueKey('freya-top-bar-status')),
            matching: find.byType(Container),
          )
          .first,
    );
    final menu = t.getRect(find.byKey(const ValueKey('menu')));
    expect(menu.left - chip.right, greaterThanOrEqualTo(8));
  });

  testWidgets(
    'FreyaSquareButton without onPressed: disabled for VoiceOver, and a tap does nothing',
    (t) async {
      final semantics = t.ensureSemantics();
      var taps = 0;
      Future<void> pump(VoidCallback? onPressed) => t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: FreyaSquareButton(
                icon: Icons.add_rounded,
                tooltip: 'Mais',
                onPressed: onPressed,
              ),
            ),
          ),
        ),
      );
      await pump(() => taps++);
      expect(
        t.getSemantics(find.byTooltip('Mais')),
        matchesSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          tooltip: 'Mais',
        ),
      );
      await t.tap(find.byTooltip('Mais'));
      expect(taps, 1);
      await pump(null);
      expect(
        t.getSemantics(find.byTooltip('Mais')),
        matchesSemantics(
          isButton: true,
          hasEnabledState: true,
          tooltip: 'Mais',
        ),
      );
      await t.tap(find.byTooltip('Mais'));
      expect(taps, 1);
      semantics.dispose();
    },
  );
}
