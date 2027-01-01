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

// The real gym mode over FakeWger, for the card "daqui pra frente" (sample numbers).

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/keys.dart';
import 'package:wger/core/language.dart';
import 'package:wger/features/exercises/models/translation.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/trophies/providers/trophy_repository.dart';
import 'package:wger/lamaral/gym_ui/freya_begin.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import '../../../../test_data/exercises.dart';
import '../../../features/routines/helpers/routine_form_test_overrides.dart'
    show MockExerciseRepository;
import '../../../features/routines/screens/gym_mode_test.mocks.dart'
    hide MockExerciseRepository, MockUserProfileRepository, MockWorkoutSessionRepository;
import '../../../helpers/pump_app.dart';
import '../finders.dart';
import 'harness.dart';

const _pt = Language(id: 7, shortName: 'pt', fullName: 'Português');

final _names = {4: 'Rosca direta', 5: 'Supino reto', 6: 'Remada baixa', 7: 'Tríceps corda'};

/// Real letters instead of the test font's wide squares, for what depends on the layout. For `setUpAll`.
Future<void> loadRealFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final family in ['Roboto', freyaDisplayFamily]) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      final bytes = File('$dir/Roboto-$weight.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

/// The time in the fake gym; moves on with every set.
DateTime gymNow = DateTime(2026, 4, 15, 18);

void testGym(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      gymNow = DateTime(2026, 4, 15, 18);
      await withClock(Clock(() => gymNow), () => body(t));
    });

class GymHarness {
  GymHarness._(this.t, this.server);

  final WidgetTester t;
  final FakeWger server;
  late ProgressionHarness h;
  final logs = <Log>[];
  final _changed = StreamController<void>.broadcast();

  static const shotKey = Key('shot');

  /// Opens gym mode at the first set of the day (PT-BR unless [locale], iPhone 393 × 852, dark).
  static Future<GymHarness> open(
    WidgetTester t,
    FakeWger server, {
    double textScale = 1,
    Size size = const Size(393, 852),
    bool restPages = true,
    bool dark = true,
    bool online = true,
    Locale locale = const Locale('pt', 'BR'),
  }) async {
    server.singleSets = true;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    t.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    // A Scaffold places its toasts by this one
    t.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    addTearDown(t.view.reset);
    final gym = GymHarness._(t, server).._locale = locale;
    await SharedPreferencesAsync().setBool(PREFS_SHOW_EXERCISES, false);
    await SharedPreferencesAsync().setBool(PREFS_SHOW_TIMER, restPages);
    await gym._start(textScale, dark, online: online);
    return gym;
  }

  Future<void> _start(double textScale, bool dark, {bool online = true}) async {
    final exercises = MockExerciseRepository();
    when(exercises.watchAllDrift()).thenAnswer(
      (_) => Stream.value(
        ExerciseState([
          for (final MapEntry(key: id, value: name) in _names.entries)
            testCurls.copyWith(
              id: id,
              translations: [Translation(name: name, description: '', language: _pt)],
            ),
        ]),
      ),
    );
    final logRepo = MockWorkoutLogRepository();
    when(
      logRepo.watchLogsByExerciseDrift(
        routineId: anyNamed('routineId'),
        exerciseId: anyNamed('exerciseId'),
        since: anyNamed('since'),
      ),
    ).thenAnswer((inv) async* {
      List<Log> now() => [
        for (final l in logs.reversed)
          if (l.exerciseId == inv.namedArguments[#exerciseId]) l,
      ];
      yield now();
      await for (final _ in _changed.stream) {
        yield now();
      }
    });
    when(logRepo.addLocalDrift(any, dayId: anyNamed('dayId'))).thenAnswer((inv) async {
      final log = inv.positionalArguments.first as Log
        ..id = 'log${logs.length + 1}'
        ..sessionId = 's1';
      logs.add(log.copyWith());
      _changed.add(null);
    });
    when(logRepo.updateLocalDrift(any)).thenAnswer((inv) async {
      final log = inv.positionalArguments.first as Log;
      logs[logs.indexWhere((l) => l.id == log.id)] = log.copyWith();
      _changed.add(null);
    });
    when(logRepo.getLogsByIds(any)).thenAnswer(
      (inv) async => [
        for (final l in logs)
          if ((inv.positionalArguments.first as List).contains(l.id)) l,
      ],
    );
    final notif = MockWorkoutNotificationService();
    when(notif.supportsControls).thenReturn(false);
    when(notif.requestPermissions(any)).thenAnswer((_) async {});
    final trophies = MockTrophyRepository();
    when(
      trophies.fetchUserTrophies(
        filterQuery: anyNamed('filterQuery'),
        language: anyNamed('language'),
      ),
    ).thenAnswer((_) async => []);
    h = ProgressionHarness(
      server,
      online: online,
      exercises: exercises,
      extra: [
        workoutLogRepositoryProvider.overrideWithValue(logRepo),
        workoutNotificationServiceProvider.overrideWithValue(notif),
        trophyRepositoryProvider.overrideWithValue(trophies),
      ],
    );
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    // The app's own, so that the messages it shows from anywhere arrive
    _nav = navigatorKey;
    await t.pumpWidget(
      RepaintBoundary(
        key: shotKey,
        child: testApp(
          const SizedBox(),
          container: h.container,
          locale: _locale,
          navigatorKey: _nav,
          scaffoldMessengerKey: scaffoldMessengerKey,
        ),
      ),
    );
    await t.pumpAndSettle();
    _dark = dark;
    await _openGym();
  }

  late GlobalKey<NavigatorState> _nav;
  bool _dark = true;
  Locale _locale = const Locale('pt', 'BR');

  Future<void> _openGym() async {
    unawaited(
      _nav.currentState!.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(arguments: FreyaBeginWorkout(7, 1, 1)),
          builder: (_) => Theme(
            data: freyaTheme(_dark ? Brightness.dark : Brightness.light),
            child: const GymModeScreen(),
          ),
        ),
      ),
    );
    await settle();
  }

