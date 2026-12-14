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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.7 (T1–T3)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/widget/settings_tile.dart';
import 'package:wger/lamaral/widget/strings.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

import '../../helpers/pump_app.dart';

class _RecordingSync implements FreyaWidgetSync {
  final refreshes = <bool>[];

  @override
  Future<void> refreshNow({bool rehydrate = true}) async => refreshes.add(rehydrate);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('T1 status subtitles: 0 / 2 / unavailable / needs iOS 17', () {
    expect(
      freyaWidgetTileSubtitle(true, const FreyaWidgetStatus(), ios: true),
      widgetTileCount(true, 0, 0),
    );
    expect(widgetTileCount(true, 0, 0), widgetTileNone(true));
    expect(
      freyaWidgetTileSubtitle(
        true,
        const FreyaWidgetStatus(placedSmall: 1, placedMedium: 1, weightOn: 1),
        ios: true,
      ),
      widgetTileCount(true, 2, 1),
    );
    expect(
      freyaWidgetTileSubtitle(true, const FreyaWidgetStatus(available: false), ios: true),
      widgetTileUnavailable(true),
    );
    expect(
      freyaWidgetTileSubtitle(false, const FreyaWidgetStatus(), ios: false),
      widgetTileUnavailable(false),
    );
    expect(
      freyaWidgetTileSubtitle(true, const FreyaWidgetStatus(supported: false), ios: true),
      widgetTileNeedsIos17(true),
    );
  });

  testWidgets('T2 "Atualizar widget agora" calls refreshNow(rehydrate: true)', (tester) async {
    final rec = _RecordingSync();
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: FreyaWidgetSheet()),
        container: ProviderContainer.test(
          overrides: [freyaWidgetSyncProvider.overrideWithValue(rec)],
        ),
        locale: const Locale('pt', 'BR'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('freya-widget-refresh')));
    await tester.pump();
    expect(rec.refreshes, [true]);
    expect(find.text(widgetSheetRefresh(true)), findsOneWidget);
  });

  testWidgets('T2b the tile opens the sheet', (tester) async {
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: FreyaWidgetSettingsTile()),
        container: ProviderContainer.test(),
        locale: const Locale('pt', 'BR'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(widgetTileTitle(true)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('freya-widget-tile')));
    await tester.pumpAndSettle();
    expect(find.byType(FreyaWidgetSheet), findsOneWidget);
  });

  // T3 (F2 switch only when kFreyaWidgetWeightViaAppSetting): not built — F2 is the fallback for a failed spike S2
  // and S2 is not failed (implementation log, deviation list). Nothing to test.
}
