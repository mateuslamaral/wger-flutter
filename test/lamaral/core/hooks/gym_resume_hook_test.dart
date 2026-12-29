// H13: gym mode closed and opened again during a workout keeps its swapped exercises.
// Upstream took the freshly loaded plan for it, so the next recalculation of the pages (a changed setting, an added
// exercise) brought the original exercise back.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';

import '../../../../test_data/exercises.dart';
import '../../../../test_data/routines.dart';
import '../../../features/routines/screens/gym_mode_test.mocks.dart';

void main() {
  late GymStateNotifier gym;
  final replacement = getTestExercises()[4];

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    final profiles = MockUserProfileRepository();
    when(profiles.watchDrift()).thenAnswer((_) => Stream.value(null));
    gym = ProviderContainer.test(
      overrides: [
        userProfileRepositoryProvider.overrideWithValue(profiles),
        routineWeightUnitProvider.overrideWith(
          (ref) => Stream.value(testWeightUnits),
        ),
      ],
    ).read(gymStateProvider.notifier);
    // The settings are saved without being awaited: let that finish before the container goes.
    addTearDown(pumpEventQueue);
  });

  /// The exercises of the log pages, in order.
  List<int> exercises() => [
    for (final page in gym.state.pages.expand((p) => p.slotPages))
      if (page.type == SlotPageType.log) page.setConfigData!.exerciseId,
  ];

  /// A workout whose exercise 1 was swapped; the exercises it then has.
  Future<List<int>> startAndSwap() async {
    await gym.open(getTestRoutine(), 1, 1);
    expect(exercises(), contains(1));
    gym.replaceExercises(originalExerciseId: 1, newExercise: replacement);
    final swapped = exercises();
    expect(swapped, isNot(contains(1)));
    expect(swapped, contains(replacement.id));
    return swapped;
  }

  test('a swapped exercise survives reopening gym mode and then changing a setting', () async {
    final swapped = await startAndSwap();
    await gym.open(getTestRoutine(), 1, 1);
    expect(exercises(), swapped);
    gym.setShowTimerPages(!gym.state.showTimerPages);
    expect(exercises(), swapped);
    gym.setShowExercisePages(!gym.state.showExercisePages);
    expect(exercises(), swapped);
  });

  test('… and then adding an exercise', () async {
    final swapped = await startAndSwap();
    await gym.open(getTestRoutine(), 1, 1);
    final last = gym.state.pages.lastWhere((p) => p.type == PageType.set);
    gym.addExerciseAfterPage(last.key, newExercise: getTestExercises()[3]);
    expect(exercises().take(swapped.length), swapped);
    expect(exercises().length, greaterThan(swapped.length));
  });

  test(
    'an exercise swapped twice, before and after reopening, stays the last one',
    () async {
      await startAndSwap();
      await gym.open(getTestRoutine(), 1, 1);
      final last = getTestExercises()[3];
      gym.replaceExercises(
        originalExerciseId: replacement.id,
        newExercise: last,
      );
      final swapped = exercises();
      await gym.open(getTestRoutine(), 1, 1);
      gym.setShowTimerPages(!gym.state.showTimerPages);
      expect(exercises(), swapped);
      expect(swapped, contains(last.id));
      expect(swapped, isNot(contains(replacement.id)));
    },
  );

  test(
    'a plan edited in the meantime still arrives, with the swap in it',
    () async {
      final swapped = await startAndSwap();
      final edited = getTestRoutine().copyWith(name: 'Novo nome');
      final sets = edited.dayDataGym.first.slots.first.setConfigs;
      sets.add(sets.first.copyWith());
      await gym.open(edited, 1, 1);
      expect(gym.state.routine.name, 'Novo nome');
      gym.setShowTimerPages(!gym.state.showTimerPages);
      expect(exercises(), [replacement.id, ...swapped]);
    },
  );

  test('the next workout has the planned exercise again', () async {
    await startAndSwap();
    gym.clear();
    await gym.open(getTestRoutine(), 1, 1);
    expect(exercises(), contains(1));
    expect(exercises(), isNot(contains(replacement.id)));
  });
}
