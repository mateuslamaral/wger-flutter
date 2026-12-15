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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §3.2

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';

/// = Swift FreyaPasskeyPlugin.channelName.
const String freyaPasskeyChannelName = 'org.lamaral.freya/passkey';

typedef FreyaPasskeyAvailability = ({bool available, String model});

/// The Swift side (FreyaPasskeyPlugin). Ceremony errors become [FreyaPasskeyException]; an absent plugin (tests,
/// passkeys=off) means "unavailable".
class FreyaPasskeyChannel {
  FreyaPasskeyChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(freyaPasskeyChannelName);

  final MethodChannel _channel;

  Future<FreyaPasskeyAvailability> isAvailable() async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('isAvailable');
      return (available: r?['available'] == true, model: (r?['model'] as String?) ?? 'iPhone');
    } on MissingPluginException {
      return (available: false, model: '');
    } on PlatformException {
      return (available: false, model: '');
    }
  }

  /// WebAuthn assertion JSON for `request_options` (`{publicKey: …}`). [securityKeys] adds hardware keys (2nd
  /// factor only).
  Future<Map<String, dynamic>> getAssertion(
    Map<String, dynamic> options, {
    bool securityKeys = false,
  }) => _call('getAssertion', {'options': options, 'securityKeys': securityKeys});

  /// WebAuthn registration JSON for `creation_options`.
  Future<Map<String, dynamic>> createCredential(Map<String, dynamic> options) =>
      _call('createCredential', {'options': options});

  Future<Map<String, dynamic>> _call(String method, Map<String, Object?> args) async {
    try {
      final r = await _channel.invokeMapMethod<String, Object?>(method, args);
      if (r == null) {
        throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
      }
      return _deep(r) as Map<String, dynamic>;
    } on MissingPluginException {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.unavailable);
    } on PlatformException catch (e) {
      throw FreyaPasskeyException(passkeyFailureFromChannelCode(e.code));
    }
  }

  /// Platform maps arrive as `Map<Object?, Object?>`; json.encode needs String keys all the way down.
  static Object? _deep(Object? v) {
    if (v is Map) {
      return <String, dynamic>{for (final e in v.entries) e.key.toString(): _deep(e.value)};
    }
    if (v is List) {
      return [for (final e in v) _deep(e)];
    }
    return v;
  }
}

final freyaPasskeyChannelProvider = Provider<FreyaPasskeyChannel>((_) => FreyaPasskeyChannel());
