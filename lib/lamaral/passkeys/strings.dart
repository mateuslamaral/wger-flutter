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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §3, §6

// The passkey feature's texts (convention 5: top-level functions, no classes; PT rule = freyaIsPt, passed in as
// `pt`). Apple's PT-BR term is "chave-senha".

String _t(bool pt, String ptText, String enText) => pt ? ptText : enText;

// ----- sign-in (S3) ---------------------------------------------------------------------------------------------

String passkeySignIn(bool pt) => _t(pt, 'Entrar com chave-senha', 'Sign in with a passkey');

String passkeyUseForMfa(bool pt) => _t(pt, 'Usar chave-senha', 'Use a passkey');

String passkeyMfaOnlyPrompt(bool pt) => _t(
  pt,
  'Confirme o login com a sua chave-senha.',
  'Confirm the sign-in with your passkey.',
);

// ----- errors ----------------------------------------------------------------------------------------------------

String passkeyErrorRejected(bool pt) =>
    _t(pt, 'Não foi possível entrar com essa chave-senha.', 'Could not sign in with that passkey.');

/// The server's C1 guard refused an assertion without user verification.
String passkeyErrorUvRequired(bool pt) => _t(
  pt,
  'Confirme com Face ID para entrar com a chave-senha.',
  'Confirm with Face ID to sign in with the passkey.',
);

String passkeyErrorRateLimited(bool pt) =>
    _t(pt, 'Muitas tentativas. Aguarde alguns minutos.', 'Too many attempts. Wait a few minutes.');

String passkeyErrorUnavailable(bool pt) => _t(
  pt,
  'Chave-senha indisponível neste aparelho.',
  'Passkeys are not available on this device.',
);

String passkeyErrorNoCredentials(bool pt) => _t(
  pt,
  'Nenhuma chave-senha encontrada para este site.',
  'No passkey found for this site.',
);

String passkeyErrorExcluded(bool pt) => _t(
  pt,
  'Este iPhone já tem uma chave-senha para a sua conta.',
  'This iPhone already has a passkey for your account.',
);

String passkeyErrorNetwork(bool pt) =>
    _t(pt, 'Sem conexão com o servidor. Tente de novo.', 'Could not reach the server. Try again.');

String passkeyErrorSessionExpired(bool pt) => _t(
  pt,
  'Sua sessão expirou. Saia e entre de novo.',
  'Your session expired. Log out and sign in again.',
);

String passkeyErrorUnverifiedEmail(bool pt) => _t(
  pt,
  'Confirme seu e-mail no site antes de criar uma chave-senha.',
  'Confirm your email on the website before creating a passkey.',
);

String passkeyErrorGeneric(bool pt) =>
    _t(pt, 'Algo deu errado. Tente de novo.', 'Something went wrong. Try again.');

String passkeyErrorReauthFailed(bool pt) =>
    _t(pt, 'Não foi possível confirmar. Tente de novo.', 'Could not confirm. Try again.');

// ----- settings / manage (S4) -------------------------------------------------------------------------------------

String passkeyTileTitle(bool pt) => _t(pt, 'Chaves-senha', 'Passkeys');

String passkeyTileSubtitle(bool pt) =>
    _t(pt, 'Entrar sem senha, com Face ID', 'Sign in without a password, with Face ID');

String passkeyScreenTitle(bool pt) => passkeyTileTitle(pt);

String passkeyCreateButton(bool pt) =>
    _t(pt, 'Criar chave-senha neste iPhone', 'Create a passkey on this iPhone');

String passkeyListEmpty(bool pt) => _t(pt, 'Nenhuma chave-senha ainda.', 'No passkeys yet.');

String passkeyUnavailableServer(bool pt) => _t(
  pt,
  'Chaves-senha só funcionam com o servidor health.lamaral.org.',
  'Passkeys only work with the health.lamaral.org server.',
);

