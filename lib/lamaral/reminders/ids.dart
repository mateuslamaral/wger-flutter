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

// Notification ids of the reminders (freya-reminders-PLAN.md §5.2). Upstream keeps id 1 (rest alarm); we only ever
// cancel ids inside our range, one by one (never the plugin's cancelAll()).

/// Reserved range start (inclusive).
const kReminderIdFirst = 1000;

/// Reserved range end (inclusive).
const kReminderIdLast = 1099;

/// R1 workout left open (written at hide only).
const kReminderIdR1 = 1001;

/// R5 program ending, end − 7 days.
const kReminderIdR5Week = 1051;

/// R5 program ending, end − 1 day.
const kReminderIdR5Day = 1052;

/// R6 unsynced data, once per episode.
const kReminderIdR6 = 1061;

/// R8 weekly summary (repeating weekly trigger).
const kReminderIdR8 = 1081;

/// Test samples 1090–1093 (test mode only).
const kReminderIdTestFirst = 1090;
const kReminderTestIds = [1090, 1091, 1092, 1093];

/// Hard cap on one foreground plan (the real maximum is 5).
const kReminderBudget = 8;

/// iOS thread identifier grouping the reminders in Notification Center.
const kReminderThread = 'freya.reminders';

/// The ids a full cancel always covers, pending or not.
const kReminderKnownIds = [
  kReminderIdR1,
  kReminderIdR5Week,
  kReminderIdR5Day,
  kReminderIdR6,
  kReminderIdR8,
  ...kReminderTestIds,
];

bool isReminderId(int id) => id >= kReminderIdFirst && id <= kReminderIdLast;

/// What freyaPayload produces for reminders (checked in tests).
final kReminderPayloadPattern = RegExp(
  r'^freya:v1:(routine/[1-9][0-9]{0,8}|week|sync|settings/reminders)$',
);
