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

// Freya passkeys S4: create / list / delete, reauth (B1), recovery readiness (C5) and the sign-out after a delete
// (plan §10.1 D-P7, D-P7b, D-P8, D-P9, D-P11; coordinator decision 2026-12-14 on deletes).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/exceptions/http_exception.dart';
import 'package:wger/core/keys.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/headless_auth_api.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/lamaral/passkeys/passkey_api.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';
import 'package:wger/lamaral/passkeys/passkey_settings_screen.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';

import '../../helpers/fake_auth_environment.dart';
import '../../helpers/fake_auth_notifier.dart';
import '../../helpers/pump_app.dart';
import 'helpers.dart';

const _list = '/allauth/app/v1/account/authenticators';
const _manage = '/allauth/app/v1/account/authenticators/webauthn';
const _pwReauth = '/allauth/app/v1/auth/reauthenticate';

/// The real allauth 65.19.2 reauthenticate success: 200, `is_authenticated: true`, NO tokens (critical review B1).
http.Response reauthOk() => http.Response(
  jsonEncode({
    'status': 200,
    'data': {
      'user': {'id': 7, 'display': 'member', 'has_usable_password': true, 'username': 'member'},
      'methods': [
        {'method': 'password', 'at': 1765750000.0, 'username': 'member'},
        {'method': 'password', 'at': 1765750400.0, 'reauthenticated': true},
      ],
    },
    'meta': {'is_authenticated': true},
  }),
  200,
);

/// A stale session asking for reauthentication (plan §2.4).
http.Response reauthRequired({List<String> mfa = const ['totp']}) => http.Response(
  jsonEncode({
    'status': 401,
    'data': {
      'user': {'id': 7},
      'methods': <Object>[],
      'flows': [
        {'id': 'reauthenticate'},
        {'id': 'mfa_reauthenticate', 'types': mfa},
      ],
    },
    'meta': {'is_authenticated': true},
  }),
  401,
);

http.Response expired401() => http.Response(
  jsonEncode({
    'status': 401,
    'meta': {'is_authenticated': false},
  }),
  401,
);

http.Response authenticators(List<Map<String, Object?>> list) =>
    http.Response(jsonEncode({'status': 200, 'data': list}), 200);

Map<String, Object?> webauthn(int id, {String name = 'Freya · iPhone'}) => {
  'type': 'webauthn',
  'id': id,
  'name': name,
  'created_at': 1765750000,
  'last_used_at': null,
  'is_passwordless': true,
};

const totp = {'type': 'totp', 'created_at': 1765000000, 'last_used_at': null};
const codes = {
  'type': 'recovery_codes',
  'created_at': 1765000000,
  'total_code_count': 10,
  'unused_code_count': 10,
};

http.Response creationOptions() => http.Response(
  jsonEncode({
    'status': 200,
    'data': {
      'creation_options': {
        'publicKey': {
          'rp': {'id': 'health.lamaral.org', 'name': 'wger'},
          'user': {'id': 'Nw', 'name': 'member', 'displayName': 'member'},
          'challenge': 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8',
          'pubKeyCredParams': [
            {'type': 'public-key', 'alg': -7},
          ],
          'authenticatorSelection': {'residentKey': 'required', 'userVerification': 'required'},
        },
      },
    },
  }),
  200,
);

Map<String, Object?> fakeRegistration() => {
  'id': 'bmV3',
  'rawId': 'bmV3',
  'type': 'public-key',
  'authenticatorAttachment': 'platform',
  'response': {
    'clientDataJSON': 'e30',
    'attestationObject': 'AQ',
    'transports': ['hybrid', 'internal'],
  },
  'clientExtensionResults': {
    'credProps': {'rk': true},
  },
};

/// Records the session calls the screen / API make.
class RecordingAuthNotifier extends FakeAuthNotifier {
  RecordingAuthNotifier(super.state);

  int refreshes = 0;
  int logouts = 0;
  int clears = 0;

  @override
  Future<void> refreshAccessToken() async => refreshes++;

  @override
  Future<void> logout() async {
    logouts++;
    state = const AsyncData(AuthState());
  }

  @override
  Future<void> clearSessionOnly() async {
    clears++;
    state = const AsyncData(AuthState(sessionExpired: true));
  }
}

AuthState loggedIn() => AuthState(
  status: AuthStatus.loggedIn,
  serverUrl: ourServer,
  credential: JwtCredential(
    accessToken: makeJwt({'exp': 1900000000, 'sub': '7'}),
    expiresAt: DateTime.now().add(const Duration(hours: 1)),
  ),
);

