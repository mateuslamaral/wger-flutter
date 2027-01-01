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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/strings.dart';

/// The Freya block of the settings page (hook H6): the running modules' settingsTiles, in roster order, under the
/// header "Freya". Renders nothing while no feature is on.
class FreyaSettingsSection extends StatelessWidget {
  const FreyaSettingsSection({super.key});

  @override
  Widget build(BuildContext context) {
    final tiles = [for (final m in runningFreyaModules) ...m.settingsTiles(context)];
    if (tiles.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Semantics(
            header: true,
            child: Text(
              freyaSettingsSectionTitle,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ),
        ...tiles,
      ],
    );
  }
}
