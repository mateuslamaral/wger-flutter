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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2 (C10c)

/// Background time after which a resume locks (plan §8.2).
const freyaLockTimeout = Duration(minutes: 5);

/// Gym pause (C10c): while gym mode is active and the last logged set is younger than this, the timer is paused.
const freyaLockGymPause = Duration(hours: 2);

/// Whether a lock is due now. Pure; the controller feeds it.
///
/// - lock off or logged out → never;
/// - cold start → always (a cold start always locks, even mid-workout);
/// - no background since the last unlock (e.g. Control Center, a system sheet) → no;
/// - gym pause: gym mode visible and the last set < 2 h ago → no;
/// - otherwise → background time ≥ 5 min. The background time is the larger of the native monotonic clock (counts
///   while the phone sleeps) and Dart's wall clock, so neither a sleeping device nor a clock change shortens it.
bool freyaLockDue({
  required bool enabled,
  required bool loggedIn,
  required bool coldStart,
  required Duration? background,
  required DateTime now,
  required bool gymVisible,
  required DateTime? lastGymActivity,
}) {
  if (!enabled || !loggedIn) {
    return false;
  }
  if (coldStart) {
    return true;
  }
  if (background == null) {
    return false;
  }
  if (gymVisible &&
      lastGymActivity != null &&
      now.difference(lastGymActivity) < freyaLockGymPause) {
    return false;
  }
  return background >= freyaLockTimeout;
}

/// max(native monotonic, Dart wall clock); null when neither saw a background.
Duration? freyaBackgroundFor({Duration? native, DateTime? pausedAt, required DateTime now}) {
  final wall = pausedAt == null ? null : now.difference(pausedAt);
  if (native == null) {
    return wall == null || wall.isNegative ? null : wall;
  }
  if (wall == null || wall < native) {
    return native;
  }
  return wall;
}
