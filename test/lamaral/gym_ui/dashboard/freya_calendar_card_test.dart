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

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/features/measurements/models/measurement_bucket.dart';
import 'package:wger/features/routines/models/session.dart';

import '../../../../test_data/body_weight.dart';
import '../../reminders/helpers.dart' hide routine;
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  Future<void> pump(WidgetTester tester) => pumpDash(
    tester,
    cards: [DashboardWidget.calendar],
    overrides: dashOverrides(
      sessions: Stream.value([dashSession(0, null, sets: 1), ...dashSessions]),
    ),
  );

  testDash('the month, its workouts, and today with its entries', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(find.text('Dezembro'), findsOneWidget);
    expect(find.text('6\u00A0treinos'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(6));
    expect(find.text('Diário'), findsOneWidget);
    // The day's name, what it holds and the tap are one element for VoiceOver.
    final today = tester.getSemantics(find.text('29'));
    expect(
      today,
      isSemantics(
        label: 'terça-feira, 29 de dezembro de 2026\nhoje, treino feito, outros registros',
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  testDash('a day tapped shows its workout by name', (tester) async {
    await pump(tester);
    await tester.tap(find.text('22'));
    await tester.pumpAndSettle();
    expect(find.text('Terça, 22 de dezembro'), findsOneWidget);
    expect(find.text('Peito e tríceps · 52\u00A0min'), findsOneWidget);
    await tester.tap(find.text('23'));
    await tester.pumpAndSettle();
    expect(find.text('Nada registrado.'), findsOneWidget);
  });

  testDash('a long press begins a range, a tap ends it', (tester) async {
    await pump(tester);
    await tester.longPress(find.text('22'));
    await tester.pumpAndSettle();
    // Not ended yet: the day it began on, with its workout.
    expect(find.text('Terça, 22 de dezembro'), findsOneWidget);
    expect(find.text('Peito e tríceps · 52\u00A0min'), findsOneWidget);
    await tester.tap(find.text('24'));
    await tester.pumpAndSettle();
    expect(find.text('Ter., 22 de dez. – Qui., 24 de dez.'), findsOneWidget);
    // Both ends count; the 17th and the 28th don't.
    expect(find.text('Peito e tríceps · 52\u00A0min'), findsOneWidget);
    expect(find.text('Pernas · 1h\u00A01min'), findsOneWidget);
    expect(find.textContaining('Costas'), findsNothing);
  });

  testDash('the arrows and a swipe change the month and its count', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Próximo mês'));
    await tester.pumpAndSettle();
    expect(find.text('Janeiro de 2027'), findsOneWidget);
    expect(find.text('0\u00A0treinos'), findsOneWidget);
    await tester.fling(find.text('14'), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Dezembro'), findsOneWidget);
    expect(find.text('6\u00A0treinos'), findsOneWidget);
    for (var i = 0; i < 15; i++) {
      await tester.tap(find.byTooltip('Próximo mês'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Dezembro de 2027'), findsOneWidget); // the calendar's last month
  });

  // What upstream's calendar_test.dart checks through its own labels (known_failures.txt).
  Future<void> pumpWith(
    WidgetTester tester, {
    Stream<List<WorkoutSession>>? sessions,
    Map<String, List<MeasurementBucket>> buckets = const {},
    String? timeZone = zone,
    bool metric = true,
    bool routines = true,
  }) => pumpDash(
    tester,
    cards: [DashboardWidget.calendar],
    overrides: dashOverrides(
      sessions: sessions ?? Stream.value(const []),
      buckets: buckets,
      timeZone: timeZone,
      metric: metric,
      routines: routines ? null : () => StubRoutines([]),
    ),
  );

  testDash("workouts of no routine, or of one that's gone, stay; each once", (tester) async {
    final free = dashSession(0, peito, minutes: 30);
    for (final id in [null, 99]) {
      await tester.pumpWidget(const SizedBox());
      await pumpWith(
        tester,
        routines: false,
        sessions: Stream.value([free.copyWith(routineId: id)]),
      );
      expect(find.text('Treino'), findsOneWidget);
      expect(find.text('30\u00A0min'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    await pumpWith(
      tester,
      sessions: Stream.value([free.copyWith(routineId: null), dashSession(0, pernas)]),
    );
    expect(find.text('Treino'), findsNWidgets(2));
    expect(find.text('2\u00A0treinos'), findsOneWidget);
  });

  testDash('it follows the sessions while open', (tester) async {
    final sessions = StreamController<List<WorkoutSession>>();
    addTearDown(() => unawaited(sessions.close()));
    sessions.add([dashSession(0, peito)]);
    await pumpWith(tester, sessions: sessions.stream);
    expect(find.text('Treino'), findsOneWidget);
    sessions.add([dashSession(0, peito).copyWith(routineId: null), dashSession(0, pernas)]);
    await tester.pumpAndSettle();
    expect(find.text('Treino'), findsNWidgets(2));
  });

  testDash("a workout is on the owner's day; without a zone on the device's", (tester) async {
    // 22:00 on the 28th in São Paulo.
    final late = dashSession(0, peito).copyWith(
      datetimeStart: DateTime.utc(2026, 12, 29, 1),
      datetimeEnd: DateTime.utc(2026, 12, 29, 2),
    );
    await pumpWith(tester, sessions: Stream.value([late]));
    expect(find.text('Treino'), findsNothing);
    await tester.tap(find.text('28'));
    await tester.pumpAndSettle();
    expect(find.text('Treino'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final noon = late.copyWith(datetimeStart: DateTime(2026, 12, 29, 12), datetimeEnd: null);
    await pumpWith(tester, sessions: Stream.value([noon]), timeZone: null);
    expect(find.text('Treino'), findsOneWidget);
  });

  testDash('weight in the profile unit, a measurement in its own, the diary in kcal', (
    tester,
  ) async {
    MeasurementBucket day(num v) => MeasurementBucket(
      start: DateTime(2026, 12, 29),
      unit: null,
      count: 1,
      sum: v,
      min: v,
      max: v,
    );
    await pumpWith(
      tester,
      metric: false,
      buckets: {
        testBodyWeightCategoryId: [day(80)],
        cintura: [day(84.5)],
      },
    );
    for (final (label, value) in [
      ('Peso', '176,37 lb'),
      ('Cintura', '84,5 cm'),
      ('Diário', '1.448 kcal'),
    ]) {
      expect(find.text(label), findsOneWidget);
      expect(find.text(value), findsOneWidget);
    }
  });

  testDash('a range only begun shows what that day holds', (tester) async {
    await pump(tester);
    await tester.longPress(find.text('29'));
    await tester.pumpAndSettle();
    expect(find.text('1.448 kcal'), findsOneWidget);
    expect(find.text('Nada registrado.'), findsNothing);
  });
}
