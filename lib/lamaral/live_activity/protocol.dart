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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md

// The method-channel protocol between FreyaWorkoutActivity (Dart) and FreyaWorkoutActivityPlugin (Swift, plan §7).
// Top-level consts only (convention 5).

/// Runner-only channel, registered by the tagged line in tool/lamaral/swift/freya_plugins.swift.
const kLaChannel = 'org.lamaral.freya/workout_activity';

/// ContentState schema (`v`); Swift ignores unknown keys, so later builds may add optional fields.
const kLaSchema = 1;

const kLaMethodSync = 'sync';
const kLaMethodEnd = 'end';

const kLaStatusStarted = 'started';
const kLaStatusUpdated = 'updated';
const kLaStatusNotStarted = 'notStarted';
const kLaStatusDismissed = 'dismissed';
const kLaStatusDisabled = 'disabled';

const kLaErrorBadArgs = 'BAD_ARGS';
const kLaErrorStartFailed = 'START_FAILED';

const kLaPolicyImmediate = 'immediate';
const kLaPolicyAfter = 'after';

const kLaReasonCleanup = 'cleanup';
const kLaReasonFinished = 'finished';
const kLaReasonAbandoned = 'abandoned';

/// Swift refuses larger content with BAD_ARGS ("content too large: N bytes"); Apple's limit is 4096.
const kLaMaxEncodedBytes = 3500;

/// Convention 3: the activity's widgetURL is `wger://freya/gym/<routine>/<day>/<iteration>` (FreyaRouter).
const kFreyaActivityDeepLink = true;
