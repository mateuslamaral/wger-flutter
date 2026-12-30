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

// Gym mode's stored rest (80_watch WS patches + lib/lamaral/watch/stored_rest.dart), on the patched tree.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/watch/stored_rest.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../features/routines/notifications/workout_notification_controller_test.mocks.dart';
import '../../helpers/in_memory_drift.dart';
import '../../helpers/pump_app.dart';

SetConfigData _config(int entry, Exercise exercise, {num? rest = 90}) => SetConfigData(
  exerciseId: exercise.id,
  exercise: exercise,
  slotEntryId: entry,
  nrOfSets: 1,
  repetitions: 8,
  repetitionsUnit: testRepetitionUnits.first,
  weight: 40,
  weightUnit: testWeightUnits.first,
  restTime: rest,
  textRepr: '8x40kg',
);

/// One slot holding [configs], in gym mode's order (a superset when more than one entry, unless [superset] says).
Routine _routine(List<SetConfigData> configs, {bool? superset}) => getTestRoutine()
  ..dayDataGym = [
    DayData(
      iteration: 1,
      date: DateTime(2024, 11, 1),
      day: Day(id: 1, routineId: 1, name: 'Rest day'),
      slots: [
        SlotData(
          isSuperset: superset ?? configs.map((c) => c.slotEntryId).toSet().length > 1,
          exerciseIds: configs.map((c) => c.exerciseId).toSet().toList(),
          setConfigs: configs,
        ),
      ],
    ),
  ];

/// In-memory prefs whose read of the saved rest waits for [gate] while it is set.
final class _GatedPrefs extends InMemorySharedPreferencesAsync {
  _GatedPrefs() : super.empty();

  Completer<void>? gate;

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) async {
    if (key == freyaStoredRestKey && gate != null) {
      await gate!.future;
    }
    return super.getString(key, options);
  }
}

