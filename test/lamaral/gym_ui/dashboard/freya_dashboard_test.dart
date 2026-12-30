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
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/settings_dashboard_widgets_screen.dart';
import 'package:wger/core/widgets/dashboard/calendar.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dashboard.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_metric_cards.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/reminders/settings.dart';

import '../../../helpers/pump_app.dart';
import '../../../screenshots/screenshots_01_dashboard.dart';
import '../../reminders/helpers.dart' hide routine;
import '../freya_a11y.dart';
import 'dash_fixture.dart';

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testDash('the title, the date and the two buttons with names', (tester) async {
    await pumpDash(tester);
    expect(find.text(freyaDashboardTitle), findsOneWidget);
    expect(find.text('Terça, 29 de dezembro'), findsNWidgets(2)); // the page and the calendar's day
    final settings = find.widgetWithIcon(IconButton, Icons.settings);
    expect(tester.widget<IconButton>(settings).tooltip, isNotEmpty);
    expect(tester.getSize(settings), const Size(44, 44));
    for (final b in tester.widgetList<IconButton>(find.byType(IconButton)).take(2)) {
      expect(b.tooltip, isNotEmpty);
    }
    // The card settings have their own row at the end.
    expect(find.byIcon(Icons.widgets_outlined), findsNothing);
  });

  testDash("the user's order and hidden cards are kept", (tester) async {
    await pumpDash(
      tester,
      cards: [DashboardWidget.weight, DashboardWidget.calendar, DashboardWidget.routines],
      height: 3000,
    );
    final tops = [
      for (final t in [
        FreyaWeightCard,
        DashboardCalendarWidget,
        FreyaTodayCard,
        FreyaWeekCard,
      ])
        tester.getTopLeft(find.byType(t)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(tops.toSet(), hasLength(4));
    expect(find.byType(FreyaFoodCard), findsNothing);
    expect(find.byType(FreyaTrophiesCard), findsNothing);
  });

  testDash('the last row opens the card settings', (tester) async {
    final dash = await pumpDash(tester, height: 3000);
    await tester.tap(find.text('Organizar'));
    await tester.pumpAndSettle();
    expect(dash.pushed.single.name, ConfigureDashboardWidgetsScreen.routeName);
  });

  /// The page on a clock the test moves.
  Future<void> onClock(
    WidgetTester tester,
    Future<void> Function(void Function(DateTime) moveTo) body, {
    List<WorkoutSession>? sessions,
  }) async {
    var now = dashNow;
    await withClock(Clock(() => now), () async {
      await pumpDash(
        tester,
        height: 3200,
        overrides: dashOverrides(
          sessions: Stream.value(sessions ?? dashSessions),
          today: () => ComputedToday(() => ownerToday(zone)),
        ),
      );
      await body((to) => now = to);
    });
  }

  Future<void> resume(WidgetTester tester) async {
    const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
  }

  for (final how in ['resumed', 'left open']) {
    testDash('$how on the next day, all of the page is about that day', (tester) async {
      await onClock(tester, (moveTo) async {
        expect(find.text('1.448 /\u00A02.400\u00A0kcal'), findsOneWidget);
        expect(find.text('ontem'), findsNothing);
        expect(find.text('hoje'), findsNothing, reason: 'the page is about today');
        moveTo(dashNow.add(const Duration(days: 1)));
        if (how == 'resumed') {
          await resume(tester);
        } else {
          await tester.pump(const Duration(minutes: 1));
          await tester.pumpAndSettle();
        }
        expect(find.text('Quarta, 30 de dezembro'), findsNWidgets(2)); // the page, the calendar
        expect(find.text('Dia de descanso'), findsOneWidget);
        expect(find.text('0 /\u00A02.400\u00A0kcal'), findsOneWidget);
        expect(find.text('hoje'), findsNothing);
        expect(find.text('ontem'), findsWidgets);
      });
    });

    testDash('$how, a workout open for more than five hours is not open', (tester) async {
      await onClock(
        tester,
        sessions: [dashSession(0, peito, sets: 7, open: true)],
        (moveTo) async {
          expect(find.text('Treino aberto'), findsOneWidget);
          moveTo(dashNow.add(const Duration(hours: 6)));
          if (how == 'resumed') {
            await resume(tester);
          } else {
            await tester.pump(const Duration(minutes: 1));
            await tester.pumpAndSettle();
          }
          expect(find.text('Treino aberto'), findsNothing);
          expect(find.bySemanticsLabel(RegExp('^Treino de hoje feito')), findsOneWidget);
        },
      );
    });
  }

  // Every size and mode: nothing overflows (a test fails on an overflow), and every target is large enough.
  for (final (width, scale) in [(393.0, 1.0), (375.0, 1.35), (375.0, 2.0), (320.0, 3.1)]) {
    for (final dark in [true, false]) {
      testDash('fits ${width.toInt()} pt at ${scale}x (${dark ? 'dark' : 'light'})', (
        tester,
      ) async {
        await seedTrainingDays(tester, {1, 3, 5}, since: dashDay(-20));
        for (final sessions in [
          dashSessions,
          [dashSession(0, peito), ...dashSessions.skip(1)],
          [dashSession(0, peito, open: true, sets: 7)],
        ]) {
          await tester.pumpWidget(const SizedBox());
          await pumpDash(
            tester,
            width: width,
            height: 9000,
            textScale: scale,
            dark: dark,
            overrides: dashOverrides(sessions: Stream.value(sessions)),
          );
          expect(tester.takeException(), isNull);
          // Seven days can't be 44 pt each on the narrowest screen.
          if (width > 320) {
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          }
        }
      });
    }
  }

  testWidgets('the app shows it in the first tab, and every tab its name', (tester) async {
    setTestViewSize(tester, const Size(393, 852));
    await tester.pumpWidget(createDashboardScreen(locale: ptBr));
    await tester.pump();
    // Before the saved arrangement is read there are cards already.
    expect(find.byType(FreyaTodayCard), findsOneWidget);
    expect(find.byType(FreyaFoodCard), findsOneWidget);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(FreyaDashboard), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysShow);
    expect((bar.destinations.first as NavigationDestination).label, freyaDashboardTitle);
  });

  testDash('every button that is only an icon has a Portuguese name, said once, and 44 pt', (
    tester,
  ) async {
    await pumpDash(tester, height: 3000);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(
      tappableNames(tester),
      containsAll([
        'Conectando',
        'Configurações',
        'Registrar Peso',
        'Registrar Cintura',
        'Mês anterior',
        'Próximo mês',
      ]),
    );
    await tester.tap(find.text('Outro treino'));
    await tester.pumpAndSettle();
    expect(
      tappableNames(tester),
      containsAll(['Fechar', 'Começar Costas e bíceps', 'Começar Pernas']),
    );
    semantics.dispose();
    await expectTouchable(tester, reason: 'the list of workouts');
  });

  testDash('the cloud button has a Portuguese name in every state', (tester) async {
    await pumpDash(tester);
    final context = tester.element(find.byType(FreyaDashboard));
    final i = AppLocalizations.of(context);
    expect(
      [
        i.syncStatusConnected,
        i.syncStatusConnecting,
        i.syncStatusDisconnected,
        i.syncStatusUploading,
        i.syncStatusDownloading,
        i.syncStatusSyncing,
        i.syncStatusError,
      ].map((l) => freyaSyncName(context, l)),
      [
        'Sincronizado',
        'Conectando',
        'Sem conexão',
        'Enviando',
        'Recebendo',
        'Sincronizando',
        'Erro de sincronização',
      ],
    );
  });

  testDash('what is only a number on screen is a sentence for VoiceOver', (tester) async {
    await pumpDash(tester, height: 3000);
    for (final said in [
      'ver todas, 4',
      '2.ganhos',
      '1.448 de 2.400.kcal',
      'última vez 52 minutos',
    ]) {
      expect(find.bySemanticsLabel(RegExp(said)), findsOneWidget, reason: said);
    }
  });

  testDash('everything that can be tapped has a name', (tester) async {
    // Without the calendar: its package leaves the blank days before the 1st tappable (they do nothing).
    await pumpDash(
      tester,
      cards: [...allCards]..remove(DashboardWidget.calendar),
      height: 3000,
    );
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  });

  testDash('without any data every card says what to do', (tester) async {
    final dash = await pumpDash(
      tester,
      height: 3000,
      overrides: dashOverrides(
        routines: () => StubRoutines([]),
        sessions: Stream.value([]),
        nutrition: () => Stream.value(const NutritionState()),
        categories: [dashCategories.first],
        entries: {},
        trophies: [],
      ),
    );
    for (final (button, title) in [
      ('Nova rotina', 'Nenhuma rotina ativa'),
      ('Novo plano', 'Nenhum plano ativo.'),
      ('Registrar peso', 'Nenhum registro ainda.'),
      ('Nova medida', 'Nenhuma medida ainda.'),
    ]) {
      expect(find.text(title), findsOneWidget);
      dash.pushed.clear();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(dash.pushed.single.name, FormScreen.routeName, reason: button);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
    }
    expect(find.text('Nenhum troféu ainda.'), findsOneWidget);
    expect(find.text('0\u00A0treinos'), findsNWidgets(2)); // the week and the month
  });
}
