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

// Freya passkeys S3 on the patched auth screens (plan §10.1 D-P3, D-P4, D-P5, D-P6). These need 60_passkeys.py
// applied (the button / MFA body / one-time-code hint are patched in), so they skip when passkeys=off.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/network/secure_token_storage.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/auth/screens/auth_screen.dart';
import 'package:wger/features/auth/screens/mfa_challenge_screen.dart';
import 'package:wger/lamaral/feature_roster.dart';

import '../../helpers/fake_auth_environment.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import 'helpers.dart';

const _off = !FreyaFeatures.passkeys;
const _loginPath = '/allauth/app/v1/auth/webauthn/login';
const _authPath = '/allauth/app/v1/auth/webauthn/authenticate';
const _configPath = '/allauth/app/v1/config';

http.Response _config({bool enabled = true}) => http.Response(
  jsonEncode({
    'status': 200,
    'data': {
      'mfa': {
        'supported_types': ['totp', 'recovery_codes', 'webauthn'],
        'passkey_login_enabled': enabled,
      },
    },
  }),
  200,
);

http.Response _options() => http.Response(
  jsonEncode({
    'status': 200,
    'data': {'request_options': requestOptions()},
    'meta': {'session_token': 'st-1'},
  }),
  200,
);

void main() {
  installFakeConnectivity();
  installFakeAuthEnvironment();

  late RecordingBackend backend;
  late MemorySecureTokenStorage storage;
  var configEnabled = true;

  setUp(() {
    configEnabled = true;
    storage = MemorySecureTokenStorage();
    backend = RecordingBackend((r) {
      switch (r.url.path) {
        case _configPath:
          return _config(enabled: configEnabled);
        case _loginPath || _authPath:
          return r.method == 'GET' ? _options() : tokenEnvelope();
      }
      return null;
    });
  });

  Future<void> pumpLogin(WidgetTester tester, String server) async {
    await PreferenceHelper.asyncPref.setString(
      PREFS_LAST_SERVER,
      json.encode({'serverUrl': server}),
    );
    await tester.pumpWidget(
      testApp(
        const AuthScreen(),
        overrides: [
          authHttpClientProvider.overrideWithValue(backend.client),
          secureTokenStorageProvider.overrideWithValue(storage),
        ],
        locale: const Locale('pt', 'BR'),
      ),
    );
    await tester.pumpAndSettle();
  }

  final button = find.byKey(const Key('freyaPasskeyLoginButton'));

  group('D-P4 sign-in button visibility', () {
    testWidgets('shown for exactly https://health.lamaral.org (PT-BR label)', (tester) async {
      fakePasskeyChannel();
      await pumpLogin(tester, ourServer);
      expect(button, findsOneWidget);
      expect(find.text('Entrar com chave-senha'), findsOneWidget);
    }, skip: _off);

    for (final server in [
      'https://wger.de',
      'http://health.lamaral.org',
      'https://x.health.lamaral.org',
      'https://health.lamaral.org:8443',
    ]) {
      testWidgets('hidden for $server, and no config request is sent there', (tester) async {
        fakePasskeyChannel();
        await pumpLogin(tester, server);
        expect(button, findsNothing);
        expect(backend.to(_configPath), isEmpty);
      }, skip: _off);
    }

    testWidgets('hidden when the device cannot run passkeys', (tester) async {
      fakePasskeyChannel(available: false);
      await pumpLogin(tester, ourServer);
      expect(button, findsNothing);
    }, skip: _off);

    testWidgets('hidden when the server does not enable passkey login', (tester) async {
      configEnabled = false;
      fakePasskeyChannel();
      await pumpLogin(tester, ourServer);
      expect(button, findsNothing);
    }, skip: _off);
  });

  group('D-P3 sign-in', () {
    testWidgets('login 200 → completeExternalLogin → logged in, refresh token stored', (
      tester,
    ) async {
      fakePasskeyChannel();
      await pumpLogin(tester, ourServer);
      await tester.tap(button);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(AuthScreen)));
      final state = container.read(authProvider).value!;
      expect(state.status, AuthStatus.loggedIn);
      expect(state.serverUrl, ourServer);
      expect(storage.token, 'refresh-1');
      final post = backend.to(_loginPath).singleWhere((r) => r.method == 'POST');
      expect(post.headers['X-Session-Token'], 'st-1');
      final paths = backend.requests.map((r) => r.url.path).toList();
      expect(paths.indexOf('/api/v2/version/'), lessThan(paths.lastIndexOf(_loginPath)));
    }, skip: _off);

    testWidgets('C1 UV refusal → PT-BR message, still logged out', (tester) async {
      fakePasskeyChannel();
      backend = RecordingBackend((r) {
        if (r.url.path == _configPath) {
          return _config();
        }
        if (r.url.path == _loginPath) {
          return r.method == 'GET'
              ? _options()
              : http.Response(
                  jsonEncode({
                    'status': 400,
                    'errors': [
                      {'code': 'incorrect_code', 'message': 'User verification required.'},
                    ],
                  }),
                  400,
                );
        }
        return null;
      });
      await pumpLogin(tester, ourServer);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Confirme com Face ID para entrar com a chave-senha.'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(AuthScreen)));
      expect(container.read(authProvider).value!.status, AuthStatus.loggedOut);
    }, skip: _off);

    testWidgets('cancel in the system sheet → silent', (tester) async {
      fakePasskeyChannel(
        answer: (c) => c.method == 'getAssertion' ? PlatformException(code: 'CANCELED') : null,
      );
      await pumpLogin(tester, ourServer);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('freyaPasskeyLoginError')), findsNothing);
      expect(backend.to(_loginPath).where((r) => r.method == 'POST'), isEmpty);
    }, skip: _off);
  });

  group('D-P5 / D-P6 MFA screen', () {
    Future<void> openMfa(
      WidgetTester tester,
      List<String> factors, {
      String server = ourServer,
    }) async {
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MfaChallengeScreen(
                      sessionToken: 'flow-1',
                      serverUrl: server,
                      availableFactors: factors,
                    ),
                  ),
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
          overrides: [
            authHttpClientProvider.overrideWithValue(backend.client),
            secureTokenStorageProvider.overrideWithValue(storage),
          ],
          locale: const Locale('pt', 'BR'),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
    }

    final mfaButton = find.byKey(const Key('freyaMfaPasskeyButton'));
    final code = find.byKey(const ValueKey('inputMfaCode'));

    testWidgets('webauthn only → passkey button alone; tap → tokens, screen pops', (tester) async {
      fakePasskeyChannel();
      await openMfa(tester, ['webauthn']);
      expect(mfaButton, findsOneWidget);
      expect(code, findsNothing);
      await tester.tap(mfaButton);
      await tester.pumpAndSettle();
      expect(find.text('OPEN'), findsOneWidget);
      final reqs = backend.to(_authPath);
      expect(reqs.map((r) => r.method), ['GET', 'POST']);
      expect(reqs.every((r) => r.headers['X-Session-Token'] == 'flow-1'), isTrue);
      expect(storage.token, 'refresh-1');
    }, skip: _off);

    testWidgets('totp + webauthn → both the passkey button and the code form', (tester) async {
      fakePasskeyChannel();
      await openMfa(tester, ['totp', 'recovery_codes', 'webauthn']);
      expect(mfaButton, findsOneWidget);
      expect(code, findsOneWidget);
    }, skip: _off);

    testWidgets('another server → upstream unchanged (fallback for webauthn-only)', (tester) async {
      fakePasskeyChannel();
      await openMfa(tester, ['webauthn'], server: 'https://wger.de');
      expect(mfaButton, findsNothing);
      expect(code, findsNothing);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    }, skip: _off);

    testWidgets(
      'D-P6: the code field has the oneTimeCode hint inside an AutofillGroup; none for recovery',
      (
        tester,
      ) async {
        fakePasskeyChannel(available: false);
        await openMfa(tester, ['totp', 'recovery_codes']);
        final field = tester.widget<TextField>(
          find.descendant(of: code, matching: find.byType(TextField)),
        );
        expect(field.autofillHints, [AutofillHints.oneTimeCode]);
        expect(field.keyboardType, TextInputType.number);
        expect(find.ancestor(of: code, matching: find.byType(AutofillGroup)), findsOneWidget);
        await tester.tap(find.byKey(const Key('mfaToggleModeButton')));
        await tester.pumpAndSettle();
        final recovery = tester.widget<TextField>(
          find.descendant(of: code, matching: find.byType(TextField)),
        );
        expect(recovery.autofillHints, isNull);
      },
      skip: _off,
    );
  });
}
