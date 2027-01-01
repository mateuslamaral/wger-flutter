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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/lamaral/gym_ui/freya_past_logs_card.dart';

import '../../helpers/pump_app.dart';
import 'finders.dart';

void main() {
  late List<Log> copied;

  setUp(() => copied = []);

  Log log(String id, num reps, num weight, {num? rir, int daysAgo = 3}) => Log(
    exerciseId: 1,
    repetitions: reps,
    weight: weight,
    rir: rir,
    date: DateTime.now().subtract(Duration(days: daysAgo)),
  )..id = id;

  Future<void> pump(
    WidgetTester t,
    List<Log> logs, {
    Locale locale = const Locale('pt', 'BR'),
    Size? size,
    bool copies = true,
  }) => pumpApp(
    t,
    Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [FreyaPastLogsCard(logs: logs, onCopy: copies ? copied.add : null)],
      ),
    ),
    locale: locale,
    size: size,
  );

  for (final (locale, size, scale, text) in [
    (const Locale('pt', 'BR'), const Size(390, 844), 1.0, r'^10\s×\s62,5\skg\s\(1,5\sRiR\)'),
    (const Locale('en'), const Size(320, 568), 2.0, r'^10\s×\s62\.5\skg\s\(1\.5\sRiR\)'),
  ]) {
    testWidgets(
      "${locale.languageCode} ${scale}x: the last earlier workout, today's sets left out",
      (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(
          t,
          [log('today', 8, 60, daysAgo: 0), log('old', 10, 62.5, rir: 1.5)],
          locale: locale,
          size: size,
        );
        expect(find.textContaining(RegExp(text)), findsOneWidget);
        expect(find.byKey(const ValueKey('freya-past-log-old')), findsNothing, reason: 'closed');
      },
    );
  }

  testWidgets('opened: every set; a tap copies it and says so', (t) async {
    final old = log('old', 10, 62.5);
    await pump(t, [log('today', 8, 60, daysAgo: 0), old], size: const Size(390, 844));
    await t.tap(freyaIcon(Icons.history_rounded));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('freya-past-log-today')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('freya-past-log-old')));
    await t.pump();
    expect(copied, [old]);
    expect(find.textContaining('Dados copiados'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('no onCopy (the numbers locked): opens, a tap copies nothing and says nothing', (
    t,
  ) async {
    await pump(t, [log('old', 10, 62.5)], size: const Size(390, 844), copies: false);
    await t.tap(freyaIcon(Icons.history_rounded));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('freya-past-log-old')));
    await t.pump();
    expect(find.textContaining('Dados copiados'), findsNothing);
    expect(t.widget<ListTile>(find.byKey(const ValueKey('freya-past-log-old'))).onTap, isNull);
  });
}
