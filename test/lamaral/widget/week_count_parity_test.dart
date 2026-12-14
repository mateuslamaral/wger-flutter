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

// Freya (lamaral fork) — decision 2026-12-14 (Mateus): the widget's "N/M treinos" = the weekly summary's
// "X de M" (N = WeekReport.trained, M = WeekReport.expected). Runs both builders on the same fixtures.

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';

import 'helpers.dart';

const sp = 'America/Sao_Paulo';

/// Sun 20 Dec 2026, 12:00 São Paulo.
final sun20 = DateTime.utc(2026, 12, 20, 15);

/// SP local time → instant.
DateTime spAt(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h + 3, m);

typedef Count = ({int n, int? m});

Count widgetCount(
  List<Routine> routines,
  List<WorkoutSession> sessions,
  Set<int>? weekdays,
  DateTime? since,
) {
  final s = buildFreyaWidgetSnapshot(
    inputs(now: sun20, routines: routines, sessions: sessions, weekdays: weekdays, since: since),
  );
  // = Swift FreyaTodayLogic.weekCount: distinct session dates inside the week, and that week's target.
  final n = s.week.sessionDates.toSet().length;
  return (n: n, m: s.week.targets.firstWhere((t) => t.start == s.week.start).m);
}

Count summaryCount(
  List<Routine> routines,
  List<WorkoutSession> sessions,
  Set<int> weekdays,
  DateTime? since,
) {
  final r = buildWeekReport(
    weekStart: DateTime(2026, 12, 14),
    today: DateTime(2026, 12, 20),
    trainingDays: TrainingDays(weekdays: weekdays, since: since),
    routines: routines,
    sessionsPerDay: sessionsPerDayOf(sessions, sp),
  );
  return (n: r.trained, m: r.missedLogicOn ? r.expected : null);
}

void main() {
  setUpAll(initTz);

  final program = planned(1, day(2026, 12, 1), day(2027, 2, 22));
  final endsWed = planned(2, day(2026, 12, 1), day(2026, 12, 16));
  final sessions = [
    sessionAt(spAt(14, 8)), // Mon (training day)
    sessionAt(spAt(15, 23, 30)), // Tue 23:30 SP = Wed UTC: an extra day in SP
    sessionAt(spAt(16, 7)), // Wed (training day) …
    sessionAt(spAt(16, 18)), // … twice
    sessionAt(spAt(19, 10)), // Sat (extra)
  ];

  final cases = <(String, List<Routine>, Set<int>, DateTime?, Count)>[
    (
      'since before the week: extra days count for neither',
      [program],
      {1, 3, 5},
      day(2026, 12, 1),
      (n: 2, m: 3),
    ),
    (
      'since mid-week: Monday no longer counts',
      [program],
      {1, 3, 5},
      day(2026, 12, 16),
      (n: 1, m: 2),
    ),
    (
      'routine ends Wednesday: Friday not expected',
      [endsWed],
      {1, 3, 5},
      day(2026, 12, 1),
      (n: 2, m: 2),
    ),
    (
      'Tuesday + Saturday weekdays: they count, Mon/Wed do not',
      [program],
      {2, 6},
      day(2026, 12, 1),
      (n: 2, m: 2),
    ),
    ('every day a training day', [program], {1, 2, 3, 4, 5, 6, 7}, day(2026, 12, 1), (n: 4, m: 7)),
    (
      'week ends before since: no target either side',
      [program],
      {1, 3, 5},
      day(2026, 12, 21),
      (n: 4, m: null),
    ),
  ];

  for (final (label, routines, weekdays, since, want) in cases) {
    test('W-N/M parity: $label', () {
      final w = widgetCount(routines, sessions, weekdays, since);
      final s = summaryCount(routines, sessions, weekdays, since);
      if (s.m != null) {
        expect(w, s, reason: 'widget N/M = weekly summary X de M');
      } else {
        // No target in the summary (missedLogicOn false): the widget shows no M and counts every session day.
        expect(w.m, isNull);
      }
      expect(w, want);
    });
  }

  test(
    'W-N/M weekdays unset: N = distinct session days, M = planned-days fallback (documented)',
    () {
      final w = widgetCount([program], sessions, null, null);
      expect(w.n, 4, reason: 'Mon, Tue (SP), Wed, Sat');
      expect(w.m, 7, reason: 'every day of the hydrated week is a planned train day');
    },
  );
}
