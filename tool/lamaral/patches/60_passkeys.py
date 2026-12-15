"""60_passkeys: passkeys, login AutoFill and the one-time-code hint (health runbooks/freya-login-passkey-PLAN.md).

Applied only while passkeys=on (G skips an off file; no self-guards here, convention 10).
S2 (plan §4): Runner gets the Associated Domains entitlement `webcredentials:health.lamaral.org`, which lets iOS
offer the site's saved logins in QuickType and lets the app run passkey ceremonies for that RP ID. No `applinks`
(web links keep opening Safari) and no `?mode=developer` (TestFlight builds read Apple's CDN).
S3 (plan §3.3, §3.4): "Entrar com chave-senha" on the login card (P2/P3), the passkey second factor and the
one-time-code AutoFill hint on the MFA screen (P4–P6), AuthNotifier.completeExternalLogin (P7, a public twin of
completeMfa; lib/lamaral never names it, the patched screens hand it in), and the native channel (P8/P9).
Post-asserts (plutil, PlistBuddy, C5/C11 greps) run in tool/lamaral/checks/passkeys.sh on the written tree.
"""
from patchlib import append_file, insert_after, insert_before, replace

RP_ID = 'health.lamaral.org'

# P1 (S2): Associated Domains, webcredentials only
insert_before('ios/Runner/Runner.entitlements',
              '</dict>\n</plist>',
              '\t<!-- lamaral:passkeys:associated-domains -->\n'
              '\t<key>com.apple.developer.associated-domains</key>\n'
              '\t<array>\n'
              f'\t\t<string>webcredentials:{RP_ID}</string>\n'
              '\t</array>\n',
              'lamaral:passkeys:associated-domains', count=1)

# ----- S3: sign-in, second factor, one-time-code AutoFill (plan §3.3, §3.4) --------------------------------------
AUTH_CARD = 'lib/features/auth/widgets/auth_card.dart'
MFA = 'lib/features/auth/screens/mfa_challenge_screen.dart'
NOTIFIER = 'lib/core/network/auth_notifier.dart'
L10N_IMPORT = "import 'package:wger/l10n/generated/app_localizations.dart';\n"
LOGIN_IMPORT = "import 'package:wger/lamaral/passkeys/passkey_login.dart'; // lamaral:passkeys:{}\n"

# P2 + P3: "Entrar com chave-senha" below the web hand-off link, login mode only (hidden unless eligible)
insert_after(AUTH_CARD, L10N_IMPORT, LOGIN_IMPORT.format('card-import'), 'lamaral:passkeys:card-import')
insert_after(AUTH_CARD,
             "                  if (_authMode == AuthMode.login)\n"
             "                    WebHandoffLink(\n"
             "                      onTap: _isLoading ? null : _launchWebHandoff,\n"
             "                    ),\n",
             "                  if (_authMode == AuthMode.login) // lamaral:passkeys:login-button\n"
             "                    FreyaPasskeyLoginButton(\n"
             "                      serverUrl: _serverUrlController.text,\n"
             "                      busy: _isLoading,\n"
             "                      complete: (obtain, server) => ref\n"
             "                          .read(authProvider.notifier)\n"
             "                          .completeExternalLogin(obtain, serverUrl: server),\n"
             "                    ),\n",
             'lamaral:passkeys:login-button')

# P4: the one-time-code hint (1Password / iOS offer the code); none for recovery codes. Keyboard unchanged.
insert_after(MFA,
             "            keyboardType: _isRecoveryMode ? TextInputType.text : TextInputType.number,\n",
             "            autofillHints: _isRecoveryMode ? null : const [AutofillHints.oneTimeCode], "
             "// lamaral:passkeys:otp-hint\n",
             'lamaral:passkeys:otp-hint')
# P5 + P6: the passkey second factor + the AutofillGroup around the code form
insert_after(MFA, L10N_IMPORT, LOGIN_IMPORT.format('mfa-import'), 'lamaral:passkeys:mfa-import')
replace(MFA,
        "          child: _canChallengeLocally\n"
        "              ? _buildChallengeForm(context, i18n)\n"
        "              : _buildUnsupportedFallback(context, i18n),\n",
        "          // lamaral:passkeys:mfa-body passkey as the 2nd factor; AutofillGroup for the one-time code\n"
        "          child: FreyaMfaBody(\n"
        "            sessionToken: widget.sessionToken,\n"
        "            serverUrl: widget.serverUrl,\n"
        "            factors: widget.availableFactors,\n"
        "            complete: (obtain, server) =>\n"
        "                ref.read(authProvider.notifier).completeExternalLogin(obtain, serverUrl: server),\n"
        "            form: _canChallengeLocally\n"
        "                ? AutofillGroup(child: _buildChallengeForm(context, i18n))\n"
        "                : null,\n"
        "            fallback: _buildUnsupportedFallback(context, i18n),\n"
        "          ),\n",
        'lamaral:passkeys:mfa-body')

# P7: AuthNotifier.completeExternalLogin, a public twin of completeMfa (gate → obtain → _completeLogin)
insert_before(NOTIFIER,
              "  /// Checks the server version before authenticating and, when the server is\n",
              "  // lamaral:passkeys:external-login Freya passkeys (lib/lamaral/passkeys)\n"
              "  /// A login whose tokens come from another flow (passkey sign-in, passkey second\n"
              "  /// factor). Same order as [completeMfa]: the server gate, then [obtain], then\n"
              "  /// the shared post-credentials path.\n"
              "  Future<LoginActions> completeExternalLogin(\n"
              "    Future<FreshCredentials> Function(PackageInfo appVersion) obtain, {\n"
              "    required String serverUrl,\n"
              "  }) async {\n"
              "    final appVersion = _currentOrBlank().applicationVersion ?? await PackageInfo.fromPlatform();\n"
              "    final version = await _gateBeforeAuth(serverUrl, appVersion);\n"
              "    if (version.tooOld) {\n"
              "      return LoginActions.update;\n"
              "    }\n"
              "    final creds = await obtain(appVersion);\n"
              "    return _completeLogin(creds, serverUrl, appVersion, serverVersion: version.version);\n"
              "  }\n"
              "\n",
              'lamaral:passkeys:external-login')

# P8 + P9: the native channel (Runner): Foundation-only logic (host-tested) + the AuthenticationServices plugin
append_file('ios/RestActivity/RestActivityPlugin.swift', 'swift/passkeys/freya_passkey_logic.swift',
            'lamaral:passkeys:logic', require_imports={'UIKit'})
append_file('ios/RestActivity/RestActivityPlugin.swift', 'swift/passkeys/freya_passkey_plugin.swift',
            'lamaral:passkeys:plugin', require_imports={'Flutter', 'UIKit'})
