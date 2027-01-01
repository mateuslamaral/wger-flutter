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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md
// The login: the app's icon and name above upstream's form, on one page that scrolls when it doesn't fit.

import 'package:material_ui/material_ui.dart';
import 'package:wger/features/auth/widgets/auth_card.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/more/freya_more.dart';
import 'package:wger/lamaral/strings.dart';

class FreyaLoginPage extends StatelessWidget {
  const FreyaLoginPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const FreyaAppIcon(size: 104),
                  const SizedBox(height: 12),
                  Semantics(
                    header: true,
                    child: Text(
                      freyaSettingsSectionTitle,
                      style: freyaHeroStyle(context),
                      textScaler: freyaTitleScaler(context),
                    ),
                  ),
                  const SizedBox(height: 28),
                  const AuthCard(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