/// pumpAndSettle never settles while the busy spinner runs (a sheet is open over a busy screen).
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  installFakeAuthEnvironment();

  group('API', () {
    test(
      'D-P7b: the real 200 reauth body (no tokens) is ok for parseReauthResponse; consumeAuthResponse '
      'would throw on it',
      () {
        expect(parseReauthResponse(reauthOk()), FreyaReauthOutcome.ok);
        expect(
          () => HeadlessAuthApi.consumeAuthResponse(reauthOk()),
          throwsA(isA<WgerHttpException>()),
        );
        expect(
          parseReauthResponse(
            http.Response('{"status":400,"errors":[{"code":"incorrect_password"}]}', 400),
          ),
          FreyaReauthOutcome.wrong,
        );
        expect(parseReauthResponse(expired401()), FreyaReauthOutcome.expired);
        expect(parseReauthResponse(http.Response('{}', 429)), FreyaReauthOutcome.rateLimited);
      },
    );

    test(
      'D-P7: a 401 with is_authenticated + flows → FreyaReauthRequired with the offered methods',
      () {
        final f = reauthFlowsOf(reauthRequired(mfa: ['totp', 'webauthn']))!;
        expect(f.password, isTrue);
        expect(f.totp, isTrue);
        expect(f.webauthn, isTrue);
        expect(reauthFlowsOf(expired401()), isNull);
      },
    );

    test(
      'D-P9: a passkey-API 401 (token refused) refreshes ONCE, retries, then fails without a logout',
      () async {
        var refreshes = 0;
        final backend = RecordingBackend((r) => r.url.path == _list ? expired401() : null);
        final api = FreyaPasskeyAccountApi(
          client: backend.client,
          channel: FreyaPasskeyChannel(),
          readCredential: () => loggedIn().credential,
          readServerUrl: () => ourServer,
          refresh: () async => refreshes++,
        );
        await expectLater(
          api.authenticators(),
          throwsA(
            isA<FreyaPasskeyException>().having(
              (e) => e.failure,
              'f',
              FreyaPasskeyFailure.sessionExpired,
            ),
          ),
        );
        expect(refreshes, 1);
        expect(backend.to(_list), hasLength(2));
        expect(
          backend.to(_list).every((r) => r.headers['Authorization']!.startsWith('Bearer ')),
          isTrue,
        );
      },
    );

    test(
      'D-P9: a reauth 401 never refreshes (it is a normal step, not an expired token)',
      () async {
        var refreshes = 0;
        final backend = RecordingBackend((r) => r.url.path == _manage ? reauthRequired() : null);
        final api = FreyaPasskeyAccountApi(
          client: backend.client,
          channel: FreyaPasskeyChannel(),
          readCredential: () => loggedIn().credential,
          readServerUrl: () => ourServer,
          refresh: () async => refreshes++,
        );
        await expectLater(api.creationOptions(), throwsA(isA<FreyaReauthRequired>()));
        expect(refreshes, 0);
        expect(backend.to(_manage).single.url.query, 'passwordless');
      },
    );

    test('another server → no account request', () async {
      final backend = RecordingBackend(null);
      final api = FreyaPasskeyAccountApi(
        client: backend.client,
        channel: FreyaPasskeyChannel(),
        readCredential: () => loggedIn().credential,
        readServerUrl: () => 'https://wger.de',
        refresh: () async {},
      );
      await expectLater(api.authenticators(), throwsA(isA<FreyaPasskeyException>()));
      expect(backend.requests, isEmpty);
    });

    test('D-P11: recovery readiness', () {
      List<FreyaAuthenticator> l(List<Map<String, Object?>> j) => [
        for (final e in j) FreyaAuthenticator.fromJson(e),
      ];
      expect(recoveryReadiness(l([])), FreyaRecoveryReadiness.blocked);
      expect(recoveryReadiness(l([codes])), FreyaRecoveryReadiness.warnMfaOn);
      expect(
        recoveryReadiness(
          l([
            {...codes, 'unused_code_count': 0},
          ]),
        ),
        FreyaRecoveryReadiness.blocked,
      );
      expect(recoveryReadiness(l([totp])), FreyaRecoveryReadiness.ready);
      expect(recoveryReadiness(l([totp, codes, webauthn(1)])), FreyaRecoveryReadiness.ready);
    });
  });

  group('screen', () {
    late RecordingAuthNotifier notifier;
    late RecordingBackend backend;
    late List<MethodCall> channel;

    Future<void> pump(WidgetTester tester, http.Response? Function(http.Request r) route) async {
      notifier = RecordingAuthNotifier(loggedIn());
      backend = RecordingBackend(route);
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const FreyaPasskeySettingsScreen()),
                ),
                child: const Text('OPEN'),
              ),
            ),
          ),
          overrides: [
            authProvider.overrideWith(() => notifier),
            authHttpClientProvider.overrideWithValue(backend.client),
          ],
          locale: const Locale('pt', 'BR'),
          navigatorKey: navigatorKey,
          scaffoldMessengerKey: scaffoldMessengerKey,
        ),
      );
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
    }

    final create = find.byKey(const Key('freyaPasskeyCreate'));

    testWidgets('D-P11: no TOTP and no codes → creation blocked, PT-BR message, nothing requested', (
      tester,
    ) async {
      channel = fakePasskeyChannel();
      await pump(tester, (r) => r.url.path == _list ? authenticators([]) : null);
      expect(
        find.text(
          'Antes de criar uma chave-senha, ative o código de verificação ou guarde seus códigos de '
          'recuperação no site.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<ElevatedButton>(create).onPressed, isNull);
      expect(backend.to(_manage), isEmpty);
    });

    testWidgets('D-P11: codes without TOTP → the 2-step warning; Cancel stops before any request', (
      tester,
    ) async {
      channel = fakePasskeyChannel();
      await pump(tester, (r) => r.url.path == _list ? authenticators([codes]) : null);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('o login com senha passará a pedir uma segunda etapa'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(backend.to(_manage), isEmpty);
    });

    testWidgets(
      'D-P7 + D-P7b: TOTP user, stale session → reauth sheet (password) → 200 without tokens → the '
      'options GET is retried once → created',
      (tester) async {
        channel = fakePasskeyChannel(
          answer: (c) => c.method == 'createCredential' ? fakeRegistration() : null,
        );
        var gets = 0;
        await pump(tester, (r) {
          if (r.url.path == _list) {
            return authenticators([totp, codes]);
          }
          if (r.url.path == _manage && r.method == 'GET') {
            gets++;
            return gets == 1 ? reauthRequired() : creationOptions();
          }
          if (r.url.path == _manage && r.method == 'POST') {
            return http.Response(
              jsonEncode({
                'status': 200,
                'data': webauthn(9),
                'meta': {'recovery_codes_generated': false},
              }),
              200,
            );
          }
          if (r.url.path == _pwReauth) {
            return reauthOk();
          }
          return null;
        });
        await tester.tap(create);
        await _frames(tester);
        // no warning dialog for a TOTP user: straight to the reauth sheet
        final pw = find.byKey(const Key('freyaReauthPassword'));
        expect(pw, findsOneWidget);
        expect(tester.widget<TextField>(pw).autofillHints, [AutofillHints.password]);
        await tester.enterText(pw, 'secret');
        await tester.tap(find.byKey(const Key('freyaReauthConfirm')));
        await tester.pumpAndSettle();

        expect(jsonDecode(backend.to(_pwReauth).single.body), {'password': 'secret'});
        expect(gets, 2);
        final post = backend.to(_manage).singleWhere((r) => r.method == 'POST');
        final body = jsonDecode(post.body) as Map;
        expect(body['name'], 'Freya · iPhone');
        expect(body['credential'], fakeRegistration());
        final cc = channel.singleWhere((c) => c.method == 'createCredential');
        expect(((cc.arguments as Map)['options'] as Map)['publicKey'], isNotNull);
        expect(find.text('Chave-senha criada.'), findsOneWidget);
        expect(notifier.logouts + notifier.clears, 0);
      },
    );

    testWidgets(
      'review fix 6: a reauth at the POST restarts from fresh options and a new ceremony',
      (tester) async {
        channel = fakePasskeyChannel(
          answer: (c) => c.method == 'createCredential' ? fakeRegistration() : null,
        );
        var posts = 0;
        await pump(tester, (r) {
          if (r.url.path == _list) {
            return authenticators([totp]);
          }
          if (r.url.path == _manage && r.method == 'GET') {
            return creationOptions();
          }
          if (r.url.path == _manage && r.method == 'POST') {
            posts++;
            return posts == 1
                ? reauthRequired()
                : http.Response(
                    jsonEncode({
                      'status': 200,
                      'data': webauthn(9),
                      'meta': {'recovery_codes_generated': false},
                    }),
                    200,
                  );
          }
          if (r.url.path == _pwReauth) {
            return reauthOk();
          }
          return null;
        });
        await tester.tap(create);
        await _frames(tester);
        await tester.enterText(find.byKey(const Key('freyaReauthPassword')), 'secret');
        await tester.tap(find.byKey(const Key('freyaReauthConfirm')));
        await tester.pumpAndSettle();
        expect(
          backend.to(_manage).where((r) => r.method == 'GET'),
          hasLength(2),
          reason: 'fresh options',
        );
        expect(
          channel.where((c) => c.method == 'createCredential'),
          hasLength(2),
          reason: 'a new ceremony',
        );
        expect(posts, 2);
        expect(find.text('Chave-senha criada.'), findsOneWidget);
      },
    );

    testWidgets('409 unverified_email → PT-BR message', (tester) async {
      channel = fakePasskeyChannel();
      await pump(tester, (r) {
        if (r.url.path == _list) {
          return authenticators([totp]);
        }
        if (r.url.path == _manage) {
          return http.Response('{"status":409,"errors":[{"code":"unverified_email"}]}', 409);
        }
        return null;
      });
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(
        find.text('Confirme seu e-mail no site antes de criar uma chave-senha.'),
        findsOneWidget,
      );
    });

    testWidgets('RPID_MISMATCH at creation → nothing posted', (tester) async {
      channel = fakePasskeyChannel(
        answer: (c) =>
            c.method == 'createCredential' ? PlatformException(code: 'RPID_MISMATCH') : null,
      );
      await pump(tester, (r) {
        if (r.url.path == _list) {
          return authenticators([totp]);
        }
        if (r.url.path == _manage && r.method == 'GET') {
          return creationOptions();
        }
        return null;
      });
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(backend.to(_manage).where((r) => r.method == 'POST'), isEmpty);
      expect(find.text('Chave-senha indisponível neste aparelho.'), findsOneWidget);
    });

    testWidgets('D-P8: the last key without TOTP warns; every delete says all sessions end', (
      tester,
    ) async {
      channel = fakePasskeyChannel();
      await pump(tester, (r) => r.url.path == _list ? authenticators([codes, webauthn(3)]) : null);
      await tester.drag(find.byKey(const ValueKey('freyaPasskey-3')), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('remover uma chave-senha encerra todas as suas sessões'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Sem chave-senha nem código, você precisará da senha e de um código de recuperação.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(backend.to(_manage), isEmpty);
    });

    testWidgets('D-P8: not the last key (or TOTP present) → no last-key warning', (tester) async {
      channel = fakePasskeyChannel();
      await pump(tester, (r) => r.url.path == _list ? authenticators([totp, webauthn(3)]) : null);
      await tester.drag(find.byKey(const ValueKey('freyaPasskey-3')), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('encerra todas as suas sessões'), findsOneWidget);
      expect(find.textContaining('Sem chave-senha nem código'), findsNothing);
    });

    testWidgets(
      'delete 200 → one clean sign-out to the first route + snackbar; no retry, no error',
      (
        tester,
      ) async {
        channel = fakePasskeyChannel();
        await pump(tester, (r) {
          if (r.url.path == _list) {
            return authenticators([totp, webauthn(3), webauthn(4)]);
          }
          if (r.url.path == _manage && r.method == 'DELETE') {
            return http.Response('{"status":200,"data":{}}', 200);
          }
          return null;
        });
        await tester.drag(find.byKey(const ValueKey('freyaPasskey-3')), const Offset(-600, 0));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('freyaPasskeyConfirm')));
        await tester.pumpAndSettle();

        final del = backend.to(_manage).single;
        expect(del.method, 'DELETE');
        expect(jsonDecode(del.body), {
          'authenticators': [3],
        });
        expect(
          notifier.clears,
          1,
          reason: 'review fix 5: the session ends, local data (unsent work) stays',
        );
        expect(
          notifier.logouts,
          0,
          reason: 'logout() may wipe the local DB when "keep data" is off',
        );
        expect(notifier.refreshes, 0, reason: 'the token is dead: nothing is retried with it');
        expect(
          find.text('OPEN'),
          findsOneWidget,
          reason: 'back on the first route (login after logout)',
        );
        expect(find.text('Chave-senha removida. Entre novamente.'), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        // nothing after the DELETE: no list reload with the dead token
        expect(backend.requests.last.method, 'DELETE');
      },
    );

    testWidgets('delete needing reauth → sheet → retried once → sign-out', (tester) async {
      channel = fakePasskeyChannel();
      var deletes = 0;
      await pump(tester, (r) {
        if (r.url.path == _list) {
          return authenticators([totp, webauthn(3)]);
        }
        if (r.url.path == _manage && r.method == 'DELETE') {
          deletes++;
          return deletes == 1 ? reauthRequired() : http.Response('{"status":200,"data":{}}', 200);
        }
        if (r.url.path == '/allauth/app/v1/auth/2fa/reauthenticate') {
          return reauthOk();
        }
        return null;
      });
      await tester.drag(find.byKey(const ValueKey('freyaPasskey-3')), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('freyaPasskeyConfirm')));
      await _frames(tester);
      await tester.tap(find.text('Usar código de verificação'));
      await _frames(tester);
      final code = find.byKey(const Key('freyaReauthCode'));
      expect(tester.widget<TextField>(code).autofillHints, [AutofillHints.oneTimeCode]);
      await tester.enterText(code, '123456');
      await tester.tap(find.byKey(const Key('freyaReauthConfirm')));
      await _frames(tester);
      expect(deletes, 2);
      expect(notifier.clears, 1);
    });
  });
}
