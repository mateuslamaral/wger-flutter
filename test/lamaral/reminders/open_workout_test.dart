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

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import 'helpers.dart';

/// Gym state with [logPages] set pages of one log entry each, the first [done] of them logged.
GymModeState gym({
  required int logPages,
  required int done,
  bool initialized = true,
  DateTime? validUntil,
}) {
  final pages = [
    PageEntry(type: PageType.start, pageIndex: 0, key: 'start'),
    for (var i = 0; i < logPages; i++)
      PageEntry(
        type: PageType.set,
        pageIndex: i + 1,
        key: 'set$i',
        slotPages: [
          SlotPageEntry(
            type: SlotPageType.log,
            pageIndex: i + 1,
            setIndex: 0,
            key: 'log$i',
            setConfigData: SetConfigData(exerciseId: 1, slotEntryId: 1),
          ),
        ],
      ),
    PageEntry(type: PageType.workoutSummary, pageIndex: logPages + 1, key: 'summary'),
  ];
  return GymModeState(
    isInitialized: initialized,
    pages: pages,
    progress: {for (var i = 0; i < done; i++) 'log$i': const PageProgress(done: true)},
    routine: initialized ? routine(42, DateTime(2026, 12), DateTime(2027, 2)) : null,
    validUntil: validUntil ?? DateTime.now().add(const Duration(hours: 4)),
  );
}

void main() {
  setUpAll(initTz);

  test('R1a open at hide', () {
    final now = DateTime.utc(2026, 12, 14, 18);
    final open = openWorkoutAtHide(
      gym(logPages: 3, done: 1, validUntil: now.add(const Duration(hours: 4))),
      visible: true,
    );
    expect(open?.routineId, 42);
    final p = planR1(
      now: now,
      hiddenAt: now,
      open: open,
      settings: const ReminderSettings(r1Enabled: true),
      zone: zoneOf('America/Sao_Paulo'),
      texts: ReminderTexts.of(ReminderLang.ptBr),
    )!;
    expect(p.id, kReminderIdR1);
    expect(p.at.toUtc(), now.add(const Duration(minutes: 60)));
    expect(p.payload, 'freya:v1:routine/42');
    expect(p.body, reminderOpenWorkoutPtBr);
    expect(p.passive, isFalse);
  });

  test('R1b x closed (E4)', () {
    expect(openWorkoutAtHide(gym(logPages: 3, done: 1), visible: false), isNull);
  });

  test('R1c no done set', () {
    expect(openWorkoutAtHide(gym(logPages: 3, done: 0), visible: true), isNull);
  });

  test('R1d all done', () {
    expect(openWorkoutAtHide(gym(logPages: 3, done: 3), visible: true), isNull);
  });

  test('R1e finished', () {
    // routine is never assigned when not initialized: reading it would throw LateInitializationError
    final s = gym(logPages: 3, done: 1, initialized: false);
    expect(() => s.routine, throwsA(isA<Error>()));
    expect(openWorkoutAtHide(s, visible: true), isNull);
  });
}
