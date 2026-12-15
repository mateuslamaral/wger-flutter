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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §2.5, §3.3

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wger/core/exceptions/http_exception.dart';
import 'package:wger/core/exceptions/mfa_required_exception.dart';
import 'package:wger/core/helpers.dart';
import 'package:wger/core/network/api_headers.dart';
import 'package:wger/core/network/auth_credential.dart';
import 'package:wger/core/network/auth_http_client.dart' show refreshLeeway;
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/headless_auth_api.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';

final _logger = Logger('Freya.passkeys');

/// C11: in debug builds only, the `type` and `origin` of a clientDataJSON (device check D2). Never the challenge,
/// the credential id, a signature or a token; release builds log nothing here.
void debugLogClientData(Map<String, dynamic> credential) {
  if (!kDebugMode) {
    return;
  }
  try {
    final raw = (credential['response'] as Map?)?['clientDataJSON'] as String?;
    if (raw == null) {
      return;
    }
    final cd = json.decode(utf8.decode(base64Url.decode(base64Url.normalize(raw)))) as Map;
    _logger.fine('passkey (debug) clientData type=${cd['type']} origin=${cd['origin']}');
  } catch (_) {
    // debug aid only
  }
}

/// Signing in with a passkey and the passkey second factor. Unauthenticated endpoints; the token envelope of the
/// final POST goes through [HeadlessAuthApi.consumeAuthResponse] like a password login (security A9 token parity).
class FreyaPasskeyLoginApi {
  FreyaPasskeyLoginApi(this._client, this._channel);

  final http.Client _client;
  final FreyaPasskeyChannel _channel;

  /// `GET auth/webauthn/login` → native assertion → `POST auth/webauthn/login` with the GET's X-Session-Token.
  Future<FreshCredentials> login({
    required String serverUrl,
    required PackageInfo appVersion,
  }) async {
    _requireOurServer(serverUrl);
    final get = await _send(
      () => _client.get(
        makeHeadlessUri(serverUrl, passkeyLoginPath),
        headers: jsonApiHeaders(appVersion),
      ),
    );
    if (get.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(get));
    }
    final body = decodeJsonObject(get.body);
    final options = requestOptionsOf(body);
    if (options == null) {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
    }
    final token = sessionTokenOf(body);
    final credential = await _channel.getAssertion(options);
    debugLogClientData(credential);
    final post = await _send(
      () => _client.post(
        makeHeadlessUri(serverUrl, passkeyLoginPath),
        headers: jsonApiHeaders(appVersion, {HEADLESS_SESSION_TOKEN_HEADER: ?token}),
        body: json.encode({'credential': credential}),
      ),
    );
    return _tokens(post);
  }

  /// The second factor after a password: `GET/POST auth/webauthn/authenticate` with the challenge's session token.
  /// Hardware security keys are offered too. C1 does not apply here (password + possession).
  Future<FreshCredentials> authenticate({
    required String sessionToken,
    required String serverUrl,
    required PackageInfo appVersion,
  }) async {
    _requireOurServer(serverUrl);
    final headers = jsonApiHeaders(appVersion, {HEADLESS_SESSION_TOKEN_HEADER: sessionToken});
    final get = await _send(
      () => _client.get(
        makeHeadlessUri(serverUrl, passkeyAuthenticatePath),
        headers: headers,
      ),
    );
    if (get.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(get));
    }
    final options = requestOptionsOf(decodeJsonObject(get.body));
    if (options == null) {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
    }
    final credential = await _channel.getAssertion(options, securityKeys: true);
    debugLogClientData(credential);
    final post = await _send(
      () => _client.post(
        makeHeadlessUri(serverUrl, passkeyAuthenticatePath),
        headers: headers,
        body: json.encode({'credential': credential}),
      ),
    );
    return _tokens(post);
  }

  FreshCredentials _tokens(http.Response r) {
    if (r.statusCode == 400 || r.statusCode == 429 || r.statusCode == 409) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(r));
    }
    try {
      return HeadlessAuthApi.consumeAuthResponse(r);
    } on WgerHttpException {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
    } on MfaRequiredException {
      // A passwordless login never asks for a second factor; anything else is a server we don't understand.
      throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
    }
  }
}

