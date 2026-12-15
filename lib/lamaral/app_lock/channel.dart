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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const freyaAppLockChannelName = 'org.lamaral.freya/app_lock';

/// Native cover state (Swift FreyaLockCover).
typedef FreyaCoverState = ({bool covered, int seq, bool enabled, Duration? background});

/// Why an authentication did not succeed.
enum FreyaLockAuthResult { ok, canceled, failed, passcodeNotSet, unavailable }

/// Dart side of `org.lamaral.freya/app_lock`. Every call degrades: a missing plugin (feature off natively, tests)
/// reads as "no cover, not available".
class FreyaAppLockChannel {
  FreyaAppLockChannel([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel(freyaAppLockChannelName);

  final MethodChannel _channel;

  /// Native → Dart: `unlocked` after the cover's own "Desbloquear" button authenticated and lowered the cover.
  void setHandler({required void Function() onUnlocked}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'unlocked') {
        onUnlocked();
      }
      return null;
    });
  }

  /// null = available; otherwise the reason (passcodeNotSet / unavailable).
  Future<FreyaLockAuthResult?> canEvaluate() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('canEvaluate');
      if (r?['available'] == true) {
        return null;
      }
      return r?['reason'] == 'PASSCODE_NOT_SET'
          ? FreyaLockAuthResult.passcodeNotSet
          : FreyaLockAuthResult.unavailable;
    } on MissingPluginException {
      return FreyaLockAuthResult.unavailable;
    } on PlatformException {
      return FreyaLockAuthResult.unavailable;
    }
  }

  Future<FreyaLockAuthResult> authenticate(String reason) async {
    try {
      final ok = await _channel.invokeMethod<bool>('authenticate', {'reason': reason});
      return ok == true ? FreyaLockAuthResult.ok : FreyaLockAuthResult.failed;
    } on MissingPluginException {
      return FreyaLockAuthResult.unavailable;
    } on PlatformException catch (e) {
      return switch (e.code) {
        'CANCELED' => FreyaLockAuthResult.canceled,
        'PASSCODE_NOT_SET' => FreyaLockAuthResult.passcodeNotSet,
        'NOT_AVAILABLE' => FreyaLockAuthResult.unavailable,
        _ => FreyaLockAuthResult.failed,
      };
    }
  }

  Future<FreyaCoverState> getState() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('getState');
      final ms = r?['backgroundForMs'];
      return (
        covered: r?['covered'] == true,
        seq: (r?['seq'] as int?) ?? 0,
        enabled: r?['enabled'] == true,
        background: ms is int ? Duration(milliseconds: ms) : null,
      );
    } on MissingPluginException {
      return (covered: false, seq: 0, enabled: false, background: null);
    } on PlatformException {
      return (covered: false, seq: 0, enabled: false, background: null);
    }
  }

  Future<void> raise() => _quiet('setCovered', {'covered': true});

  /// Lower the cover raised as [seq]. [unlocked] = after a successful authenticate; otherwise "no lock due".
  /// False = Swift refused (stale seq, or no authentication since the cover went up).
  Future<bool> lower(int seq, {required bool unlocked}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('setCovered', {
        'covered': false,
        'seq': seq,
        'mode': unlocked ? 'unlocked' : 'notRequired',
      });
      return ok ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) => _quiet('setEnabled', {'enabled': enabled});

  Future<void> _quiet(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // feature off natively / tests
    } on PlatformException {
      // nothing to do
    }
  }
}

final freyaAppLockChannelProvider = Provider<FreyaAppLockChannel>((ref) => FreyaAppLockChannel());
