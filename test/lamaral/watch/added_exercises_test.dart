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

// Freya (lamaral fork) — the exercises added in gym mode are saved with the workout and come back whole, or not at
// all (lib/lamaral/watch/added_exercises.dart). The restore through gym mode itself is in gym_link_test.dart.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/added_exercise.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/watch/added_exercises.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';

class _Exercises extends Exercises {
  _Exercises(this._list);

  final List<Exercise> _list;

  @override
  Stream<ExerciseState> build() => Stream.value(ExerciseState(_list));
}

void main() {
  final exercises = getTestExercises();
  final start = DateTime.utc(2026, 12, 29, 18);

  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  /// Loads the saved list for [workoutStart] with the app's exercises [known].
  Future<List<AddedExercise>> load(DateTime workoutStart, List<Exercise> known) async {
    final c = ProviderContainer.test(
      overrides: [
        exercisesProvider.overrideWith(() => _Exercises(known)),
        routineWeightUnitProvider.overrideWith((ref) => Stream.value(testWeightUnits)),
      ],
    );
    addTearDown(c.dispose);
    return freyaLoadAdded(c.read(Provider((ref) => ref)), workoutStart);
  }

  GymModeState withAdded(List<AddedExercise> added) =>
      GymModeState(workoutStart: start, addedExercises: added);

  final two = [
    AddedExercise(
      afterPageKey: 'slot:1:1',
      exercise: exercises[1],
      slotEntryId: 1,
      weightUnit: testWeightUnit2,
    ),
    AddedExercise(afterPageKey: 'added:1', exercise: exercises[2], slotEntryId: 1),
  ];

  test('saved and loaded in the order they were added, with their units', () async {
    await freyaSaveAdded(withAdded(two));
    final back = await load(start, exercises);
    expect(back.map((a) => (a.afterPageKey, a.exercise.id, a.slotEntryId, a.weightUnit?.id)), [
      ('slot:1:1', exercises[1].id, 1, 2),
      ('added:1', exercises[2].id, 1, null),
    ]);
  });

  test("another workout's list never applies, and none added removes the saved one", () async {
    await freyaSaveAdded(withAdded(two));
    expect(await load(start.add(const Duration(minutes: 1)), exercises), isEmpty);
    await freyaSaveAdded(withAdded(const []));
    expect(await PreferenceHelper.asyncPref.getString(freyaAddedExercisesKey), isNull);
  });

  test('one of them gone: none comes back, so no set key moves to another exercise', () async {
    await freyaSaveAdded(withAdded(two));
    expect(await load(start, [exercises[0], exercises[2]]), isEmpty);
  });
}
