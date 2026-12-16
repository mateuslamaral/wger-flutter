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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §3.3 (sign-in, 2FA)

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:wger/core/helpers.dart';
import 'package:wger/core/network/api_headers.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/headless_auth_api.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/update_app_screen.dart';
import 'package:wger/core/update_server_screen.dart';
import 'package:wger/core/widgets/server_config_warning_dialog.dart';
import 'package:wger/lamaral/passkeys/passkey_api.dart';
import 'package:wger/lamaral/passkeys/passkey_channel.dart';
import 'package:wger/lamaral/passkeys/strings.dart';
import 'package:wger/lamaral/passkeys/webauthn_json.dart';
import 'package:wger/lamaral/strings.dart';

/// Where the tokens come from (a passkey ceremony + POST), given the app version the gate used.
typedef FreyaObtainCredentials = Future<FreshCredentials> Function(PackageInfo appVersion);

/// `AuthNotifier.completeExternalLogin`, handed in by the patched auth screens (60_passkeys.py P3/P5). It is a
/// feature-private patch of auth_notifier.dart, so this file never names it: lib/lamaral must also compile on the
/// passkeys=off tree.
typedef FreyaCompleteLogin =
    Future<LoginActions> Function(FreyaObtainCredentials obtain, String serverUrl);

/// PT-BR / EN message for a failure; null = silent (the user closed the sheet).
String? passkeyFailureMessage(bool pt, FreyaPasskeyFailure f) => switch (f) {
  FreyaPasskeyFailure.canceled => null,
  FreyaPasskeyFailure.busy => null,
  FreyaPasskeyFailure.noCredentials => passkeyErrorNoCredentials(pt),
  FreyaPasskeyFailure.unavailable => passkeyErrorUnavailable(pt),
  FreyaPasskeyFailure.excluded => passkeyErrorExcluded(pt),
  FreyaPasskeyFailure.rejected => passkeyErrorRejected(pt),
  FreyaPasskeyFailure.uvRequired => passkeyErrorUvRequired(pt),
  FreyaPasskeyFailure.rateLimited => passkeyErrorRateLimited(pt),
  FreyaPasskeyFailure.unverifiedEmail => passkeyErrorUnverifiedEmail(pt),
  FreyaPasskeyFailure.network => passkeyErrorNetwork(pt),
  FreyaPasskeyFailure.sessionExpired => passkeyErrorSessionExpired(pt),
  FreyaPasskeyFailure.failed => passkeyErrorRejected(pt),
};

/// Whether `GET /allauth/app/v1/config` reports passkey login (`data.mfa.passkey_login_enabled`). Any failure → false.
Future<bool> fetchPasskeyLoginEnabled(http.Client client, String serverUrl) async {
  try {
    final r = await client
        .get(makeHeadlessUri(serverUrl, headlessConfigPath), headers: jsonApiHeaders(null))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) {
      return false;
    }
    final data = decodeJsonObject(r.body)?['data'] as Map<String, dynamic>?;
    final mfa = data?['mfa'] as Map<String, dynamic>?;
    return mfa?['passkey_login_enabled'] == true;
  } catch (_) {
    return false;
  }
}

/// D-P4: the device can run passkeys AND the server URL is exactly https://health.lamaral.org (checked first, so
/// no request goes to any other server) AND the server enables passkey login.
final freyaPasskeyLoginEligibleProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  serverUrl,
) async {
  if (!freyaPasskeyServerMatches(serverUrl)) {
    return false;
  }
  final availability = await ref.read(freyaPasskeyChannelProvider).isAvailable();
  if (!availability.available) {
    return false;
  }
  return fetchPasskeyLoginEnabled(ref.read(authHttpClientProvider), freyaPasskeyServer);
});

/// Whether the passkey second factor can be offered here (no config call: the challenge lists `webauthn`).
final freyaPasskeyDeviceEligibleProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  serverUrl,
) async {
  if (!freyaPasskeyServerMatches(serverUrl)) {
    return false;
  }
  return (await ref.read(freyaPasskeyChannelProvider).isAvailable()).available;
});

/// "Entrar com chave-senha" on the login form (patch P3 in auth_card.dart, login mode only). Hidden unless
/// [freyaPasskeyLoginEligibleProvider]. Success = `AuthNotifier.completeExternalLogin` (patched in, handed over as [complete]); main.dart then swaps the
/// home screen as for a password login.
class FreyaPasskeyLoginButton extends ConsumerStatefulWidget {
  const FreyaPasskeyLoginButton({
    super.key,
    required this.serverUrl,
    required this.complete,
    this.busy = false,
  });

