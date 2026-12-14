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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §8 (P1–P3)

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/widget/settings_tile.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';
import 'package:wger/lamaral/widget/strings.dart';

import '../../helpers/pump_app.dart';
import 'helpers.dart';

const w = FreyaWidgetWeight(value: 82.4, unit: 'kg', date: '2026-12-12');

void main() {
  setUpAll(initTz);

  test('P1 no weight unless some placed widget wants it', () {
    final now = DateTime.utc(2026, 12, 16, 15);
    for (final wants in [false, true]) {
      for (final known in [false, true]) {
        for (final prevWeight in [null, w]) {
          final next = buildFreyaWidgetSnapshot(
            inputs(
              now: now,
              wantsWeight: wants,
              weight: wants && known ? w : null,
              weightKnown: !wants || known,
            ),
          );
          final prev = snap(weight: prevWeight);
          final out = mergeFreyaWidgetSnapshot(prev, next, weightKnown: !wants || known);
          final label = 'wants=$wants known=$known prev=${prevWeight != null}';
          if (!wants) {
            expect(out.weight, isNull, reason: label);
            expect(out.encode(), isNot(contains('"weight":{')), reason: label);
          } else if (known) {
            expect(out.weight, w, reason: label);
          } else {
            expect(out.weight, prevWeight, reason: label);
          }
          expect(
            lockScreenPolicy.showsWeight(FreyaSurface.widgetHomeScreen, widgetWeightOptIn: wants),
            wants,
          );
        }
      }
    }
  });

  test('P2 snapshot leaks no identity', () {
    const server = 'https://health.lamaral.org';
    const token = 'tok-secret-abc';
    final tag = freyaOwnerTag(server, '42');
    final s = buildFreyaWidgetSnapshot(
      inputs(
        now: DateTime.utc(2026, 12, 16, 15),
        owner: tag,
        routines: [planned(12, day(2026, 12, 1), day(2027, 2, 22))],
        exercises: {1: ex(1, pt: 'Supino reto')},
      ),
    );
    final json = s.encode();
    for (final needle in [server, 'health.lamaral.org', 'lamaral', '"42"', 'mateus', token, '@']) {
      expect(json.contains(needle), isFalse, reason: needle);
    }
    expect((jsonDecode(json) as Map)['owner'], matches(RegExp(r'^[0-9a-f]{8}$')));
  });

  testWidgets('P3 sheet carries the not-medical footer and the weight-lingers sentence', (
    tester,
  ) async {
    for (final (locale, pt) in [(const Locale('pt', 'BR'), true), (const Locale('en'), false)]) {
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: FreyaWidgetSheet()),
          container: ProviderContainer.test(),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(widgetSheetNotMedical(pt)), findsOneWidget);
      expect(find.text(widgetSheetPrivacy(pt)), findsOneWidget);
      expect(
        widgetSheetPrivacy(pt),
        contains(
          pt ? 'continua guardado no iPhone até a próxima vez que você abrir a Freya' : 'until',
        ),
      );
    }
  });
}
