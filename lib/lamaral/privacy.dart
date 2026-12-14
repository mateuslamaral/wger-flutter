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

import 'package:wger/lamaral/modules.dart';

/// Where Freya shows something outside the app's own screens.
enum FreyaSurface {
  reminderNotification,
  activityLockScreen,
  activityCompact,
  activityMinimal,
  activityWatch,
  activityExpanded,
  upstreamRestAlarm,
  widgetHomeScreen,
  widgetLocked,
}

final _digit = RegExp(r'\d');

/// What each surface may show (owner decisions 2026-12-14 incl. D4 and E2; contract "LockScreenPolicy").
class LockScreenPolicy {
  const LockScreenPolicy();

  bool showsWeight(FreyaSurface surface, {bool widgetWeightOptIn = false}) => switch (surface) {
    FreyaSurface.reminderNotification => false,
    FreyaSurface.activityLockScreen ||
    FreyaSurface.activityCompact ||
    FreyaSurface.activityMinimal ||
    FreyaSurface.activityWatch => false,
    FreyaSurface.activityExpanded => true,
    // D4: the upstream rest alarm keeps the weight (documented exposure, kept by owner decision).
    FreyaSurface.upstreamRestAlarm => true,
    FreyaSurface.widgetHomeScreen || FreyaSurface.widgetLocked => widgetWeightOptIn,
  };

  bool showsExerciseName(FreyaSurface surface) => surface != FreyaSurface.reminderNotification;

  /// Reps, "Série X de Y", timers.
  bool showsNumbers(FreyaSurface surface) => surface != FreyaSurface.reminderNotification;

  /// SwiftUI .privacySensitive() on weight and exercise names.
  bool requiresPrivacySensitive(FreyaSurface surface) => surface == FreyaSurface.widgetLocked;

  /// Convention 5: text is in the union of the running modules' lockScreenTexts AND contains no digit.
  /// Called by the features' Dart code before scheduling a notification / updating an activity (not a SwiftUI
  /// check).
  bool reminderTextAllowed(String text) {
    if (_digit.hasMatch(text)) {
      return false;
    }
    return runningFreyaModules.any((m) => m.lockScreenTexts.contains(text));
  }
}

const LockScreenPolicy lockScreenPolicy = LockScreenPolicy();
