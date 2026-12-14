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

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/ids.dart';
import 'package:wger/lamaral/reminders/open_workout.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/texts.dart';
import 'package:wger/lamaral/reminders/zone.dart';
import 'package:wger/lamaral/router.dart';

// Pure planners (freya-reminders-PLAN.md §7). A disabled rule returns nothing.

enum ReminderRepeat { none, weekly }

@immutable
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.at,
    required this.repeat,
    required this.title,
    required this.body,
    required this.payload,
    required this.passive,
  });

  final int id;
  final tz.TZDateTime at;
  final ReminderRepeat repeat;
  final String title;
  final String body;
  final String payload;

  /// passive = silent, no sound (R5, R8); active = sound (R1, R6).
  final bool passive;

  @override
  String toString() => 'PlannedReminder($id, ${at.toUtc().toIso8601String()}, $repeat)';
}

/// Foreground replan input (R5, R6, R8).
@immutable
class PlanInput {
  const PlanInput({
    required this.now,
    required this.zone,
    required this.settings,
    required this.routines,
    required this.pendingUploads,
    required this.r6,
    required this.texts,
  });

  final DateTime now;
  final ResolvedZone zone;
  final ReminderSettings settings;

  /// All routines (templates are ignored by the planners).
  final List<Routine> routines;
  final int pendingUploads;
  final R6Episode r6;
  final ReminderTexts texts;
}

tz.TZDateTime _in(ResolvedZone z, DateTime instant) => tz.TZDateTime.from(instant, z.location);

/// R1 — workout left open; planned only at hide.
PlannedReminder? planR1({
  required DateTime now,
  required DateTime hiddenAt,
  required OpenWorkout? open,
  required ReminderSettings settings,
  required ResolvedZone zone,
  required ReminderTexts texts,
}) {
  if (!settings.r1Enabled || open == null) {
    return null;
  }
  if (!open.validUntil.isAfter(now)) {
    return null;
  }
  var at = hiddenAt.add(settings.r1Delay.effective(testMode: settings.testMode).duration);
  final latest = open.validUntil.subtract(const Duration(minutes: 5));
  if (at.isAfter(latest)) {
    at = latest;
  }
  final floor = now.add(Duration(minutes: settings.testMode ? 1 : 5));
  if (at.isBefore(floor)) {
    return null;
  }
  return PlannedReminder(
    id: kReminderIdR1,
    at: _in(zone, at),
    repeat: ReminderRepeat.none,
    title: texts.title,
    body: texts.openWorkout,
    payload: freyaPayload(FreyaRoutineTarget(open.routineId)),
    passive: false,
  );
}

/// R5 — 10:00 (setting) on end − 7 d and end − 1 d of the active routine; none if a later routine exists.
List<PlannedReminder> planR5(PlanInput i) {
  final s = i.settings;
  if (!s.r5Enabled) {
    return const [];
  }
  final today = todayIn(i.zone, i.now);
  final a = activeRoutineOn(i.routines, today);
  if (a == null || a.id == null || hasLaterRoutine(i.routines, a)) {
    return const [];
  }
  final end = dateOnly(a.end);
  final start = dateOnly(a.start);
  final out = <PlannedReminder>[];
  for (final (offset, id) in const [(7, kReminderIdR5Week), (1, kReminderIdR5Day)]) {
    final d = addDays(end, -offset);
    if (d.isBefore(start)) {
      continue;
    }
    final at = wallClock(i.zone, d, s.r5MinuteOfDay);
    if (at.isAfter(i.now.add(const Duration(minutes: 1)))) {
      out.add(
        PlannedReminder(
          id: id,
          at: at,
          repeat: ReminderRepeat.none,
          title: i.texts.title,
          body: i.texts.programEnding,
          payload: freyaPayload(FreyaRoutineTarget(a.id!)),
          passive: true,
        ),
      );
    }
  }
  return out;
}

/// R6 — upload queue non-empty for > 24 h (test mode 5 min); once per episode.
List<PlannedReminder> planR6(PlanInput i) {
  final s = i.settings;
  final e = i.r6;
  if (!s.r6Enabled || i.pendingUploads == 0 || e.pendingSince == null) {
    return const [];
  }
  PlannedReminder at(DateTime instant) => PlannedReminder(
    id: kReminderIdR6,
    at: _in(i.zone, instant),
    repeat: ReminderRepeat.none,
    title: i.texts.title,
    body: i.texts.unsynced,
    payload: freyaPayload(const FreyaSyncTarget()),
    passive: false,
  );
  if (e.scheduledForThisEpisode) {
    final firesAt = e.firesAt;
    if (firesAt != null && firesAt.isAfter(i.now.add(const Duration(minutes: 1)))) {
      return [at(firesAt)];
    }
    return const [];
  }
  final threshold = s.testMode ? const Duration(minutes: 5) : const Duration(hours: 24);
  final floor = i.now.add(Duration(minutes: s.testMode ? 1 : 15));
  final due = e.pendingSince!.add(threshold);
  return [at(due.isAfter(floor) ? due : floor)];
}

/// R8 — one repeating weekly trigger (one-shot in fallback mode); only while there is something to summarise.
List<PlannedReminder> planR8(PlanInput i) {
  final s = i.settings;
  if (!s.r8Enabled) {
    return const [];
  }
  final today = todayIn(i.zone, i.now);
  if (activeRoutineOn(i.routines, today) == null && s.trainingDays.isEmpty) {
    return const [];
  }
  final delta = (s.r8Weekday - today.weekday + 7) % 7;
  var first = wallClock(i.zone, addDays(today, delta), s.r8MinuteOfDay);
  if (!first.isAfter(i.now.add(const Duration(minutes: 1)))) {
    first = wallClock(i.zone, addDays(today, delta + 7), s.r8MinuteOfDay);
  }
  return [
    PlannedReminder(
      id: kReminderIdR8,
      at: first,
      repeat: i.zone.fallback ? ReminderRepeat.none : ReminderRepeat.weekly,
      title: i.texts.title,
      body: i.texts.weeklySummary,
      payload: freyaPayload(const FreyaWeekTarget()),
      passive: true,
    ),
  ];
}

/// R5 + R6 + R8. Never R1.
List<PlannedReminder> planForeground(PlanInput i) {
  final plan = [...planR5(i), ...planR6(i), ...planR8(i)];
  assert(plan.length <= kReminderBudget, 'reminder budget exceeded');
  assert(plan.map((p) => p.id).toSet().length == plan.length, 'duplicate reminder ids');
  assert(
    plan.every(
      (p) => reminderLockScreenTexts.contains(p.title) && reminderLockScreenTexts.contains(p.body),
    ),
    'reminder text outside the allow-list',
  );
  return plan.sublist(0, math.min(plan.length, kReminderBudget));
}
