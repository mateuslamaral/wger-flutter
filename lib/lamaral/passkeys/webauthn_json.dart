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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §2, §3

import 'dart:convert';

import 'package:http/http.dart' as http;

/// The only server Freya runs passkey ceremonies for (C5: the Swift side pins the same RP ID).
const String freyaPasskeyServer = 'https://health.lamaral.org';

/// Exact match after dropping one trailing slash: `https://health.lamaral.org` only (no port, path, other scheme
/// or subdomain).
bool freyaPasskeyServerMatches(String serverUrl) {
  var s = serverUrl.trim();
  if (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s == freyaPasskeyServer;
}

/// Where the website's security pages live (S0, `/account/2fa/`).
const String freyaWebMfaPath = '/account/2fa/';

/// allauth headless paths (base `/allauth/app/v1/`).
const String passkeyLoginPath = 'auth/webauthn/login';
const String passkeyAuthenticatePath = 'auth/webauthn/authenticate';
const String passkeyReauthPath = 'auth/webauthn/reauthenticate';
const String passwordReauthPath = 'auth/reauthenticate';
const String mfaReauthPath = 'auth/2fa/reauthenticate';
const String authenticatorsPath = 'account/authenticators';
const String webauthnManagePath = 'account/authenticators/webauthn';
const String headlessConfigPath = 'config';

/// What went wrong, as the UI needs it (D-P10 error mapping).
enum FreyaPasskeyFailure {
  /// The user closed the sheet: silent.
  canceled,
  noCredentials,

  /// Not associated (AASA / entitlement) or the RP ID differs (C5): "indisponível neste aparelho".
  unavailable,
  excluded,
  busy,

  /// 400 from the server: a bad assertion.
  rejected,

  /// 400 from the C1 guard: user verification missing.
  uvRequired,
  rateLimited,
  unverifiedEmail,
  network,

  /// 401 with `is_authenticated: false` after one refresh: the access token is not accepted.
  sessionExpired,
  failed,
}

class FreyaPasskeyException implements Exception {
  const FreyaPasskeyException(this.failure);

  final FreyaPasskeyFailure failure;

  @override
  String toString() => 'FreyaPasskeyException(${failure.name})';
}

/// Native channel error code → failure (plan §3.2).
FreyaPasskeyFailure passkeyFailureFromChannelCode(String code) => switch (code) {
  'CANCELED' => FreyaPasskeyFailure.canceled,
  'NO_CREDENTIALS' => FreyaPasskeyFailure.noCredentials,
  'NOT_ASSOCIATED' || 'RPID_MISMATCH' => FreyaPasskeyFailure.unavailable,
  'EXCLUDED' => FreyaPasskeyFailure.excluded,
  'BUSY' => FreyaPasskeyFailure.busy,
  _ => FreyaPasskeyFailure.failed,
};

Map<String, dynamic>? decodeJsonObject(String body) {
  try {
    final d = json.decode(body);
    return d is Map<String, dynamic> ? d : null;
  } on FormatException {
    return null;
  }
}

/// The error of a non-2xx headless response that is not a token envelope (login/2FA/reauth POSTs).
FreyaPasskeyFailure passkeyFailureFromResponse(http.Response r) {
  if (r.statusCode == 429) {
    return FreyaPasskeyFailure.rateLimited;
  }
  if (r.statusCode == 409) {
    final body = decodeJsonObject(r.body);
    final codes = _errorCodes(body);
    return codes.contains('unverified_email')
        ? FreyaPasskeyFailure.unverifiedEmail
        : FreyaPasskeyFailure.failed;
  }
  if (r.statusCode == 400) {
    return isUvRequiredBody(r.body) ? FreyaPasskeyFailure.uvRequired : FreyaPasskeyFailure.rejected;
  }
  return FreyaPasskeyFailure.failed;
}

List<String> _errorCodes(Map<String, dynamic>? body) => [
  for (final e in (body?['errors'] as List<dynamic>?) ?? const [])
    if (e is Map && e['code'] is String) e['code'] as String,
];

/// The C1 guard's 400: `{"status":400,"errors":[{"code":"incorrect_code","message":"User verification required."}]}`.
bool isUvRequiredBody(String body) {
  final errors = (decodeJsonObject(body)?['errors'] as List<dynamic>?) ?? const [];
  return errors.any(
    (e) =>
        e is Map &&
        e['code'] == 'incorrect_code' &&
        (e['message'] as String? ?? '').toLowerCase().contains('user verification'),
  );
}

/// `data.request_options` (`{publicKey: {...}}`) of a webauthn GET, or null.
Map<String, dynamic>? requestOptionsOf(Map<String, dynamic>? body) =>
    _map((body?['data'] as Map<String, dynamic>?)?['request_options']);

/// `data.creation_options` of the add-passkey GET, or null.
Map<String, dynamic>? creationOptionsOf(Map<String, dynamic>? body) =>
    _map((body?['data'] as Map<String, dynamic>?)?['creation_options']);

Map<String, dynamic>? _map(Object? o) => o is Map ? Map<String, dynamic>.from(o) : null;

/// `meta.session_token` of a headless response, or null.
String? sessionTokenOf(Map<String, dynamic>? body) {
  final t = (body?['meta'] as Map<String, dynamic>?)?['session_token'];
  return t is String && t.isNotEmpty ? t : null;
}

/// A 401 that asks for a fresh reauthentication (`meta.is_authenticated: true` + `data.flows`, plan §2.4): which
/// flows the server offers.
class FreyaReauthFlows {
  const FreyaReauthFlows({required this.password, required this.mfaTypes});

  /// `reauthenticate` (password) is offered.
  final bool password;

  /// `mfa_reauthenticate` types, e.g. ['totp', 'webauthn'].
  final List<String> mfaTypes;

  bool get totp => mfaTypes.contains('totp');

  bool get webauthn => mfaTypes.contains('webauthn');
}

/// Thrown by account calls whose session needs a recent reauthentication.
class FreyaReauthRequired implements Exception {
  const FreyaReauthRequired(this.flows);

  final FreyaReauthFlows flows;
}

/// 401 → [FreyaReauthFlows] when the session is authenticated but stale; null when `is_authenticated` is false
/// (the access token itself was refused).
FreyaReauthFlows? reauthFlowsOf(http.Response r) {
  if (r.statusCode != 401) {
    return null;
  }
  final body = decodeJsonObject(r.body);
  final meta = body?['meta'] as Map<String, dynamic>?;
  if (meta?['is_authenticated'] != true) {
    return null;
  }
  final flows = ((body?['data'] as Map<String, dynamic>?)?['flows'] as List<dynamic>?) ?? const [];
  var password = false;
  final types = <String>[];
  for (final f in flows.whereType<Map<String, dynamic>>()) {
    if (f['id'] == 'reauthenticate') {
      password = true;
    } else if (f['id'] == 'mfa_reauthenticate') {
      types.addAll(((f['types'] as List<dynamic>?) ?? const []).whereType<String>());
    }
  }
  return FreyaReauthFlows(password: password, mfaTypes: types);
}

/// The result of a reauthentication POST (B1: success is a 200 WITHOUT tokens).
enum FreyaReauthOutcome {
  /// 200 + `meta.is_authenticated == true`: retry the original step.
  ok,

  /// 400: wrong password / code / assertion (show the field error).
  wrong,
  rateLimited,

  /// 401 with `is_authenticated: false`: the session itself is gone.
  expired,
  failed,
}

/// Parses a reauthenticate response (critical review B1). Never `HeadlessAuthApi.consumeAuthResponse`: that one
/// expects an access token and would throw on this 200.
FreyaReauthOutcome parseReauthResponse(http.Response r) {
  final body = decodeJsonObject(r.body);
  final meta = body?['meta'] as Map<String, dynamic>?;
  switch (r.statusCode) {
    case 200:
      return meta?['is_authenticated'] == true ? FreyaReauthOutcome.ok : FreyaReauthOutcome.failed;
    case 400:
      return FreyaReauthOutcome.wrong;
    case 429:
      return FreyaReauthOutcome.rateLimited;
    case 401:
      return meta?['is_authenticated'] == true
          ? FreyaReauthOutcome.wrong
          : FreyaReauthOutcome.expired;
    default:
      return FreyaReauthOutcome.failed;
  }
}

/// One authenticator of `GET account/authenticators`.
class FreyaAuthenticator {
  const FreyaAuthenticator({
    required this.type,
    this.id,
    this.name,
    this.createdAt,
    this.lastUsedAt,
    this.unusedCodes,
  });

  factory FreyaAuthenticator.fromJson(Map<String, dynamic> j) => FreyaAuthenticator(
    type: j['type'] as String? ?? '',
    id: j['id'] is int ? j['id'] as int : null,
    name: j['name'] as String?,
    createdAt: _epoch(j['created_at']),
    lastUsedAt: _epoch(j['last_used_at']),
    unusedCodes: j['unused_code_count'] is int ? j['unused_code_count'] as int : null,
  );

  /// 'totp' · 'recovery_codes' · 'webauthn'.
  final String type;
  final int? id;
  final String? name;
  final DateTime? createdAt;
  final DateTime? lastUsedAt;
  final int? unusedCodes;

  bool get isWebauthn => type == 'webauthn';
}

DateTime? _epoch(Object? v) => v is num
    ? DateTime.fromMillisecondsSinceEpoch((v * 1000).round(), isUtc: true).toLocal()
    : null;

/// C5 recovery readiness (plan §3.3 step 1, Mateus Q3).
enum FreyaRecoveryReadiness {
  /// No TOTP and no recovery codes: creation blocked.
  blocked,

  /// No TOTP but recovery codes: warn that 2-step login turns on.
  warnMfaOn,

  /// TOTP present: no warning.
  ready,
}

FreyaRecoveryReadiness recoveryReadiness(List<FreyaAuthenticator> list) {
  if (list.any((a) => a.type == 'totp')) {
    return FreyaRecoveryReadiness.ready;
  }
  final codes = list.where((a) => a.type == 'recovery_codes');
  // An authenticator row with 0 unused codes left is no recovery path.
  if (codes.any((a) => a.unusedCodes == null || a.unusedCodes! > 0)) {
    return FreyaRecoveryReadiness.warnMfaOn;
  }
  return FreyaRecoveryReadiness.blocked;
}
