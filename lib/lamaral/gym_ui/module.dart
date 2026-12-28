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

import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';

/// Freya direction A "neon runic" gym UI (health runbooks/freya-direction-A-PLAN.md): the theme over the whole app
/// (FreyaAppShell, hook H7) and Freya's log and rest pages in gym mode (90_gym_ui.py hooks gym_mode.dart). Nothing
/// to start or clean up: with the feature off the hook is not applied and the shell keeps the upstream theme.
class GymUiModule extends FreyaFeatureModule {
  const GymUiModule();

  @override
  String get name => 'gym_ui';

  @override
  bool get enabled => FreyaFeatures.gymUi;
}
