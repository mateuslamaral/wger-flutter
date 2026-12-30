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

// Opening gym mode from the Dashboard: "Começar treino" there is the start, so gym mode goes straight to the first set
// instead of showing its start page with the same button again (gym_ui hook `begin` in gym_mode.dart).

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';

import 'freya_gym.dart';
import 'progression/gym_targets.dart';

/// Gym mode's arguments with "the workout begins now" on top.
class FreyaBeginWorkout extends GymModeArguments {
  const FreyaBeginWorkout(super.routineId, super.dayId, super.iteration);
}

/// Gym mode's arguments with "go on where it was left" on top.
class FreyaContinueWorkout extends GymModeArguments {
  const FreyaContinueWorkout(super.routineId, super.dayId, super.iteration);
}

/// The page gym mode shows first: [opened] is upstream's (the start page, or where an open workout was left).
int freyaFirstGymPage(WidgetRef ref, GymModeArguments args, int opened) {
  // An open workout keeps the pages it had: they take the targets of the plan just loaded
  freyaTakePlan(ref);
  if (args is! FreyaBeginWorkout && args is! FreyaContinueWorkout) {
    return opened;
  }
  final gym = ref.read(gymStateProvider);
  final sets = gym.pages
      .expand((p) => p.slotPages)
      .where((p) => p.type == SlotPageType.log)
      .toList();
  bool isDone(SlotPageEntry s) => gym.progressOf(s.key).done;
  final open = sets.firstWhereOrNull((s) => !isDone(s))?.pageIndex ?? freyaGymEndPageIndex(gym);
  if (sets.any(isDone)) {
    // Taken up again where it was left (a rest, say); the clock keeps running.
    return opened > 0 ? opened : open;
  }
  if (args is FreyaContinueWorkout) {
    // Its progress is gone after all (the routine was edited): the list of exercises, and no new start.
    return opened;
  }
  ref.read(gymStateProvider.notifier).startWorkout();
  return open;
}
