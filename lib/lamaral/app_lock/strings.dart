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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2

String _t(bool pt, String ptText, String enText) => pt ? ptText : enText;

String appLockTileTitle(bool pt) => _t(pt, 'Bloquear com Face ID', 'Lock with Face ID');

String appLockTileHelp(bool pt) => _t(
  pt,
  'Esconde a tela do Freya até você usar o Face ID ou o código do iPhone. Não criptografa os dados; a Atividade '
      'ao Vivo e os alertas de descanso continuam na tela bloqueada.',
  'Hides Freya until you use Face ID or the iPhone passcode. It does not encrypt your data; the Live Activity and '
      'rest alerts stay on the Lock Screen.',
);

String appLockNoPasscode(bool pt) => _t(
  pt,
  'Defina um código no iPhone (Ajustes › Face ID e Código) para usar o bloqueio.',
  'Set an iPhone passcode (Settings › Face ID & Passcode) to use the lock.',
);

String appLockUnavailable(bool pt) =>
    _t(pt, 'Bloqueio indisponível neste aparelho.', 'The lock is not available on this device.');

String appLockReason(bool pt) => _t(pt, 'Desbloquear o Freya', 'Unlock Freya');

String appLockToggleReason(bool pt) =>
    _t(pt, 'Confirmar a mudança do bloqueio', 'Confirm the lock change');

String appLockLockedTitle(bool pt) => _t(pt, 'Freya bloqueado', 'Freya is locked');

String appLockUnlockButton(bool pt) => _t(pt, 'Desbloquear', 'Unlock');

String appLockToggleFailed(bool pt) =>
    _t(pt, 'Não foi possível confirmar. Nada mudou.', 'Could not confirm. Nothing changed.');
