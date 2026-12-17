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

/// The native bridge (FreyaWatchBridge). Every call maps errors to results; nothing here throws.
class FreyaWatchChannel {
  FreyaWatchChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(freyaWatchChannelName);

  final MethodChannel _channel;
  final _inbox = StreamController<void>.broadcast();
  bool _handlerSet = false;

  /// Fires on native `inboxChanged` (a file was written). Without an engine native doesn't call; Dart finds the
  /// files on its next start/resume scan.
  Stream<void> get inboxChanged {
    if (!_handlerSet) {
      _handlerSet = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'inboxChanged') {
          _inbox.add(null);
        }
        return null;
      });
    }
    return _inbox.stream;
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

  Future<WatchStartResult> startWatchApp() async {
    try {
      final r = await _channel.invokeMethod<String>('startWatchApp');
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
    unawaited(_inbox.close());
  }
}

final freyaWatchChannelProvider = Provider<FreyaWatchChannel>((ref) {
  final c = FreyaWatchChannel();
  ref.onDispose(c.dispose);
  return c;
});
