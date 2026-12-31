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

// Freya (lamaral fork) — tool/lamaral/watch/PROTOCOL.md §6

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// = Swift FreyaWatchPlugin's channel name.
const String freyaWatchChannelName = 'org.lamaral.freya/watch';

@immutable
class WatchDeviceStatus {
  const WatchDeviceStatus({
    this.supported = false,
    this.paired = false,
    this.installed = false,
    this.reachable = false,
    this.activated = false,
    this.available = true,
  });

  final bool supported;
  final bool paired;
  final bool installed;
  final bool reachable;
  final bool activated;

  /// False when the native side is absent (MissingPluginException).
  final bool available;
}

/// `startWatchApp`'s answer (8 s timeout natively → [unavailable]).
enum WatchStartResult { started, unavailable, notInstalled }

/// Why a v2 link message got no reply (PROTOCOL §8). The caller shows it and resends; nothing is queued.
enum WatchLinkSendError { unreachable, timeout, badReply, failed, unavailable }

/// `sendLink`'s answer: exactly one of [reply] / [error].
@immutable
class WatchLinkSendResult {
  const WatchLinkSendResult.reply(String this.reply) : error = null;

  const WatchLinkSendResult.error(WatchLinkSendError this.error) : reply = null;

  /// The watch's reply (one v2 string, not yet parsed).
  final String? reply;
  final WatchLinkSendError? error;
}

/// Answers one v2 message from the watch with one v2 string, or null for no answer.
typedef WatchLinkHandler = Future<String?> Function(String json);

/// The native bridge (FreyaWatchBridge). Every call maps errors to results; nothing here throws.
class FreyaWatchChannel {
  FreyaWatchChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(freyaWatchChannelName);

  final MethodChannel _channel;
  final _inbox = StreamController<void>.broadcast();
  final _commands = StreamController<void>.broadcast();
  WatchLinkHandler? _link;
  bool _handlerSet = false;

  void _ensureHandler() {
    if (_handlerSet) {
      return;
    }
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'inboxChanged':
          _inbox.add(null);
        case 'commandsChanged':
          _commands.add(null);
        case 'linkMessage':
          final json = call.arguments;
          final handler = _link;
          return json is String && handler != null ? handler(json) : null;
      }
      return null;
    });
  }

  /// Fires on native `inboxChanged` (a file was written). Without an engine native doesn't call; Dart finds the
  /// files on its next start/resume scan.
  Stream<void> get inboxChanged {
    _ensureHandler();
    return _inbox.stream;
  }

  /// PROTOCOL §8: native wrote a queued Together command (`freya_watch/cmd_inbox/`).
  Stream<void> get commandsChanged {
    _ensureHandler();
    return _commands.stream;
  }

  /// PROTOCOL §8: who answers the watch's v2 messages (`status`, Together `cmd`); null = no answer.
  void onLinkMessage(WatchLinkHandler? handler) {
    _ensureHandler();
    _link = handler;
  }

  /// PROTOCOL §8: one v2 message to the watch by `sendMessage`, with its reply (≤ 3 s natively). Never throws.
  Future<WatchLinkSendResult> sendLink(String json) async {
    try {
      final r = await _channel.invokeMethod<String>('sendLink', json);
      return r == null
          ? const WatchLinkSendResult.error(WatchLinkSendError.badReply)
          : WatchLinkSendResult.reply(r);
    } on MissingPluginException {
      return const WatchLinkSendResult.error(WatchLinkSendError.unavailable);
    } on PlatformException catch (e) {
      return WatchLinkSendResult.error(switch (e.code) {
        'UNREACHABLE' => WatchLinkSendError.unreachable,
        'TIMEOUT' => WatchLinkSendError.timeout,
        'BAD_REPLY' => WatchLinkSendError.badReply,
        _ => WatchLinkSendError.failed,
      });
    }
  }

  Future<WatchDeviceStatus> status() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('status');
      bool b(String k) => m?[k] == true;
      return WatchDeviceStatus(
        supported: b('supported'),
        paired: b('paired'),
        installed: b('installed'),
        reachable: b('reachable'),
        activated: b('activated'),
      );
    } on MissingPluginException {
      return const WatchDeviceStatus(available: false);
    } on PlatformException {
      return const WatchDeviceStatus();
    }
  }

  /// The watch's last queue report (PROTOCOL §2), raw; null when there is none or the native side is absent.
  Future<String?> watchQueue() async {
    try {
      return await _channel.invokeMethod<String>('watchQueue');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Whether the watch app follows a workout the phone leads (PROTOCOL §8, `freya_follow`). False on any failure: an
  /// older watch app starts a workout of its own when opened, so the phone must not lead it.
  Future<bool> watchFollows() async {
    try {
      return await _channel.invokeMethod<bool>('watchFollows') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Whether the watch app applies the phone's commands to a workout it leads (step 5, `freya_led`). False on any
  /// failure: the phone then shows the watch's workout read-only, never with buttons the watch would ignore.
  Future<bool> watchLed() async {
    try {
      return await _channel.invokeMethod<bool>('watchLed') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// A copy or a wipe (PROTOCOL §1–§2). False on any failure (logged by the caller, never the JSON).
  Future<bool> updateContext(String json) async {
    try {
      await _channel.invokeMethod<void>('updateContext', json);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// An ack only (PROTOCOL §3), when no export is due.
  Future<bool> transferAck(String json) async {
    try {
      await _channel.invokeMethod<void>('transferAck', json);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// PROTOCOL §8 context backup (Together): the latest `live` and `end` under `freya_live` / `freya_end`, in one
  /// application context with the copy's `freya` (null removes a key). False on any failure.
  Future<bool> updateLinkContext({String? live, String? end}) async {
    try {
      await _channel.invokeMethod<void>('updateLinkContext', {'live': live, 'end': end});
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// PROTOCOL §8: the phone's `end`, queued by `transferUserInfo` under `freya_end` (besides its message and its
  /// context copy). False on any failure.
  Future<bool> transferEnd(String json) async {
    try {
      await _channel.invokeMethod<void>('transferEnd', json);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// The ack of queued commands the phone handled (M5), by `transferUserInfo` under `freya_ack`. False when it
  /// couldn't be queued: the watch then sends them again a day later, and the next drain confirms them.
  Future<bool> transferLinkAck(String json) async {
    try {
      await _channel.invokeMethod<void>('transferLinkAck', json);
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// [led]: gym mode leads the watch (Together); the watch then follows instead of starting its own workout. The
  /// settings tile's start is not led.
  Future<WatchStartResult> startWatchApp({bool led = false}) async {
    try {
      final r = await _channel.invokeMethod<String>('startWatchApp', led ? {'led': true} : null);
      return switch (r) {
        'started' => WatchStartResult.started,
        'notInstalled' => WatchStartResult.notInstalled,
        _ => WatchStartResult.unavailable,
      };
    } on MissingPluginException {
      return WatchStartResult.unavailable;
    } on PlatformException {
      return WatchStartResult.unavailable;
    }
  }

  void dispose() {
    if (_handlerSet) {
      _channel.setMethodCallHandler(null);
    }
    _link = null;
    unawaited(_inbox.close());
    unawaited(_commands.close());
  }
}

final freyaWatchChannelProvider = Provider<FreyaWatchChannel>((ref) {
  final c = FreyaWatchChannel();
  ref.onDispose(c.dispose);
  return c;
});
