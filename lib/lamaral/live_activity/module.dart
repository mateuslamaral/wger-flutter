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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §4.3

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/live_activity/activity.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/surfaces.dart';

/// The whole-workout Live Activity (decision D1): a gym-mode surface fed by hook H2. No routes of its own (G's
/// `gym` handler opens the link), no settings tiles and no start work: H2 drives the surface.
class LiveActivityModule extends FreyaFeatureModule {
  const LiveActivityModule();

  @override
  String get name => 'live_activity';

  @override
  bool get enabled => FreyaFeatures.liveActivity;

  /// When the activity starts owning #1409's rest activity (or stops), the controller re-runs so #1409 ends (or
  /// resumes) at once. Read through the container: [ref] is the controller provider's own Ref.
  @override
  FreyaWorkoutSurface? createWorkoutSurface(Ref ref) => FreyaWorkoutActivity(
    onOwnershipChanged: () => ref.container.read(workoutNotificationControllerProvider).update(),
  );

  // registerRoutes: none. The activity's link (`wger://freya/gym/<r>/<d>/<i>`) is G's default `gym` handler,
  // whose _openGym already no-ops while gym mode is on screen (implementation review fix 9: the LA override
  // added nothing).

  // lockScreenTexts: [] (contract v3 convention 5). The activity's lock content is dynamic and policed by the
  // byte caps + the sentinel-weight test, not by the reminder allow-list.
  // janitor: nothing reachable from Dart when off (the plugin is not compiled); iOS removes a leftover activity
  // within 12 h, or the next LA-on build's T0 cleanup ends it.
}
