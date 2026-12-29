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

// Freya (lamaral fork) — hook H9 (tool/lamaral/patches/20_hooks.py), health runbooks/freya-watch-complications-PLAN.md

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/lamaral/modules.dart';

final _logger = Logger('Freya.logout');

/// Asks every running module before an explicit logout, the last of the roster first; the first false cancels it. The
/// watch must come last of those that ask: its yes already wipes, so a later no could not take it back. A module
/// that throws counts as "yes" (a broken feature must never trap the user in an account).
Future<bool> freyaConfirmLogout(BuildContext context, WidgetRef ref) async {
  for (final m in runningFreyaModules.toList().reversed) {
    if (!context.mounted) {
      return false;
    }
    try {
      if (!await m.confirmLogout(context, ref)) {
        return false;
      }
    } catch (e, st) {
      _logger.warning(
        'confirmLogout of ${m.name} failed; logging out anyway',
        e,
        st,
      );
    }
  }
  return context.mounted;
}
