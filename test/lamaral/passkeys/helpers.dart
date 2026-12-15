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

// Freya passkeys: shared test fakes (health runbooks/freya-login-passkey-PLAN.md §10.1).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:wger/core/network/secure_token_storage.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';

const ourServer = 'https://health.lamaral.org';

String makeJwt(Map<String, dynamic> payload) {
  String enc(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${enc({'alg': 'HS256', 'typ': 'JWT'})}.${enc(payload)}.signature';
}

/// A token envelope as allauth returns it for login / 2FA (tokens under `meta`).
http.Response tokenEnvelope() => http.Response(
  jsonEncode({
    'status': 200,
    'data': {'user': {}},
    'meta': {
      'is_authenticated': true,
      'access_token': makeJwt({'exp': 1900000000, 'sub': '7'}),
      'refresh_token': 'refresh-1',
    },
  }),
  200,
);

/// `{publicKey: …}` request options as allauth 65.19.2 sends them.
Map<String, dynamic> requestOptions() => {
  'publicKey': {
    'challenge': 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8',
    'rpId': 'health.lamaral.org',
    'allowCredentials': <Object>[],
    'userVerification': 'preferred',
  },
};

/// A WebAuthn assertion JSON as the Swift side returns it.
Map<String, Object?> fakeAssertion() => {
  'id': 'Y3JlZA',
  'rawId': 'Y3JlZA',
  'type': 'public-key',
  'authenticatorAttachment': 'platform',
  'response': {
    'clientDataJSON': base64Url
        .encode(utf8.encode('{"type":"webauthn.get","origin":"https://health.lamaral.org"}'))
        .replaceAll('=', ''),
    'authenticatorData': 'YXV0aA',
    'signature': 'c2ln',
    'userHandle': 'dXNlcg',
  },
  'clientExtensionResults': <String, Object?>{},
};

/// Records every request; answers with [route] (path relative to the server, e.g. `/allauth/app/v1/config`),
/// and the gating chain's happy path for anything [route] returns null for.
class RecordingBackend {
  RecordingBackend(this.route);

  final http.Response? Function(http.Request r)? route;
  final List<http.Request> requests = [];

  List<http.Request> to(String path) => requests.where((r) => r.url.path == path).toList();

  late final MockClient client = MockClient((r) async {
    requests.add(r);
    final custom = route?.call(r);
    if (custom != null) {
      return custom;
    }
    switch (r.url.path) {
      case '/api/v2/version/':
        return http.Response('"99.99.99"', 200);
      case '/api/v2/min-app-version/':
        return http.Response('"0.0.1"', 200);
      case '/api/v2/powersync-token':
        return http.Response(
          jsonEncode({'token': 'ps', 'powersync_url': 'https://ps.example/'}),
          200,
        );
      case '/probes/liveness':
        return http.Response('OK', 200);
    }
    return http.Response(jsonEncode({'next': null, 'results': []}), 200);
  });
}

class MemorySecureTokenStorage implements SecureTokenStorage {
  String? token;

  @override
  Future<void> deleteRefreshToken() async => token = null;

  @override
  Future<String?> readRefreshToken() async => token;

  @override
  Future<void> writeRefreshToken(String t) async => token = t;
}

/// Installs a fake `org.lamaral.freya/passkey` handler; returns the recorded calls.
List<MethodCall> fakePasskeyChannel({
  bool available = true,
  Object? Function(MethodCall call)? answer,
}) {
  final calls = <MethodCall>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel(freyaPasskeyChannelName), (call) async {
    calls.add(call);
    if (call.method == 'isAvailable') {
      return {'available': available, 'model': 'iPhone'};
    }
    final a = answer?.call(call);
    if (a is PlatformException) {
      throw a;
    }
    return a ?? fakeAssertion();
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(const MethodChannel(freyaPasskeyChannelName), null),
  );
  return calls;
}
