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
import 'package:wger/features/routines/providers/gym_state.dart';

/// What R1 needs from the gym state at hide time (memory only, no prefs; freya-reminders-PLAN.md §7.2).
@immutable
class OpenWorkout {
  const OpenWorkout({required this.routineId, required this.validUntil});

  final int routineId;
  final DateTime validUntil;
}

/// Non-null only if gym mode is on screen (`visible`; closed with X = finished, decision E4), the state is
/// initialized ("Encerrar treino" clears it), at least one set is done and not every set is done.
OpenWorkout? openWorkoutAtHide(GymModeState s, {required bool visible}) {
  if (!visible || !s.isInitialized) {
    return null;
  }
  if (!s.progress.values.any((p) => p.done)) {
    return null;
  }
  final allDone = s.pages.where((p) => p.type == PageType.set).every(s.allLogsDone);
  if (allDone) {
    return null;
  }
  final id = s.routine.id;
  return id == null ? null : OpenWorkout(routineId: id, validUntil: s.validUntil);
}