void _requireOurServer(String serverUrl) {
  if (!freyaPasskeyServerMatches(serverUrl)) {
    throw const FreyaPasskeyException(FreyaPasskeyFailure.unavailable);
  }
}

Future<http.Response> _send(Future<http.Response> Function() request) async {
  try {
    return await request();
  } on SocketException {
    throw const FreyaPasskeyException(FreyaPasskeyFailure.network);
  } on http.ClientException {
    throw const FreyaPasskeyException(FreyaPasskeyFailure.network);
  } on HandshakeException {
    throw const FreyaPasskeyException(FreyaPasskeyFailure.network);
  }
}

final freyaPasskeyLoginApiProvider = Provider<FreyaPasskeyLoginApi>(
  (ref) =>
      FreyaPasskeyLoginApi(ref.read(authHttpClientProvider), ref.read(freyaPasskeyChannelProvider)),
);

/// The account endpoints (list / create / delete passkeys, reauthenticate). Plan §2.5 logout trap: these run on
/// the RAW client with an explicit Bearer, never on `AuthHttpClient`, whose second 401 would log the user out:
/// here a 401 usually means "reauthenticate" (`meta.is_authenticated: true`), which is a normal step. A 401 with
/// `is_authenticated: false` refreshes once and retries; if that fails too it surfaces as
/// [FreyaPasskeyFailure.sessionExpired]. This class never calls clearSessionOnly.
class FreyaPasskeyAccountApi {
  FreyaPasskeyAccountApi({
    required http.Client client,
    required FreyaPasskeyChannel channel,
    required JwtCredential? Function() readCredential,
    required String? Function() readServerUrl,
    required Future<void> Function() refresh,
    PackageInfo? appVersion,
  }) : _client = client,
       _channel = channel,
       _readCredential = readCredential,
       _readServerUrl = readServerUrl,
       _refresh = refresh,
       _appVersion = appVersion;

  final http.Client _client;
  final FreyaPasskeyChannel _channel;
  final JwtCredential? Function() _readCredential;
  final String? Function() _readServerUrl;
  final Future<void> Function() _refresh;
  final PackageInfo? _appVersion;