/// C5: no TOTP and no recovery codes → creation blocked.
String passkeyBlockedNoRecovery(bool pt) => _t(
  pt,
  'Antes de criar uma chave-senha, ative o código de verificação ou guarde seus códigos de recuperação no site.',
  'Before creating a passkey, turn on the verification code or save your recovery codes on the website.',
);

String passkeyOpenSecurityPage(bool pt) => _t(pt, 'Abrir no site', 'Open the website');

/// C5: no TOTP, but recovery codes → creating a passkey turns on 2-step login.
String passkeyMfaOnWarning(bool pt) => _t(
  pt,
  'Ao criar a chave-senha, o login com senha passará a pedir uma segunda etapa (esta chave-senha ou um código de '
      'recuperação). Guarde seus códigos de recuperação.',
  'Once the passkey exists, signing in with the password will ask for a second step (this passkey or a recovery '
      'code). Keep your recovery codes safe.',
);

String passkeyContinue(bool pt) => _t(pt, 'Continuar', 'Continue');

String passkeyCancel(bool pt) => _t(pt, 'Cancelar', 'Cancel');

String passkeyCreated(bool pt) => _t(pt, 'Chave-senha criada.', 'Passkey created.');

String passkeyRecoveryCodesGenerated(bool pt) => _t(
  pt,
  'Geramos códigos de recuperação. Veja e guarde-os no site (Conta › Segurança).',
  'Recovery codes were generated. View and save them on the website (Account › Security).',
);

/// The key's name on the server: "Freya · iPhone". Never the device's personal name.
String passkeyKeyName(String model) => 'Freya · ${model.isEmpty ? 'iPhone' : model}';

String passkeyCreatedOn(bool pt, String date) => _t(pt, 'Criada em $date', 'Created $date');

String passkeyLastUsed(bool pt, String? date) => date == null
    ? _t(pt, 'Nunca usada', 'Never used')
    : _t(pt, 'Último uso: $date', 'Last used: $date');

String passkeyDeleteTitle(bool pt) => _t(pt, 'Remover chave-senha?', 'Remove the passkey?');

/// Coordinator decision 2026-12-14 (S1a): deleting any WebAuthn key ends all of the user's sessions.
String passkeyDeleteEndsSessions(bool pt) => _t(
  pt,
  'Por segurança, remover uma chave-senha encerra todas as suas sessões (app, site e IA conectada). Você vai '
      'precisar entrar de novo.',
  'For security, removing a passkey ends all your sessions (app, website and connected AI). You will need to '
      'sign in again.',
);

/// The last WebAuthn key of a member without TOTP (plan §3.3 step 4; C2 revocation).
String passkeyDeleteLastWarning(bool pt) => _t(
  pt,
  'Sem chave-senha nem código, você precisará da senha e de um código de recuperação. Se você usa a IA, o acesso '
      'dela será desligado.',
  'Without a passkey or a code you will need the password and a recovery code. If you use the AI, its access '
      'will be turned off.',
);

String passkeyDelete(bool pt) => _t(pt, 'Remover', 'Remove');

String passkeyDeletedSignInAgain(bool pt) =>
    _t(pt, 'Chave-senha removida. Entre novamente.', 'Passkey removed. Sign in again.');

// ----- reauthentication sheet -------------------------------------------------------------------------------------

String reauthTitle(bool pt) => _t(pt, 'Confirme que é você', 'Confirm it is you');

String reauthPasswordLabel(bool pt) => _t(pt, 'Senha', 'Password');

String reauthCodeLabel(bool pt) => _t(pt, 'Código de verificação', 'Verification code');

String reauthConfirm(bool pt) => _t(pt, 'Confirmar', 'Confirm');

String reauthUseCode(bool pt) => _t(pt, 'Usar código de verificação', 'Use a verification code');

String reauthUsePassword(bool pt) => _t(pt, 'Usar senha', 'Use the password');

String reauthUsePasskey(bool pt) => _t(pt, 'Usar chave-senha', 'Use a passkey');

String reauthWrong(bool pt) =>
    _t(pt, 'Não confere. Tente de novo.', 'That did not match. Try again.');
