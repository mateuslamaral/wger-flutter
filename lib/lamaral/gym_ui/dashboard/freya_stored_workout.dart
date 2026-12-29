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

// The workout gym mode stored before iOS closed the app. Gym mode takes it up again by itself; the Dashboard only asks
// whether it will, so that "Continuar treino" never opens an empty workout.

import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';

/// Null once gym mode was opened in this run (its state in memory says more), or when nothing was stored.
final freyaStoredWorkoutProvider = AsyncNotifierProvider<FreyaStoredWorkout, WorkoutProgress?>(
  FreyaStoredWorkout.new,
);

class FreyaStoredWorkout extends AsyncNotifier<WorkoutProgress?> {
  var _opened = false;

  @override
  Future<WorkoutProgress?> build() async {
    ref.listen(gymStateProvider, fireImmediately: true, (_, gym) {
      if (gym.isInitialized && !_opened) {
        _opened = true;
        ref.invalidateSelf();
      }
    });
    if (_opened) {
      return null;
    }
    try {
      final stored = await PreferenceHelper.asyncPref.getString(PREFS_WORKOUT_PROGRESS);
      return stored == null || _opened
          ? null
          : WorkoutProgress.fromJson(json.decode(stored) as Map<String, dynamic>);
    } catch (_) {
      // Unreadable: gym mode discards it when opened.
      return null;
    }
  }
}

const _endedKey = 'freyaEndedWorkouts';

/// The sessions (ids) ended on this iPhone's end page. Ended without an end time they look just like one still running.
final freyaEndedWorkoutsProvider = AsyncNotifierProvider<FreyaEndedWorkouts, Set<String>>(
  FreyaEndedWorkouts.new,
);

class FreyaEndedWorkouts extends AsyncNotifier<Set<String>> {
  @override
  Future<Set<String>> build() async {
    try {
      return {...?await PreferenceHelper.asyncPref.getStringList(_endedKey)};
    } catch (_) {
      return {};
    }
  }

  Future<void> add(Set<String> ids) async {
    if (ids.isEmpty) {
      return;
    }
    // Only the last few: a workout is open for five hours at most.
    final all = [...(await future).difference(ids), ...ids];
    final kept = all.sublist(max(0, all.length - 10));
    state = AsyncData(kept.toSet());
    await PreferenceHelper.asyncPref.setStringList(_endedKey, kept);
  }
}
