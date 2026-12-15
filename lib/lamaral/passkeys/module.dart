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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md

import 'package:flutter/widgets.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/passkeys/passkey_settings_screen.dart';

/// Passkeys (sign-in, second factor, create/list/delete) and login AutoFill (health
/// runbooks/freya-login-passkey-PLAN.md). The sign-in button and the 2FA option live in the patched auth screens
/// (60_passkeys.py); the native side is FreyaPasskeyPlugin (`org.lamaral.freya/passkey`).
class PasskeysModule extends FreyaFeatureModule {
  const PasskeysModule();

  @override
  String get name => 'passkeys';

  @override
  bool get enabled => FreyaFeatures.passkeys;

  /// "Chaves-senha": list, create on this iPhone, delete (plan §3.3 S4).
  @override
  List<Widget> settingsTiles(BuildContext context) => const [FreyaPasskeyTile()];

  // start / janitor: nothing to keep alive or clean (keys live in the OS password manager and on the server).
  // lockScreenTexts: none.
}
