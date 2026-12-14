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

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';
import 'package:wger/lamaral/shared/training_days.dart';

import '../../helpers/pump_app.dart';
import 'helpers.dart';

final mon = DateTime.utc(2026, 12, 14);
final thu = DateTime.utc(2026, 12, 17);
const pt = ReminderLang.ptBr;

Future<void> pumpSummary(
  WidgetTester tester, {
  Set<int> days = const {},
  List<WorkoutSession>? sessions,
  bool synced = true,
  StubRoutines? routines,
}) async {
  await tester.runAsync(
    () => seedSettings(
      ReminderSettings(
        trainingDays: TrainingDays(weekdays: days, since: days.isEmpty ? null : mon),
      ),
    ),
  );
  await pumpApp(
    tester,
    const FreyaWeeklySummaryScreen(),
    locale: const Locale('pt', 'BR'),
    size: const Size(500, 2000),
    overrides: [
      ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo'),
      routinesRiverpodProvider.overrideWith(
        () => routines ?? StubRoutines([routine(1, addDays(mon, -30), addDays(mon, 30))]),
      ),
      sessionsFrom(Stream.value(sessions ?? [sessionOn(mon)])),
      freyaTodayProvider.overrideWith(() => FixedToday(thu)),
      freyaOpenedAtProvider.overrideWith(() => FixedOpenedAt(DateTime.utc(2026, 12, 17, 12))),
      freyaLastSyncedAtProvider.overrideWithValue(synced ? DateTime.utc(2026, 12, 17, 13) : null),
    ],
  );
}

Finder dayChip(int weekday, String text) => find.descendant(
  of: find.byKey(ValueKey('freya-week-day-$weekday')),
  matching: find.text(text),
);

/// The (merged) VoiceOver label of a day row.
String daySemantics(WidgetTester tester, int weekday) =>
    tester.getSemantics(find.byKey(ValueKey('freya-week-day-$weekday'))).label;

bool enabled(WidgetTester tester, String key) =>
    tester.widget<IconButton>(find.byKey(ValueKey(key))).onPressed != null;

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testWidgets('T10 summary headline', (tester) async {
    await pumpSummary(tester, days: {1, 3, 5});
    // 3 = expectedTrainingDays for the week (shared with the widget)
    expect(
      expectedTrainingDays(
        weekStart: mon,
        weekdays: {1, 3, 5},
        routines: [(start: addDays(mon, -30), end: addDays(mon, 30))],
      ),
      3,
    );
    expect(find.text('1 de 3 dias de treino feitos'), findsOneWidget);
    expect(dayChip(1, 'Feito ✓'), findsOneWidget);
    expect(dayChip(3, 'Perdido'), findsOneWidget);
    expect(dayChip(4, '—'), findsOneWidget);
    expect(dayChip(5, 'Planejado'), findsOneWidget);
    expect(find.text(weekOpenProgram(pt)), findsOneWidget);
    expect(find.text(remindersNotMedical(pt)), findsOneWidget);
  });

  testWidgets('T11 summary no days', (tester) async {
    await pumpSummary(tester);
    expect(find.text(weekHeadlineNoDays(pt, 1)), findsOneWidget);
    expect(
      find.text('1 treino(s) na semana'),
      findsOneWidget,
    ); // F6: no "nesta semana" on past weeks
    expect(find.text(weekSetDaysHint(pt)), findsOneWidget);
    expect(dayChip(1, weekStatusWorkout(pt)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('freya-week-set-days')));
    await tester.pumpAndSettle();
    expect(find.byType(FreyaTrainingDaysScreen), findsOneWidget);
  });

  testWidgets('T12 summary nav', (tester) async {
    await pumpSummary(tester, days: {1, 3, 5});
    expect(enabled(tester, 'freya-week-next'), isFalse);
    expect(enabled(tester, 'freya-week-prev'), isTrue);
    await tester.tap(find.byKey(const ValueKey('freya-week-prev')));
    await tester.pumpAndSettle();
    expect(enabled(tester, 'freya-week-next'), isTrue);
    // previous week is before `since`: no missed logic there, but days are set → no "Definir dias" (F6)
    expect(find.text(weekHeadlineNoDays(pt, 0)), findsOneWidget);
    expect(find.text(weekSetDaysHint(pt)), findsNothing);
    expect(find.byKey(const ValueKey('freya-week-set-days')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('freya-week-next')));
    await tester.pumpAndSettle();
    expect(enabled(tester, 'freya-week-next'), isFalse);
    expect(find.text('1 de 3 dias de treino feitos'), findsOneWidget);
  });

  testWidgets('T13 summary before sync', (tester) async {
    await pumpSummary(tester, days: {1, 3, 5}, synced: false);
    expect(find.text(weekWaitingSync(pt)), findsOneWidget);
    expect(dayChip(3, '—'), findsOneWidget);
    expect(find.text('Perdido'), findsNothing);
  });

  testWidgets('T19 summary chip semantics (F8)', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpSummary(tester, days: {1, 3, 5});
    expect(daySemantics(tester, 1), contains('feito'));
    expect(daySemantics(tester, 1), isNot(contains('✓')));
    expect(daySemantics(tester, 3), contains('perdido'));
    // Tue, Thu (today, not a training day), Sat, Sun
    for (final wd in [2, 4, 6, 7]) {
      expect(daySemantics(tester, wd), contains('sem treino planejado'));
      expect(daySemantics(tester, wd), isNot(contains('—')));
    }
    handle.dispose();
  });

  testWidgets('T20 summary chip semantics before sync (F8)', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpSummary(tester, days: {1, 3, 5}, synced: false);
    expect(daySemantics(tester, 3), contains('aguardando sincronização'));
    expect(daySemantics(tester, 3), isNot(contains('perdido')));
    handle.dispose();
  });

  testWidgets('T21 summary error is readable (F8)', (tester) async {
    await pumpSummary(tester, days: {1, 3, 5}, routines: ErrorRoutines());
    expect(find.byKey(const ValueKey('freya-week-error')), findsOneWidget);
    expect(find.text(weekLoadError(pt)), findsOneWidget);
  });

  test('default week is the previous one on Monday', () {
    expect(defaultSummaryWeek(mon), addDays(mon, -7));
    expect(defaultSummaryWeek(thu), mon);
    expect(defaultSummaryWeek(addDays(mon, 6)), mon);
  });
}
