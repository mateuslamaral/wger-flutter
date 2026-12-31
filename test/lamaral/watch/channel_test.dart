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

// Freya (lamaral fork) — the native bridge's v2 link methods (PROTOCOL.md §6, §8).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/watch/channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(freyaWatchChannelName);
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  /// Native calling into Dart, as the bridge does.
  Future<Object?> fromNative(String method, [Object? args]) async {
    final c = Completer<Object?>();
    await messenger.handlePlatformMessage(
      freyaWatchChannelName,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (data) => c.complete(data == null ? null : const StandardMethodCodec().decodeEnvelope(data)),
    );
    return c.future;
  }

  test("startWatchApp: gym mode's start is marked led, the settings tile's is not", () async {
    final sent = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add((call.method, call.arguments));
      return 'started';
    });
    final c = FreyaWatchChannel();
    expect(await c.startWatchApp(led: true), WatchStartResult.started);
    expect(await c.startWatchApp(), WatchStartResult.started);
    // Maps come back from the codec as Map<Object?, Object?>: compare the parts.
    expect(sent.map((c) => (c! as (String, Object?)).$1), ['startWatchApp', 'startWatchApp']);
    expect((sent.first! as (String, Object?)).$2, {'led': true});
    expect((sent.last! as (String, Object?)).$2, isNull);
  });

  test(
    'watchFollows: only a watch app that said so; no answer, no plugin or an error read as an older app',
    () async {
      final c = FreyaWatchChannel();
      Object? answer = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'watchFollows');
        final a = answer;
        if (a is Exception) {
          throw a;
        }
        return a;
      });
      expect(await c.watchFollows(), isTrue);
      answer = false;
      expect(await c.watchFollows(), isFalse);
      answer = null;
      expect(await c.watchFollows(), isFalse, reason: 'no freya_follow yet');
      answer = PlatformException(code: 'WC_ERROR');
      expect(await c.watchFollows(), isFalse);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await c.watchFollows(), isFalse, reason: 'no native side');
    },
  );

  test(
    "watchLed (step 5): only a watch app that said it applies the phone's commands; anything else read-only",
    () async {
      final c = FreyaWatchChannel();
      Object? answer = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'watchLed');
        final a = answer;
        if (a is Exception) {
          throw a;
        }
        return a;
      });
      expect(await c.watchLed(), isTrue);
      answer = false;
      expect(await c.watchLed(), isFalse);
      answer = null;
      expect(await c.watchLed(), isFalse, reason: 'no freya_led: a watch app before step 5');
      answer = PlatformException(code: 'WC_ERROR');
      expect(await c.watchLed(), isFalse);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await c.watchLed(), isFalse, reason: 'no native side');
    },
  );

  group('sendLink', () {
    test("returns the watch's reply string", () async {
      final sent = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add((call.method, call.arguments));
        return '{"v":2,"kind":"idle"}';
      });
      final r = await FreyaWatchChannel().sendLink('{"v":2,"kind":"status"}');
      expect(r.reply, '{"v":2,"kind":"idle"}');
      expect(r.error, isNull);
      expect(sent, [('sendLink', '{"v":2,"kind":"status"}')]);
    });

    test('maps each native error code; never throws', () async {
      for (final (code, error) in [
        ('UNREACHABLE', WatchLinkSendError.unreachable),
        ('TIMEOUT', WatchLinkSendError.timeout),
        ('BAD_REPLY', WatchLinkSendError.badReply),
        ('WC_ERROR', WatchLinkSendError.failed),
        ('ANYTHING', WatchLinkSendError.failed),
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => throw PlatformException(code: code),
        );
        final r = await FreyaWatchChannel().sendLink('{}');
        expect((r.reply, r.error), (null, error), reason: code);
      }
      messenger.setMockMethodCallHandler(channel, null);
      expect((await FreyaWatchChannel().sendLink('{}')).error, WatchLinkSendError.unavailable);
    });
  });

  group('from the watch', () {
    test("a link message is answered by Dart's handler; with none, no answer", () async {
      final c = FreyaWatchChannel();
      expect(await fromNative('linkMessage', '{"v":2,"kind":"status"}'), isNull);
      final got = <String>[];
      c.onLinkMessage((json) async {
        got.add(json);
        return '{"v":2,"kind":"idle"}';
      });
      expect(await fromNative('linkMessage', '{"v":2,"kind":"status"}'), '{"v":2,"kind":"idle"}');
      expect(got, ['{"v":2,"kind":"status"}']);
      c.onLinkMessage(null);
      expect(await fromNative('linkMessage', '{"v":2,"kind":"status"}'), isNull);
      c.dispose();
    });

    test('inboxChanged and commandsChanged reach their own streams', () async {
      final c = FreyaWatchChannel();
      var inbox = 0;
      var commands = 0;
      c.inboxChanged.listen((_) => inbox++);
      c.commandsChanged.listen((_) => commands++);
      await fromNative('inboxChanged');
      await fromNative('commandsChanged');
      await fromNative('commandsChanged');
      await Future<void>.delayed(Duration.zero);
      expect((inbox, commands), (1, 2));
      c.dispose();
    });
  });

  group('Together backups (PROTOCOL §8)', () {
    test('the backups and the ack (M5) reach native with their payloads', () async {
      final sent = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent
          ..add(call.method)
          ..add(call.arguments);
        return null;
      });
      final c = FreyaWatchChannel();
      expect(await c.updateLinkContext(live: '{"live"}'), isTrue);
      expect(await c.updateLinkContext(end: '{"end"}'), isTrue);
      expect(await c.transferEnd('{"end"}'), isTrue);
      expect(await c.transferLinkAck('{"ack"}'), isTrue);
      expect(sent, [
        'updateLinkContext',
        {'live': '{"live"}', 'end': null},
        'updateLinkContext',
        {'live': null, 'end': '{"end"}'},
        'transferEnd',
        '{"end"}',
        'transferLinkAck',
        '{"ack"}',
      ]);
    });

    test('false on a native error or without the native side; never throws', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'WC_ERROR'),
      );
      final c = FreyaWatchChannel();
      expect(await c.updateLinkContext(live: 'x'), isFalse);
      expect(await c.transferEnd('x'), isFalse);
      expect(await c.transferLinkAck('x'), isFalse);
      messenger.setMockMethodCallHandler(channel, null);
      expect(await c.updateLinkContext(live: 'x'), isFalse);
      expect(await c.transferEnd('x'), isFalse);
      expect(await c.transferLinkAck('x'), isFalse);
    });
  });
}