  /// Leaves gym mode while the workout goes on, does [meanwhile], and comes back.
  Future<void> leaveAndReturn(Future<void> Function() meanwhile) async {
    _nav.currentState!.pop();
    await settle();
    await meanwhile();
    await _openGym();
  }

  /// The app was closed and opened again, over the same phone and server.
  Future<void> restart() async {
    await close();
    await _start(1, true);
  }

  Future<void> close() async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
    h.container.dispose();
    await t.pump(const Duration(seconds: 1));
  }

  /// Lets requests, streams and animations finish.
  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  GymModeState get state => h.container.read(gymStateProvider);
  Log get draft => h.container.read(gymLogProvider)!;

  /// Does the set on screen with these numbers and goes on, through the real button.
  Future<void> log(num reps, num? weight) async {
    gymNow = gymNow.add(const Duration(seconds: 40));
    final form = h.container.read(gymLogProvider.notifier)..setRepetitions(reps);
    if (weight != null) {
      form.setWeight(weight);
    }
    await t.pump();
    await t.tap(spoken(FreyaTexts(_locale.languageCode == 'pt').saveSet));
    await settle();
    gymNow = gymNow.add(const Duration(seconds: 4));
    await t.pump(const Duration(seconds: 3)); // the snackbar leaves
    await settle();
  }

  /// Taps the button with this name; `~` is a space that doesn't break.
  Future<void> tap(String text) => _tap(spoken(text));

  /// Taps "Atualizar carga: 62,5 kg" by its number.
  Future<void> update(String number) => _tap(find.text(number.replaceAll('~', '\u00A0')));

  Future<void> _tap(Finder it) async {
    if (it.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(it);
      await t.pump();
    }
    await t.tap(it);
    await settle();
  }

  Future<void> skipRest() async {
    gymNow = gymNow.add(const Duration(seconds: 60));
    await tap(FreyaTexts(_locale.languageCode == 'pt').skipRest);
  }

  /// Taps the card's undo, an icon alone.
  Future<void> undo() async {
    await t.tap(find.byTooltip('Desfazer'));
    await settle();
  }

  /// Whether a text on screen, or what VoiceOver says for an icon, contains [part], spaces made plain.
  bool shows(String part) => [...texts, ...spokenTexts(t)].any((s) => s.contains(part));

  /// The update buttons on offer: "Atualizar carga: 62,5 kg".
  List<String> get offers => [
    for (final s in spokenTexts(t))
      if (s.startsWith('Atualizar') && s.contains(': ')) s.split('. ').first,
  ];

  /// Every text on the card and the page, spaces made plain.
  List<String> get texts => [
    for (final w in t.widgetList<RichText>(find.byType(RichText)))
      w.text.toPlainText(includeSemanticsLabels: false).replaceAll('\u00A0', ' '),
  ];
}