void main() {
  final exercises = getTestExercises();
  final t0 = DateTime.utc(2026, 12, 29, 18);
  late ProviderContainer container;
  late GymStateNotifier notifier;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    container = ProviderContainer.test();
    notifier = container.read(gymStateProvider.notifier);
  });

  void start(
    List<SetConfigData> configs, {
    bool timerPages = true,
    bool countdown = false,
    bool? superset,
  }) {
    notifier.state = notifier.state.copyWith(
      showExercisePages: false,
      showTimerPages: timerPages,
      useCountdownBetweenSets: countdown,
      countdownDuration: 120,
      dayId: 1,
      iteration: 1,
      routine: _routine(configs, superset: superset),
      isInitialized: true,
    );
    notifier.calculatePages();
  }

  /// Logs the set on [key] as new (a fresh row) at [at].
  void log(String key, DateTime at, {String id = 'row'}) => withClock(
    Clock.fixed(at),
    () => notifier.markSlotPageAsDone(
      key,
      isDone: true,
      log: Log(id: '$id-$key', exerciseId: 1, date: at),
    ),
  );

  List<String> keys() => [for (final p in notifier.state.pages[1].slotPages) p.key];

  group('the round rule (shared with the watch)', () {
    test('no rest and no timer page between members of one superset round', () {
      start([
        _config(1, exercises[0]),
        _config(2, exercises[1]),
        _config(1, exercises[0]),
        _config(2, exercises[1]),
      ]);
      expect(keys(), ['log:1:1', 'log:2:1', 'timer:2:1', 'log:1:2', 'log:2:2', 'timer:2:2']);
      log('log:1:1', t0);
      expect(notifier.state.freyaRest, isNull, reason: 'the round goes on: B next');
      log('log:2:1', t0);
      expect(notifier.state.freyaRest?.setKey, '2:1', reason: 'after the round');
    });

    test('a round logged out of order rests, as on the watch', () {
      start([
        _config(1, exercises[0]),
        _config(2, exercises[1]),
        _config(1, exercises[0]),
        _config(2, exercises[1]),
      ]);
      log('log:2:1', t0);
      log('log:1:1', t0.add(const Duration(seconds: 30)));
      expect(
        notifier.state.freyaRest?.setKey,
        '1:1',
        reason: 'B already logged: the round is over',
      );
    });

    test('gym mode opened again (pages kept, the routine loaded anew) still sees the round', () {
      List<SetConfigData> round() => [
        _config(1, exercises[0]),
        _config(2, exercises[1]),
        _config(1, exercises[0]),
        _config(2, exercises[1]),
      ];
      start(round());
      // open() resuming the workout: a fresh copy of the routine, the old pages (and their config objects) stay
      notifier.state = notifier.state.copyWith(routine: _routine(round()));
      log('log:1:1', t0);
      expect(notifier.state.freyaRest, isNull, reason: 'B next, inside the round');
    });

    test('an uneven superset: the extra set of one exercise rests as usual', () {
      final a = _config(1, exercises[0]);
      final b = _config(2, exercises[1]);
      final a2 = _config(1, exercises[0]);
      SlotData slot(List<SetConfigData> c, {bool superset = true}) =>
          SlotData(isSuperset: superset, exerciseIds: const [], setConfigs: c);
      expect(freyaRoundContinues(slot([a, b, a2]), a), isTrue);
      expect(freyaRoundContinues(slot([a, b, a2]), b), isFalse);
      expect(freyaRoundContinues(slot([a, b, a2]), a2), isFalse);
      final c = _config(1, exercises[0]);
      final c2 = _config(1, exercises[0]);
      expect(
        freyaRoundContinues(slot([c, c2]), c),
        isFalse,
        reason: 'no superset: the same exercise again',
      );
    });
  });

  test('two entries in a slot that is not a superset keep their rest, as on the watch', () {
    // e.g. the same exercise twice (warm-up entry, then work sets): not a round (Session.swift restSeconds)
    start([_config(1, exercises[0]), _config(2, exercises[0])], superset: false);
    expect(keys(), ['log:1:1', 'timer:1:1', 'log:2:1', 'timer:2:1']);
    log('log:1:1', t0);
    expect(notifier.state.freyaRest?.setKey, '1:1');
  });

  group('the stored rest', () {
    test('a new set starts it under the shared rule, readable on any page', () {
      start([_config(1, exercises[0], rest: 90), _config(1, exercises[0], rest: 90)]);
      log('log:1:1', t0);
      final r = notifier.state.freyaRest!;
      expect(
        (r.setKey, r.endsAt.isAtSameMomentAs(t0.add(const Duration(seconds: 90)))),
        ('1:1', true),
      );
      // On the next set's log page, not on a timer page: the rest still holds.
      notifier.state = notifier.state.copyWith(currentPage: notifier.state.pageIndexOf('log:1:2'));
      expect(notifier.state.restStartedAt!.isAtSameMomentAs(t0), isTrue);
      expect(
        notifier.state.restEndsAt!.isAtSameMomentAs(t0.add(const Duration(seconds: 90))),
        isTrue,
      );
    });

    test(
      'rest 0 is no rest (drop sets); nothing planned uses the countdown only when it is on',
      () {
        start([_config(1, exercises[0], rest: 0), _config(1, exercises[0], rest: null)]);
        log('log:1:1', t0);
        expect(notifier.state.freyaRest, isNull);
        log('log:1:2', t0);
        expect(notifier.state.freyaRest, isNull, reason: 'countdown off');
        start([_config(1, exercises[0], rest: null)], countdown: true);
        log('log:1:1', t0, id: 'other');
        expect(notifier.state.freyaRest!.total, const Duration(seconds: 120));
      },
    );

    test('with timer pages off there is still a rest', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])], timerPages: false);
      expect(keys().where((k) => k.startsWith('timer:')), isEmpty);
      log('log:1:1', t0);
      expect(notifier.state.restEndsAt, isNotNull);
    });

    test('a correction keeps the rest; the next new set replaces it', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0);
      final first = notifier.state.freyaRest;
      log('log:1:1', t0.add(const Duration(seconds: 20)));
      expect(notifier.state.freyaRest, first, reason: 'same row: a correction');
      log('log:1:2', t0.add(const Duration(seconds: 40)));
      expect(notifier.state.freyaRest!.setKey, '1:2');
    });

    test('+30 s and Pular act on the stored rest from any page', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0);
      notifier.state = notifier.state.copyWith(currentPage: notifier.state.pageIndexOf('log:1:2'));
      withClock(
        Clock.fixed(t0.add(const Duration(seconds: 10))),
        () => notifier.extendRest(const Duration(seconds: 30)),
      );
      expect(
        notifier.state.restEndsAt!.isAtSameMomentAs(t0.add(const Duration(seconds: 120))),
        isTrue,
      );
      // After its end, +30 s counts from now.
      withClock(
        Clock.fixed(t0.add(const Duration(seconds: 200))),
        () => notifier.extendRest(const Duration(seconds: 30)),
      );
      expect(
        notifier.state.restEndsAt!.isAtSameMomentAs(t0.add(const Duration(seconds: 230))),
        isTrue,
      );
      withClock(Clock.fixed(t0.add(const Duration(seconds: 210))), notifier.skipRest);
      expect(notifier.state.freyaRest, isNull);
      expect(
        notifier.state.currentPage,
        notifier.state.pageIndexOf('log:1:2'),
        reason: 'Pular off a timer page stays',
      );
      final pageStart = notifier.state.progressOf('timer:1:1').timerStartedAt!;
      expect(
        pageStart
            .add(const Duration(seconds: 90))
            .isAtSameMomentAs(t0.add(const Duration(seconds: 210))),
        isTrue,
        reason: "Pular also ends the rest's own countdown page",
      );
    });

    test(
      'Pular on its countdown page ends that page: back on it, it is over and nothing comes back',
      () {
        start([_config(1, exercises[0]), _config(1, exercises[0])]);
        log('log:1:1', t0);
        notifier.state = notifier.state.copyWith(
          currentPage: notifier.state.pageIndexOf('timer:1:1'),
        );
        withClock(Clock.fixed(t0.add(const Duration(seconds: 10))), notifier.skipRest);
        expect(
          notifier.state.currentPage,
          notifier.state.pageIndexOf('log:1:2'),
          reason: 'moves on',
        );
        expect(notifier.state.freyaRest, isNull);
        withClock(
          Clock.fixed(t0.add(const Duration(seconds: 20))),
          () => notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:1')!),
        );
        expect(
          notifier.state.freyaRest,
          isNull,
          reason: 'the skipped countdown is not stored again',
        );
        expect(notifier.state.restEndsAt!.isAfter(t0.add(const Duration(seconds: 20))), isFalse);
      },
    );

    test('Pular on a countdown page reached by swiping (no logged set) ends it too', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      withClock(
        Clock.fixed(t0),
        () => notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:1')!),
      );
      expect(notifier.state.freyaRest?.setKey, '1:1');
      withClock(Clock.fixed(t0.add(const Duration(seconds: 5))), notifier.skipRest);
      withClock(
        Clock.fixed(t0.add(const Duration(seconds: 6))),
        () => notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:1')!),
      );
      expect(notifier.state.freyaRest, isNull);
      expect(notifier.state.restEndsAt!.isAfter(t0.add(const Duration(seconds: 6))), isFalse);
    });

    test('a running rest is kept when another countdown page is reached', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', clock.now());
      notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:2')!);
      expect(notifier.state.freyaRest?.setKey, '1:1');
    });

    test('+30 s on its own timer page moves that page too', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0);
      withClock(
        Clock.fixed(t0.add(const Duration(seconds: 10))),
        () => notifier.extendRest(const Duration(seconds: 30)),
      );
      final page = notifier.state.progressOf('timer:1:1').timerStartedAt!;
      expect(
        page.add(const Duration(seconds: 90)).isAtSameMomentAs(notifier.state.freyaRest!.endsAt),
        isTrue,
      );
    });

    test('saved with the workout, and only loaded back for that workout', () async {
      start([_config(1, exercises[0])]);
      log('log:1:1', t0);
      await pumpEventQueue();
      expect(await PreferenceHelper.asyncPref.getString(freyaStoredRestKey), isNotNull);
      expect(await freyaLoadRest(notifier.state.workoutStart), notifier.state.freyaRest);
      expect(
        await freyaLoadRest(notifier.state.workoutStart.add(const Duration(minutes: 1))),
        isNull,
      );
      notifier.skipRest();
      await pumpEventQueue();
      expect(
        await PreferenceHelper.asyncPref.getString(freyaStoredRestKey),
        isNull,
        reason: 'Pular clears it',
      );
    });

    test('loading the saved rest keeps what changed meanwhile', () async {
      final prefs = _GatedPrefs();
      SharedPreferencesAsyncPlatform.instance = prefs;
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      // A rest from the countdown page (no logged row, so no log to read back on restoring)
      notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:1')!);
      await pumpEventQueue();
      final saved = notifier.state.freyaRest;
      expect(saved, isNotNull);
      // Gym mode opened again from scratch: it restores the saved workout, the rest last.
      final reopened = ProviderContainer.test();
      reopened.listen(gymStateProvider, (_, _) {}); // kept alive across the awaits
      final n2 = reopened.read(gymStateProvider.notifier);
      prefs.gate = Completer<void>();
      final opening = n2.open(_routine([_config(1, exercises[0]), _config(1, exercises[0])]), 1, 1);
      await pumpEventQueue();
      n2.state = n2.state.copyWith(countdownDuration: 77);
      prefs.gate!.complete();
      await opening;
      expect(
        (n2.state.countdownDuration, n2.state.freyaRest),
        (const Duration(seconds: 77), saved),
      );
    });
  });

  test(
    'finishing the workout leaves no rest and no progress behind, even right after a log',
    () async {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0); // its save is still running when the workout ends
      notifier.clear();
      expect(notifier.state.freyaRest, isNull);
      await pumpEventQueue();
      expect(await PreferenceHelper.asyncPref.getString(freyaStoredRestKey), isNull);
      expect(await PreferenceHelper.asyncPref.getString(PREFS_WORKOUT_PROGRESS), isNull);
    },
  );

  test('a fresh workout (initData resets) starts without the last rest', () {
    start([_config(1, exercises[0]), _config(1, exercises[0])]);
    log('log:1:1', t0);
    notifier.state = notifier.state.copyWith(validUntil: t0);
    withClock(
      Clock.fixed(t0.add(const Duration(minutes: 1))),
      () => notifier.initData(notifier.state.routine, 1, 1),
    );
    expect(notifier.state.freyaRest, isNull);
  });

  group('FreyaRestAlarm, the one rest-end vibration', () {
    late List<MethodCall> haptics;

    setUp(() => haptics = []);

    Future<void> pumpAlarm(WidgetTester tester) async {
      if (!notifier.state.isInitialized) {
        start([_config(1, exercises[0])]);
      }
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
        call,
      ) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call);
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpApp(
        tester,
        const FreyaRestAlarm(child: SizedBox()),
        container: container,
        size: const Size(400, 800),
        settle: false,
      );
    }

    void setRest(DateTime start, {int seconds = 90}) => notifier.state = freyaWithRest(
      notifier.state,
      FreyaStoredRest(
        setKey: '1:1',
        startedAt: start,
        total: Duration(seconds: seconds),
      ),
    );

    testWidgets('vibrates once at the end, whatever page is shown; again for an extended end', (
      tester,
    ) async {
      await pumpAlarm(tester);
      setRest(clock.now());
      await tester.pump();
      await tester.pump(const Duration(seconds: 89));
      expect(haptics, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(haptics, hasLength(1));
      await tester.pump(const Duration(seconds: 30));
      expect(haptics, hasLength(1), reason: 'once per end');
      notifier.extendRest(const Duration(seconds: 30));
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      expect(haptics, hasLength(2), reason: '+30 s after the end: a new end alerts again');
    });

    testWidgets('a countdown page reached by swiping, without a logged set, alerts too', (
      tester,
    ) async {
      start([_config(1, exercises[0], rest: 60), _config(1, exercises[0])]);
      await pumpAlarm(tester);
      notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:1')!);
      await tester.pump();
      expect(notifier.state.freyaRest?.setKey, '1:1', reason: 'the countdown became the rest');
      await tester.pump(const Duration(seconds: 59));
      expect(haptics, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(haptics, hasLength(1));
    });

    testWidgets(
      'an old rest, over, does not hide a countdown reached by swiping; +30 s moves that one',
      (
        tester,
      ) async {
        start([
          _config(1, exercises[0], rest: 30),
          _config(1, exercises[0], rest: 60),
          _config(1, exercises[0]),
        ]);
        await pumpAlarm(tester);
        log('log:1:1', clock.now());
        await tester.pump();
        await tester.pump(const Duration(seconds: 31));
        expect(haptics, hasLength(1), reason: 'the logged rest ended');
        // Past set 2 without logging it, to its countdown.
        notifier.setCurrentPage(notifier.state.pageIndexOf('timer:1:2')!);
        await tester.pump();
        expect(notifier.state.freyaRest?.setKey, '1:2');
        await tester.pump(const Duration(seconds: 10));
        notifier.extendRest(const Duration(seconds: 30));
        await tester.pump();
        final page = notifier.state.progressOf('timer:1:2').timerStartedAt!;
        expect(
          page.add(const Duration(seconds: 60)).isAtSameMomentAs(notifier.state.restEndsAt!),
          isTrue,
          reason: '+30 s moved this countdown, and its page with it',
        );
        await tester.pump(const Duration(seconds: 79));
        expect(haptics, hasLength(1));
        await tester.pump(const Duration(seconds: 2));
        expect(haptics, hasLength(2), reason: 'its end alerts');
      },
    );

    testWidgets('a rest already over when gym mode opens does not buzz late', (tester) async {
      start([_config(1, exercises[0])]);
      setRest(clock.now().subtract(const Duration(seconds: 200)));
      await pumpAlarm(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(haptics, isEmpty);
    });

    testWidgets('Pular before the end: no vibration; alerts off: none either', (tester) async {
      await pumpAlarm(tester);
      setRest(clock.now());
      await tester.pump();
      notifier.skipRest();
      await tester.pump(const Duration(seconds: 100));
      expect(haptics, isEmpty);
      notifier.state = notifier.state.copyWith(alertOnCountdownEnd: false);
      setRest(clock.now());
      await tester.pump();
      await tester.pump(const Duration(seconds: 100));
      expect(haptics, isEmpty);
    });
  });

  group('the notification follows the stored rest (80_watch WN)', () {
    final i18n = lookupAppLocalizations(const Locale('en'));
    WorkoutNotificationTarget notification(DateTime now, {bool withControls = true}) =>
        buildWorkoutNotification(
          notifier.state,
          now: now,
          i18n: i18n,
          languageCode: 'en',
          withControls: withControls,
        );

    void onPage(String key) =>
        notifier.state = notifier.state.copyWith(currentPage: notifier.state.pageIndexOf(key));

    test(
      'off its countdown page: the alarm at its end, named by restEndsAt, the set on screen next',
      () {
        start([_config(1, exercises[0]), _config(1, exercises[0])], timerPages: false);
        log('log:1:1', t0);
        onPage('log:1:2');
        final end = t0.add(const Duration(seconds: 90));
        final n = notification(t0.add(const Duration(seconds: 10)));
        expect(n.alarm!.at.isAtSameMomentAs(end), isTrue);
        expect(n.alarm!.payload.restEndsAt, end.millisecondsSinceEpoch);
        expect(n.alarm!.payload.logSlotKey, 'log:1:2');
        expect(n.alarm!.canLogSet, isTrue);
        expect(n.controls!.canSkipRest, isTrue);
        expect(n.controls!.chronometerAt!.isAtSameMomentAs(end), isTrue);
        expect(n.controls!.chronometerCountsDown, isTrue);
        final quiet = notification(t0.add(const Duration(seconds: 10)), withControls: false);
        expect(quiet.alarm, isNotNull, reason: 'the alert at the end is on');
        expect(quiet.controls, isNull);
      },
    );

    test('off its page on an overview: the alarm without a set to log', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      notifier.state = notifier.state.copyWith(showExercisePages: true);
      notifier.calculatePages();
      log('log:1:1', t0);
      final overview = notifier.state.pages[1].slotPages.firstWhere(
        (p) => p.type == SlotPageType.exerciseOverview,
      );
      notifier.state = notifier.state.copyWith(currentPage: overview.pageIndex);
      final n = notification(t0.add(const Duration(seconds: 10)));
      expect(n.alarm!.payload.logSlotKey, isNull);
      expect(n.alarm!.canLogSet, isFalse);
      expect(n.alarm!.payload.restEndsAt, isNotNull);
    });

    test('once it is over, the set on screen as before', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])], timerPages: false);
      log('log:1:1', t0);
      onPage('log:1:2');
      final n = notification(t0.add(const Duration(seconds: 91)));
      expect(n.alarm, isNull);
      expect(n.controls!.payload.logSlotKey, 'log:1:2');
      expect(n.controls!.canSkipRest, isFalse);
    });

    test('on its countdown page the payload names the rest too', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0);
      onPage('timer:1:1');
      final n = notification(t0.add(const Duration(seconds: 10)));
      expect(n.alarm!.payload.restSlotKey, 'timer:1:1');
      expect(n.alarm!.payload.restEndsAt, notifier.state.freyaRest!.endsAtMillis);
    });

    test('the payload keeps restEndsAt; an older one without it decodes as before', () {
      final p = WorkoutNotificationPayload(
        routineId: 1,
        dayId: 1,
        iteration: 1,
        workoutStart: t0,
        restSlotKey: 'timer:1:1',
        restEndsAt: 1798567290000,
      );
      expect(WorkoutNotificationPayload.decode(p.encode()), p);
      final old = WorkoutNotificationPayload.decode(
        '{"routineId":1,"dayId":1,"iteration":1,"workoutStart":"2026-12-29T18:00:00.000Z",'
        '"logSlotKey":null,"restSlotKey":"timer:1:1"}',
      );
      expect(old!.restEndsAt, isNull);
      expect(old.restSlotKey, 'timer:1:1');
    });

    test('+30 s and Pular act only on the rest the payload names, on any page', () {
      start([_config(1, exercises[0]), _config(1, exercises[0])]);
      log('log:1:1', t0);
      onPage('log:1:2');
      WorkoutNotificationPayload named(int? end, {String? page}) => WorkoutNotificationPayload(
        routineId: 1,
        dayId: 1,
        iteration: 1,
        workoutStart: t0,
        restSlotKey: page,
        restEndsAt: end,
      );
      final end = notifier.state.freyaRest!.endsAtMillis;
      expect(freyaActsOnRest(notifier.state, named(end)), isTrue, reason: 'off its page');
      expect(freyaActsOnRest(notifier.state, named(end - 30000)), isFalse, reason: 'an older rest');
      expect(freyaActsOnRest(notifier.state, named(null, page: 'timer:1:1')), isFalse);
      onPage('timer:1:1');
      expect(
        freyaActsOnRest(notifier.state, named(null, page: 'timer:1:1')),
        isTrue,
        reason: 'a payload from before restEndsAt: its countdown page',
      );
    });

    test('Pular and +30 s from the notification, off the countdown page', () async {
      final service = MockWorkoutNotificationService();
      when(service.supportsControls).thenReturn(true);
      when(service.cancelAll()).thenAnswer((_) async {});
      when(service.scheduleRestAlarm(any, any)).thenAnswer((_) async {});
      when(service.showControls(any, any)).thenAnswer((_) async {});
      when(service.actionHandled()).thenAnswer((_) async {});
      when(service.initialize(any)).thenAnswer((_) async {});
      // The controller watches the set's earlier logs: an in-memory database, never the real PowerSync one (its
      // delayed open read the provider after the container was disposed, failing the test after it completed).
      final db = await openTestDatabase();
      addTearDown(db.close);
      final c = ProviderContainer.test(
        overrides: [
          workoutNotificationServiceProvider.overrideWithValue(service),
          driftPowerSyncDatabase.overrideWithValue(db),
        ],
      );
      final controller = c.read(workoutNotificationControllerProvider);
      container = c;
      notifier = c.read(gymStateProvider.notifier);
      final now = clock.now();
      start([_config(1, exercises[0]), _config(1, exercises[0])], timerPages: false);
      log('log:1:1', now);
      onPage('log:1:2');
      final rest = notifier.state.freyaRest!;
      String action(int end) => WorkoutNotificationPayload(
        routineId: notifier.state.routine.id!,
        dayId: 1,
        iteration: 1,
        workoutStart: notifier.state.workoutStart,
        restEndsAt: end,
      ).encode();

      await controller.handleAction(
        WORKOUT_NOTIFICATION_ACTION_EXTEND_REST,
        action(rest.endsAtMillis - 1),
      );
      expect(notifier.state.freyaRest, rest, reason: 'a stale +30 s changes nothing');
      await controller.handleAction(
        WORKOUT_NOTIFICATION_ACTION_EXTEND_REST,
        action(rest.endsAtMillis),
      );
      final moved = notifier.state.freyaRest!;
      expect(moved.endsAt.difference(rest.endsAt), const Duration(seconds: 30));
      await controller.handleAction(
        WORKOUT_NOTIFICATION_ACTION_SKIP_REST,
        action(rest.endsAtMillis),
      );
      expect(
        notifier.state.freyaRest,
        moved,
        reason: 'Pular for the old end: the moved rest stays',
      );
      await controller.handleAction(
        WORKOUT_NOTIFICATION_ACTION_SKIP_REST,
        action(moved.endsAtMillis),
      );
      expect(notifier.state.freyaRest, isNull);
      expect(notifier.state.currentPage, notifier.state.pageIndexOf('log:1:2'));
    });
  });
}
