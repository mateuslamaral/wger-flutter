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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.6 (C1–C3)

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mc = MethodChannel(freyaWidgetChannelName);
  final calls = <MethodCall>[];
  Object? Function(MethodCall c) answer = (_) => null;

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mc, (
      c,
    ) async {
      calls.add(c);
      return answer(c);
    });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(mc, null),
  );

  final ch = FreyaWidgetChannel();

  test('C1 write sends the json arg and maps error codes', () async {
    answer = (_) => null;
    expect(await ch.write('{"v":1}'), FreyaWriteResult.written);
    expect(calls.single.method, 'write');
    expect(calls.single.arguments, {'json': '{"v":1}'});
    for (final (code, r) in [
      ('TOO_LARGE', FreyaWriteResult.tooLarge),
      ('NO_CONTAINER', FreyaWriteResult.noContainer),
      ('PROTECTED_DATA_UNAVAILABLE', FreyaWriteResult.protectedDataUnavailable),
      ('UNSUPPORTED', FreyaWriteResult.unsupported),
      ('WRITE_FAILED', FreyaWriteResult.failed),
    ]) {
      answer = (_) => throw PlatformException(code: code);
      expect(await ch.write('{}'), r, reason: code);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      mc,
      null,
    );
    expect(await ch.write('{}'), FreyaWriteResult.unavailable, reason: 'MissingPluginException');
  });

  test(
    'C2 configurations: kinds, families, showWeight; UNSUPPORTED; other error; missing plugin',
    () async {
      answer = (_) => [
        {'kind': 'FreyaToday', 'family': 'systemSmall', 'showWeight': false},
        {'kind': 'FreyaToday', 'family': 'systemMedium', 'showWeight': true},
        {'kind': 'RestActivity', 'family': 'systemSmall', 'showWeight': true},
        {'kind': 'FreyaToday', 'family': 'systemSmall', 'showWeight': 'yes'},
      ];
      final ok = await ch.configurations() as FreyaWidgetConfigsOk;
      expect(ok.widgets.map((w) => '${w.kind}/${w.family}/${w.showWeight}'), [
        'FreyaToday/systemSmall/false',
        'FreyaToday/systemMedium/true',
        'RestActivity/systemSmall/true',
        'FreyaToday/systemSmall/false',
      ]);
      expect(ok.wantsWeight, isTrue);
      expect(
        const FreyaWidgetConfigsOk([
          FreyaPlacedWidget(kind: 'Other', family: 'systemSmall', showWeight: true),
        ]).wantsWeight,
        isFalse,
        reason: 'only our kind counts',
      );
      answer = (_) => throw PlatformException(code: 'UNSUPPORTED');
      expect(await ch.configurations(), isA<FreyaWidgetConfigsUnsupported>());
      answer = (_) => throw PlatformException(code: 'CONFIG_FAILED');
      final f = await ch.configurations();
      expect((f as FreyaWidgetConfigsFailed).missingPlugin, isFalse);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        mc,
        null,
      );
      expect(((await ch.configurations()) as FreyaWidgetConfigsFailed).missingPlugin, isTrue);
    },
  );

  test('C3 read returns null on an absent file, the text otherwise; clear forwards', () async {
    answer = (_) => null;
    expect(await ch.read(), (definite: true, text: null));
    answer = (_) => '{"v":1}';
    expect(await ch.read(), (definite: true, text: '{"v":1}'));
    answer = (_) => throw PlatformException(code: 'READ_FAILED');
    expect(await ch.read(), (definite: true, text: null));
    answer = (_) => null;
    await ch.clear();
    expect(calls.last.method, 'clear');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      mc,
      null,
    );
    expect(ch.clear(), throwsA(isA<MissingPluginException>()), reason: 'the janitor swallows it');
  });

  test('C3b read while locked (PROTECTED_DATA_UNAVAILABLE) is not a definite "no file"', () async {
    answer = (_) => throw PlatformException(code: 'PROTECTED_DATA_UNAVAILABLE');
    final r = await ch.read();
    expect(r.definite, isFalse);
    expect(r.text, isNull);
  });
}
