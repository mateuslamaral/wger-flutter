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

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';

import '../../../test_data/routines.dart';
import '../../features/routines/widgets/gym_mode/start_page_test.mocks.dart';
import '../../helpers/pump_app.dart';
import '../reminders/helpers.dart' hide routine;

final _openedAt = DateTime(2021, 5, 4, 18);

void main() {
  late ProviderContainer container;
  late WidgetRef ref;

  GymStateNotifier gym() => container.read(gymStateProvider.notifier);
  List<SlotPageEntry> sets() => gym().state.pages
      .expand((p) => p.slotPages)
      .where((p) => p.type == SlotPageType.log)
      .toList();

  /// Gym mode loaded at 18:00 with [done] sets logged, asked ten minutes later.
  void at(String what, int done, void Function() body) => testWidgets(what, (tester) async {
    freshPrefs();
    var now = _openedAt;
    await withClock(Clock(() => now), () async {
      container = ProviderContainer.test(
        overrides: [
          workoutNotificationServiceProvider.overrideWithValue(MockWorkoutNotificationService()),
          routinesRiverpodProvider.overrideWith(() => StubRoutines([getTestRoutine()])),
        ],
      );
      gym().initData(getTestRoutine(), 1, 1);
      for (final s in sets().take(done)) {
        gym().markSlotPageAsDone(s.key, isDone: true);
      }
      await tester.pumpWidget(
        testApp(
          Consumer(
            builder: (_, r, _) {
              ref = r;
              return const SizedBox();
            },
          ),
          container: container,
        ),
      );
      now = _openedAt.add(const Duration(minutes: 10));
      body();
    });
  });

  const begin = FreyaBeginWorkout(1, 1, 1);

  at("opened any other way, upstream's page stays", 0, () {
    final start = gym().state.workoutStart;
    expect(freyaFirstGymPage(ref, const GymModeArguments(1, 1, 1), 0), 0);
    expect(gym().state.workoutStart, start);
  });

  at('begins at the first set, and the clock starts now', 0, () {
    final page = freyaFirstGymPage(ref, begin, 0);
    expect(page, sets().first.pageIndex);
    expect(page, greaterThan(0));
    expect(gym().state.workoutStart, _openedAt.add(const Duration(minutes: 10)));
  });

  at('an open workout goes on where it was left; its clock keeps running', 2, () {
    final start = gym().state.workoutStart;
    expect(freyaFirstGymPage(ref, begin, 5), 5);
    expect(freyaFirstGymPage(ref, begin, 0), sets()[2].pageIndex);
    expect(gym().state.workoutStart, start);
  });

  at('begun long after it was looked at, it stays open five hours from now', 0, () {
    freyaFirstGymPage(ref, begin, 0);
    expect(gym().state.validUntil, _openedAt.add(const Duration(hours: 5, minutes: 10)));
  });

  at('to go on without any progress shows the list and restarts nothing', 0, () {
    final start = gym().state.workoutStart;
    expect(freyaFirstGymPage(ref, const FreyaContinueWorkout(1, 1, 1), 0), 0);
    expect(gym().state.workoutStart, start);
  });

  at('to go on with progress', 2, () {
    expect(freyaFirstGymPage(ref, const FreyaContinueWorkout(1, 1, 1), 0), sets()[2].pageIndex);
  });

  at('with every set done it opens the end page', 99, () {
    expect(freyaFirstGymPage(ref, begin, 0), freyaGymEndPageIndex(gym().state));
  });
}
