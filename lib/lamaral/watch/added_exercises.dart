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

// Freya (lamaral fork) — tool/lamaral/watch/FOLLOW-PLAN.md "Same set, same values (part 2)": the exercises added in
// gym mode during a workout are saved with its progress (80_watch WP) and come back with it after an app restart. Their
// sets are named on the watch link by the exercise's place in that list (`x<id>:<n>`, link.dart), so the list comes
// back whole and in order, or not at all: a key never moves to another exercise.

import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/helpers.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/added_exercise.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';

final _logger = Logger('FreyaAddedExercises');

/// The exercises added to the saved workout, with its start (another workout's list never applies).
const freyaAddedExercisesKey = 'freya_added_exercises';

/// How long a restore waits for the exercises and weight units to load.
const freyaAddedLoadWait = Duration(seconds: 10);

/// Saves [s]'s added exercises for its workout (none: the saved list goes).
Future<void> freyaSaveAdded(GymModeState s) async {
  try {
    final prefs = PreferenceHelper.asyncPref;
    await (s.addedExercises.isEmpty
        ? prefs.remove(freyaAddedExercisesKey)
        : prefs.setString(
            freyaAddedExercisesKey,
            jsonEncode({
              'workoutStart': s.workoutStart.toUtc().toIso8601String(),
              'added': [
                for (final a in s.addedExercises)
                  {
                    'afterPageKey': a.afterPageKey,
                    'exerciseId': a.exercise.id,
                    'slotEntryId': a.slotEntryId,
                    'weightUnitId': a.weightUnit?.id,
                  },
              ],
            }),
          ));
  } catch (e) {
    _logger.warning('added exercises not saved (${e.runtimeType})');
  }
}

/// The exercises added to the workout that started at [workoutStart], in the order they were added; empty when none
/// were saved for it, or when one of them can't be found (all or none, so a set's link key never changes exercise).
Future<List<AddedExercise>> freyaLoadAdded(Ref ref, DateTime workoutStart) async {
  try {
    final raw = await PreferenceHelper.asyncPref.getString(freyaAddedExercisesKey);
    if (raw == null) {
      return const [];
    }
    final m = jsonDecode(raw) as Map<String, Object?>;
    if (!DateTime.parse(m['workoutStart']! as String).isAtSameMomentAs(workoutStart)) {
      return const [];
    }
    final saved = (m['added']! as List).cast<Map<String, Object?>>();
    if (saved.isEmpty) {
      return const [];
    }
    final exercises = await ref.awaitFirstValue(exercisesProvider).timeout(freyaAddedLoadWait);
    final List<WeightUnit> units = saved.any((a) => a['weightUnitId'] != null)
        ? await ref.awaitFirstValue(routineWeightUnitProvider).timeout(freyaAddedLoadWait)
        : const [];
    final out = <AddedExercise>[];
    for (final a in saved) {
      final exercise = exercises.getByIdOrNull(a['exerciseId']! as int);
      final unitId = a['weightUnitId'] as int?;
      final unit = unitId == null ? null : units.firstWhereOrNull((u) => u.id == unitId);
      if (exercise == null || (unitId != null && unit == null)) {
        _logger.warning('an added exercise is gone, the added exercises stay out');
        return const [];
      }
      out.add(
        AddedExercise(
          afterPageKey: a['afterPageKey']! as String,
          exercise: exercise,
          slotEntryId: a['slotEntryId']! as int,
          weightUnit: unit,
        ),
      );
    }
    return out;
  } catch (e) {
    _logger.warning('added exercises not restored (${e.runtimeType})');
    return const [];
  }
}
