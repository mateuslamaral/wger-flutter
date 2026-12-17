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

  /// Watch plan v5 §7.2 / contract §9.10: complications on the face, incl. Smart Stack (weight-free snapshot,
  /// no exercise names by construction, security review W-F6).
  watchFace,

  /// The watch app on the owner's unlocked wrist (weights and exercise names shown, accepted).
  watchApp,

  /// The watch app in Always-On / wrist down: timer, "Série n de N" and HR only.
  watchAppDimmed,

  /// Shortcuts / Siri intent results (may appear on the lock screen): fixed texts only.
  shortcutsIntentResult,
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
    FreyaSurface.watchApp => true,
    FreyaSurface.watchFace ||
    FreyaSurface.watchAppDimmed ||
    FreyaSurface.shortcutsIntentResult => false,
  };

  bool showsExerciseName(FreyaSurface surface) => switch (surface) {
    FreyaSurface.reminderNotification ||
    FreyaSurface.watchFace ||
    FreyaSurface.watchAppDimmed ||
    FreyaSurface.shortcutsIntentResult => false,
    _ => true,
  };

  /// Reps, "Série X de Y", timers.
  bool showsNumbers(FreyaSurface surface) =>
      surface != FreyaSurface.reminderNotification && surface != FreyaSurface.shortcutsIntentResult;

  /// SwiftUI .privacySensitive() on weight and exercise names.
  bool requiresPrivacySensitive(FreyaSurface surface) =>
      surface == FreyaSurface.widgetLocked || surface == FreyaSurface.watchFace;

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
