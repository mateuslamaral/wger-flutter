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

// Freya passkeys S3: sign-in + second factor (plan §10.1 D-P1, D-P2, D-P3, D-P10, D-P12).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wger/lamaral/passkeys/passkey_api.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';
import 'package:wger/lamaral/passkeys/passkey_login.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';

import '../../helpers/fake_auth_environment.dart';
import 'helpers.dart';

const _loginPath = '/allauth/app/v1/auth/webauthn/login';
const _authPath = '/allauth/app/v1/auth/webauthn/authenticate';

final _appVersion = PackageInfo(appName: 'x', packageName: 'p', version: '1', buildNumber: '1');

http.Response _options({String? sessionToken}) => http.Response(
  jsonEncode({
    'status': 200,
    'data': {'request_options': requestOptions()},
    'meta': {'session_token': ?sessionToken},
  }),
  200,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  installFakeAuthEnvironment();

  group('sign-in API', () {
    test(
      'D-P1/D-P2: GET options → channel gets them unchanged → POST with the GET session token',
      () async {
        final calls = fakePasskeyChannel();
        final backend = RecordingBackend(
          (r) => r.url.path == _loginPath
              ? (r.method == 'GET' ? _options(sessionToken: 'st-login') : tokenEnvelope())
              : null,
        );
        final api = FreyaPasskeyLoginApi(backend.client, FreyaPasskeyChannel());

        final creds = await api.login(serverUrl: ourServer, appVersion: _appVersion);

        expect(creds.refreshToken, 'refresh-1');
        final assertion = calls.singleWhere((c) => c.method == 'getAssertion');
        final args = assertion.arguments as Map;
        expect(args['options'], requestOptions());
        expect(args['securityKeys'], isFalse);
        final post = backend.to(_loginPath).singleWhere((r) => r.method == 'POST');
        expect(post.headers['X-Session-Token'], 'st-login');
        expect(jsonDecode(post.body), {'credential': fakeAssertion()});
        expect(post.headers.containsKey('Authorization'), isFalse);
      },
    );

    test('2FA: GET and POST carry the challenge session token; security keys offered', () async {
      final calls = fakePasskeyChannel();
      final backend = RecordingBackend(
        (r) => r.url.path == _authPath ? (r.method == 'GET' ? _options() : tokenEnvelope()) : null,
      );
      final api = FreyaPasskeyLoginApi(backend.client, FreyaPasskeyChannel());

      await api.authenticate(sessionToken: 'flow-1', serverUrl: ourServer, appVersion: _appVersion);

      final reqs = backend.to(_authPath);
      expect(reqs.map((r) => r.method), ['GET', 'POST']);
      expect(reqs.every((r) => r.headers['X-Session-Token'] == 'flow-1'), isTrue);
      expect(
        (calls.singleWhere((c) => c.method == 'getAssertion').arguments as Map)['securityKeys'],
        isTrue,
      );
    });

    test('D-P12: RPID_MISMATCH from Swift → nothing is posted', () async {
      fakePasskeyChannel(answer: (_) => PlatformException(code: 'RPID_MISMATCH'));
      final backend = RecordingBackend(
        (r) => r.url.path == _loginPath ? _options(sessionToken: 's') : null,
      );
      final api = FreyaPasskeyLoginApi(backend.client, FreyaPasskeyChannel());

      await expectLater(
        api.login(serverUrl: ourServer, appVersion: _appVersion),
        throwsA(
          isA<FreyaPasskeyException>().having(
            (e) => e.failure,
            'failure',
            FreyaPasskeyFailure.unavailable,
          ),
        ),
      );
      expect(backend.requests.where((r) => r.method == 'POST'), isEmpty);
    });

    test('another server: no request at all', () async {
      final calls = fakePasskeyChannel();
      final backend = RecordingBackend(null);
      final api = FreyaPasskeyLoginApi(backend.client, FreyaPasskeyChannel());
      for (final url in [
        'https://wger.de',
        'http://health.lamaral.org',
        'https://x.health.lamaral.org',
        'https://health.lamaral.org:8443',
        'https://health.lamaral.org/sub',
      ]) {
        await expectLater(
          api.login(serverUrl: url, appVersion: _appVersion),
          throwsA(isA<FreyaPasskeyException>()),
        );
      }
      expect(backend.requests, isEmpty);
      expect(calls, isEmpty);
    });

    test(
      'D-P10: 400 with the C1 UV body → uvRequired; plain 400 → rejected; 429 → rateLimited',
      () async {
        fakePasskeyChannel();
        Future<FreyaPasskeyFailure> run(http.Response post) async {
          final backend = RecordingBackend(
            (r) => r.url.path == _loginPath ? (r.method == 'GET' ? _options() : post) : null,
          );
          try {
            await FreyaPasskeyLoginApi(
              backend.client,
              FreyaPasskeyChannel(),
            ).login(serverUrl: ourServer, appVersion: _appVersion);
          } on FreyaPasskeyException catch (e) {
            return e.failure;
          }
          fail('no error');
        }

        final uv = http.Response(
          jsonEncode({
            'status': 400,
            'errors': [
              {'code': 'incorrect_code', 'message': 'User verification required.'},
            ],
          }),
          400,
        );
        final bad = http.Response(
          jsonEncode({
            'status': 400,
            'errors': [
              {'code': 'incorrect_code', 'message': 'Incorrect code.', 'param': 'credential'},
            ],
          }),
          400,
        );
        expect(await run(uv), FreyaPasskeyFailure.uvRequired);
        expect(await run(bad), FreyaPasskeyFailure.rejected);
        expect(await run(http.Response('{"status":429}', 429)), FreyaPasskeyFailure.rateLimited);
        expect(await run(http.Response('<html>', 500)), FreyaPasskeyFailure.failed);
      },
    );

    test('D-P10: messages (PT-BR), cancel is silent', () {
      expect(passkeyFailureMessage(true, FreyaPasskeyFailure.canceled), isNull);
      expect(
        passkeyFailureMessage(true, FreyaPasskeyFailure.rejected),
        'Não foi possível entrar com essa chave-senha.',
      );
      expect(
        passkeyFailureMessage(true, FreyaPasskeyFailure.uvRequired),
        'Confirme com Face ID para entrar com a chave-senha.',
      );
      expect(
        passkeyFailureMessage(true, FreyaPasskeyFailure.rateLimited),
        'Muitas tentativas. Aguarde alguns minutos.',
      );
      expect(
        passkeyFailureMessage(true, FreyaPasskeyFailure.unavailable),
        'Chave-senha indisponível neste aparelho.',
      );
      for (final code in ['NOT_ASSOCIATED', 'RPID_MISMATCH']) {
        expect(passkeyFailureFromChannelCode(code), FreyaPasskeyFailure.unavailable);
      }
      expect(passkeyFailureFromChannelCode('CANCELED'), FreyaPasskeyFailure.canceled);
      expect(passkeyFailureFromChannelCode('weird'), FreyaPasskeyFailure.failed);
    });

    test('a missing plugin (passkeys=off) is "unavailable", never a crash', () async {
      final ch = FreyaPasskeyChannel(channel: const MethodChannel('freya.test/absent'));
      expect((await ch.isAvailable()).available, isFalse);
      await expectLater(
        ch.getAssertion(requestOptions()),
        throwsA(
          isA<FreyaPasskeyException>().having(
            (e) => e.failure,
            'f',
            FreyaPasskeyFailure.unavailable,
          ),
        ),
      );
    });
  });
}
