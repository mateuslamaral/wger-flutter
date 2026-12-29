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

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/gym_ui/progression/logout_warning.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/modules.dart';

/// Freya direction A "neon runic" gym UI (health runbooks/freya-direction-A-PLAN.md): the theme over the whole app
/// (FreyaAppShell, hook H7) and Freya's log and rest pages in gym mode (90_gym_ui.py hooks gym_mode.dart). With
/// the feature off the hook is not applied and the shell keeps the upstream theme. It starts the queue of changed
/// targets (progression/); with the feature off nothing is sent and nothing laid over the plan.
class GymUiModule extends FreyaFeatureModule {
  const GymUiModule();

  @override
  String get name => 'gym_ui';

  @override
  bool get enabled => FreyaFeatures.gymUi;

  /// Keeps the queue alive (listen, never watch).
  @override
  void start(Ref ref) => ref.listen(freyaProgressionProvider, (_, _) {});

  @override
  Future<bool> confirmLogout(BuildContext context, WidgetRef ref) =>
      freyaConfirmUnsentTargets(context, ref);
}