  String get _server {
    final s = _readServerUrl();
    if (s == null || !freyaPasskeyServerMatches(s)) {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.unavailable);
    }
    return s;
  }

  Future<String> _bearer() async {
    var c = _readCredential();
    if (c != null && c.needsRefresh(refreshLeeway)) {
      await _refresh();
      c = _readCredential();
    }
    if (c == null) {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.sessionExpired);
    }
    return c.authHeaderValue;
  }

  /// One authenticated request: explicit Bearer; a 401 that is NOT a reauth request refreshes once and retries.
  Future<http.Response> _authed(String method, String path, {Object? body, String? query}) async {
    Future<http.Response> once() async {
      final uri = makeHeadlessUri(_server, path);
      final req = http.Request(method, query == null ? uri : uri.replace(query: query))
        ..headers.addAll(
          jsonApiHeaders(_appVersion, {HttpHeaders.authorizationHeader: await _bearer()}),
        );
      if (body != null) {
        req.body = json.encode(body);
      }
      return _send(() async => http.Response.fromStream(await _client.send(req)));
    }

    var r = await once();
    if (r.statusCode == 401 && reauthFlowsOf(r) == null) {
      await _refresh();
      r = await once();
      if (r.statusCode == 401 && reauthFlowsOf(r) == null) {
        throw const FreyaPasskeyException(FreyaPasskeyFailure.sessionExpired);
      }
    }
    final flows = reauthFlowsOf(r);
    if (flows != null) {
      throw FreyaReauthRequired(flows);
    }
    return r;
  }

  Future<List<FreyaAuthenticator>> authenticators() async {
    final r = await _authed('GET', authenticatorsPath);
    if (r.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(r));
    }
    final data = decodeJsonObject(r.body)?['data'];
    return [
      for (final e in data is List ? data : const [])
        if (e is Map<String, dynamic>) FreyaAuthenticator.fromJson(e),
    ];
  }

  /// `GET account/authenticators/webauthn?passwordless` → creation options (resident key + UV required server-side).
  /// Throws [FreyaReauthRequired] on a stale session.
  Future<Map<String, dynamic>> creationOptions() async {
    final r = await _authed('GET', webauthnManagePath, query: 'passwordless');
    if (r.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(r));
    }
    final o = creationOptionsOf(decodeJsonObject(r.body));
    if (o == null) {
      throw const FreyaPasskeyException(FreyaPasskeyFailure.failed);
    }
    return o;
  }

  /// Native ceremony for [options]; RPID_MISMATCH and the rest surface as [FreyaPasskeyException] (nothing posted).
  Future<Map<String, dynamic>> createCredential(Map<String, dynamic> options) async {
    final c = await _channel.createCredential(options);
    debugLogClientData(c);
    return c;
  }

  /// `POST account/authenticators/webauthn {name, credential}` → whether recovery codes were generated.
  Future<bool> addPasskey({required String name, required Map<String, dynamic> credential}) async {
    final r = await _authed(
      'POST',
      webauthnManagePath,
      body: {'name': name, 'credential': credential},
    );
    if (r.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(r));
    }
    final meta = decodeJsonObject(r.body)?['meta'] as Map<String, dynamic>?;
    return meta?['recovery_codes_generated'] == true;
  }

  /// `DELETE account/authenticators/webauthn {authenticators: [id]}`. On success the server ends ALL of the user's
  /// sessions (coordinator decision 2026-12-14), this app's included: the caller logs out.
  Future<void> deletePasskey(int id) async {
    final r = await _authed(
      'DELETE',
      webauthnManagePath,
      body: {
        'authenticators': [id],
      },
    );
    if (r.statusCode != 200) {
      throw FreyaPasskeyException(passkeyFailureFromResponse(r));
    }
  }

  // ----- reauthentication (B1: 200 without tokens → parseReauthResponse) -----------------------------------------

  Future<FreyaReauthOutcome> reauthPassword(String password) =>
      _reauth(passwordReauthPath, {'password': password});

  Future<FreyaReauthOutcome> reauthCode(String code) => _reauth(mfaReauthPath, {'code': code});

  /// GET options → native assertion (UV required) → POST. Ceremony errors surface as [FreyaPasskeyException].
  Future<FreyaReauthOutcome> reauthPasskey() async {
    final get = await _rawReauth('GET', passkeyReauthPath);
    if (get.statusCode != 200) {
      return parseReauthResponse(get);
    }
    final options = requestOptionsOf(decodeJsonObject(get.body));
    if (options == null) {
      return FreyaReauthOutcome.failed;
    }
    final credential = await _channel.getAssertion(options);
    debugLogClientData(credential);
    return _reauth(passkeyReauthPath, {'credential': credential});
  }

  Future<FreyaReauthOutcome> _reauth(String path, Map<String, Object?> body) async =>
      parseReauthResponse(await _rawReauth('POST', path, body: body));

  /// Reauth endpoints answer 401 for a wrong secret too, so they skip [_authed]'s refresh-and-retry.
  Future<http.Response> _rawReauth(String method, String path, {Object? body}) async {
    final req = http.Request(method, makeHeadlessUri(_server, path))
      ..headers.addAll(
        jsonApiHeaders(_appVersion, {HttpHeaders.authorizationHeader: await _bearer()}),
      );
    if (body != null) {
      req.body = json.encode(body);
    }
    return _send(() async => http.Response.fromStream(await _client.send(req)));
  }
}

final freyaPasskeyAccountApiProvider = Provider<FreyaPasskeyAccountApi>(
  (ref) => FreyaPasskeyAccountApi(
    client: ref.read(authHttpClientProvider),
    channel: ref.read(freyaPasskeyChannelProvider),
    readCredential: () => ref.read(authProvider).asData?.value.credential,
    readServerUrl: () => ref.read(authProvider).asData?.value.serverUrl,
    refresh: () => ref.read(authProvider.notifier).refreshAccessToken(),
    appVersion: ref.read(authProvider).asData?.value.applicationVersion,
  ),
);