  final String serverUrl;
  final FreyaCompleteLogin complete;

  /// The password login is running: the button is disabled meanwhile.
  final bool busy;

  @override
  ConsumerState<FreyaPasskeyLoginButton> createState() => _FreyaPasskeyLoginButtonState();
}

class _FreyaPasskeyLoginButtonState extends ConsumerState<FreyaPasskeyLoginButton> {
  bool _running = false;
  String? _error;

  String get _server {
    final s = widget.serverUrl.trim();
    return s.endsWith('/') ? s.substring(0, s.length - 1) : s;
  }

  Future<void> _signIn() async {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final api = ref.read(freyaPasskeyLoginApiProvider);
      final server = _server;
      final res = await widget.complete(
        (appVersion) => api.login(serverUrl: server, appVersion: appVersion),
        server,
      );
      if (!mounted) {
        return;
      }
      if (res == LoginActions.proceed &&
          (ref.read(authProvider).value?.serverConfigWarning ?? false)) {
        showServerConfigWarning(context);
        ref.read(authProvider.notifier).clearServerConfigWarning();
      }
    } on FreyaPasskeyException catch (e) {
      if (mounted) {
        setState(() => _error = passkeyFailureMessage(pt, e.failure));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = passkeyErrorNetwork(pt));
      }
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligible = ref.watch(freyaPasskeyLoginEligibleProvider(_server)).value ?? false;
    if (!eligible) {
      return const SizedBox.shrink();
    }
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: double.infinity, minHeight: 45),
            child: OutlinedButton.icon(
              key: const Key('freyaPasskeyLoginButton'),
              onPressed: (_running || widget.busy) ? null : _signIn,
              icon: _running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.key),
              label: Text(passkeySignIn(pt)),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('freyaPasskeyLoginError'),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// The body of upstream's MfaChallengeScreen (patch P5): adds "Usar chave-senha" when the challenge offers
/// `webauthn` and passkeys are possible here; otherwise exactly upstream's [form] or [fallback].
class FreyaMfaBody extends ConsumerStatefulWidget {
  const FreyaMfaBody({
    super.key,
    required this.sessionToken,
    required this.serverUrl,
    required this.factors,
    required this.complete,
    required this.form,
    required this.fallback,
  });

  final String sessionToken;
  final String serverUrl;
  final List<String> factors;
  final FreyaCompleteLogin complete;

  /// Upstream's code form (TOTP / recovery code), null when neither is offered.
  final Widget? form;

  /// Upstream's "unsupported factor" message.
  final Widget fallback;

  @override
  ConsumerState<FreyaMfaBody> createState() => _FreyaMfaBodyState();
}

class _FreyaMfaBodyState extends ConsumerState<FreyaMfaBody> {
  bool _running = false;
  String? _error;

  Future<void> _usePasskey() async {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final api = ref.read(freyaPasskeyLoginApiProvider);
      final res = await widget.complete(
        (appVersion) => api.authenticate(
          sessionToken: widget.sessionToken,
          serverUrl: widget.serverUrl,
          appVersion: appVersion,
        ),
        widget.serverUrl,
      );
      if (!mounted) {
        return;
      }
      // Same routing as upstream's _submit.
      if (res == LoginActions.update) {
        final status = ref.read(authProvider).value?.status;
        if (status == AuthStatus.appUpdateRequired) {
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const UpdateAppScreen()),
          );
          return;
        } else if (status == AuthStatus.serverUpdateRequired) {
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const UpdateServerScreen()),
          );
          return;
        }
      }
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on FreyaPasskeyException catch (e) {
      if (mounted) {
        setState(() => _error = passkeyFailureMessage(pt, e.failure));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = passkeyErrorNetwork(pt));
      }
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final offered = widget.factors.contains('webauthn');
    final eligible =
        offered && (ref.watch(freyaPasskeyDeviceEligibleProvider(widget.serverUrl)).value ?? false);
    if (!eligible) {
      return widget.form ?? widget.fallback;
    }
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.form == null) ...[
            Text(passkeyMfaOnlyPrompt(pt), style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 16),
          ],
          ElevatedButton.icon(
            key: const Key('freyaMfaPasskeyButton'),
            onPressed: _running ? null : _usePasskey,
            icon: _running
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.key),
            label: Text(passkeyUseForMfa(pt)),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('freyaMfaPasskeyError'),
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (widget.form != null) ...[
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 16),
            widget.form!,
          ],
        ],
      ),
    );
  }
}
