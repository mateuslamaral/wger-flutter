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

import 'package:flutter/foundation.dart';
import 'package:wger/lamaral/privacy.dart';
import 'package:wger/lamaral/reminders/strings.dart';

/// The five lock-screen texts of one language (all from reminderLockScreenTexts).
@immutable
class ReminderTexts {
  const ReminderTexts({
    required this.title,
    required this.openWorkout,
    required this.programEnding,
    required this.unsynced,
    required this.weeklySummary,
  });

  factory ReminderTexts.of(ReminderLang l) => l == ReminderLang.ptBr
      ? const ReminderTexts(
          title: reminderTitle,
          openWorkout: reminderOpenWorkoutPtBr,
          programEnding: reminderProgramEndingPtBr,
          unsynced: reminderUnsyncedPtBr,
          weeklySummary: reminderWeeklySummaryPtBr,
        )
      : const ReminderTexts(
          title: reminderTitle,
          openWorkout: reminderOpenWorkoutEn,
          programEnding: reminderProgramEndingEn,
          unsynced: reminderUnsyncedEn,
          weeklySummary: reminderWeeklySummaryEn,
        );

  final String title;
  final String openWorkout;
  final String programEnding;
  final String unsynced;
  final String weeklySummary;

  List<String> get all => [title, openWorkout, programEnding, unsynced, weeklySummary];
}

/// The runtime gate (contract convention 5): in the running modules' lockScreenTexts and digit-free.
bool isAllowedReminderText(String text) => lockScreenPolicy.reminderTextAllowed(text);
