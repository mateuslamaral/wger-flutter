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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.8 (MOD1–MOD5)

import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/widget/module.dart';
import 'package:wger/lamaral/widget/settings_tile.dart';
import 'package:wger/lamaral/widget/strings.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

import 'helpers.dart';

final _refProvider = Provider<Ref>((ref) => ref);

/// The PT/EN state literals of FreyaTodayStrings (fields with fixed text, not the arrays or templates).
List<String> swiftStateTexts(String block) {
  const fields = [
    'openFreya',
    'noRoutine',
    'ended',
    'pending',
    'rest',
    'noWorkout',
    'refresh',
    'weightOpen',
  ];
  return [
    for (final f in fields) RegExp('$f: "([^"]*)"').firstMatch(block)!.group(1)!,
  ];
}

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);
  tearDown(() => debugFreyaModules = null);

  test('MOD1 start keeps the sync alive with listen (created once)', () {
    fakeAsync((a) {
      final h = WidgetHarness(a, start: false);
      var created = 0;
      h.c.listen(freyaWidgetSyncProvider, (_, s) => created++, fireImmediately: true);
      final ref = h.c.read(_refProvider);
      const WidgetModule().start(ref);
      h.debounce();
      h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
      h.debounce();
      expect(created, 1);
      expect(h.channel.count('write'), greaterThanOrEqualTo(1));
      h.dispose();
    }, initialTime: DateTime.utc(2026, 12, 16, 15));
    expect(
      File('lib/lamaral/widget/module.dart').readAsStringSync(),
      isNot(contains('ref.watch(')),
    );
  }, skip: !FreyaFeatures.widget);

  test('MOD2 janitor clears and swallows MissingPluginException', () async {
    final rec = FakeWidgetChannel();
    final c = ProviderContainer.test(
      overrides: [freyaWidgetChannelProvider.overrideWithValue(rec)],
    );
    await const WidgetModule().janitor(c.read(_refProvider));
    expect(rec.calls, ['clear']);
    final missing = FakeWidgetChannel()..missingPlugin = true;
    final c2 = ProviderContainer.test(
      overrides: [freyaWidgetChannelProvider.overrideWithValue(missing)],
    );
    await expectLater(const WidgetModule().janitor(c2.read(_refProvider)), completes);
    expect(() => missing.clear(), throwsA(isA<MissingPluginException>()));
  });

  testWidgets('MOD3 settingsTiles is the widget tile', (tester) async {
    late List<Widget> tiles;
    await tester.pumpWidget(
      Builder(
        builder: (ctx) {
          tiles = const WidgetModule().settingsTiles(ctx);
          return const SizedBox();
        },
      ),
    );
    expect(tiles.single, isA<FreyaWidgetSettingsTile>());
    expect(const WidgetModule().name, 'widget');
    expect(const WidgetModule().enabled, FreyaFeatures.widget);
  });

  test(
    'MOD4 lockScreenTexts: [] (convention 5); the Swift state texts are mirrored and digit-free',
    () {
      expect(const WidgetModule().lockScreenTexts, isEmpty);
      debugFreyaModules = [const WidgetModule()];
      expect(
        lockScreenPolicy.reminderTextAllowed('Descanso'),
        isFalse,
        reason: 'never widens the allow-list',
      );
      final src = File('tool/lamaral/swift/widget/freya_widget_logic.swift').readAsStringSync();
      final pt = src.substring(src.indexOf('static let pt ='), src.indexOf('static let en ='));
      final en = src.substring(src.indexOf('static let en ='));
      expect(swiftStateTexts(pt), widgetLockScreenTextsPt);
      expect(swiftStateTexts(en), widgetLockScreenTextsEn);
      for (final t in [...widgetLockScreenTextsPt, ...widgetLockScreenTextsEn]) {
        expect(RegExp(r'\d').hasMatch(t), isFalse, reason: t);
      }
    },
  );

  test('MOD5 registered once in modules.dart (unconditional line)', () {
    expect(freyaModules.whereType<WidgetModule>().length, 1);
    expect(
      runningFreyaModules.whereType<WidgetModule>().length,
      FreyaFeatures.widget ? 1 : 0,
    );
    expect(
      RegExp(
        r'^\s*const WidgetModule\(\),$',
        multiLine: true,
      ).allMatches(File('lib/lamaral/modules.dart').readAsStringSync()).length,
      1,
    );
  });

  test('platform default: the real channel name', () {
    expect(freyaWidgetChannelName, 'org.lamaral.freya/widget');
    expect(freyaWidgetKind, 'FreyaToday');
  });
}
