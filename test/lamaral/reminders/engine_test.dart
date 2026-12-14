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

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/database/powersync/powersync.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';
import 'package:wger/lamaral/shared/training_days.dart';

import 'helpers.dart';

/// Monday 2026-12-14 12:00 São Paulo.
final t0 = DateTime.utc(2026, 12, 14, 15);
final today = DateTime.utc(2026, 12, 14);

class _Lang extends Notifier<ReminderLang> {
  @override
  ReminderLang build() => ReminderLang.ptBr;

  // ignore: use_setters_to_change_properties
  void set(ReminderLang l) => state = l;
}

final _lang = NotifierProvider<_Lang, ReminderLang>(_Lang.new);

class _FixedGym extends GymStateNotifier {
  _FixedGym(this._s);

  final GymModeState _s;

  @override
  GymModeState build() => _s;
}

GymModeState openGym() => GymModeState(
  isInitialized: true,
  pages: [
    for (var i = 0; i < 2; i++)
      PageEntry(
        type: PageType.set,
        pageIndex: i,
        key: 'set$i',
        slotPages: [
          SlotPageEntry(
            type: SlotPageType.log,
            pageIndex: i,
            setIndex: 0,
            key: 'log$i',
            setConfigData: SetConfigData(exerciseId: 1, slotEntryId: 1),
          ),
        ],
      ),
  ],
  progress: const {'log0': PageProgress(done: true)},
  routine: routine(42, today, addDays(today, 30)),
  validUntil: t0.add(const Duration(hours: 4)),
);

final _host = Provider<int>((ref) {
  const RemindersModule().start(ref);
  return 0;
});

/// One engine in a container, in fake time.
class Harness {
  Harness(
    this.async, {
    AuthState? auth,
    List<Routine>? routines,
    Map<int, String?>? pending,
    this.platform = true,
    this.life = AppLifecycleState.resumed,
    GymModeState? gym,
    bool startModule = false,
    StubRoutines Function()? routinesStub,
  }) : fake = FakeReminderScheduler(pending: pending) {
    c = ProviderContainer.test(
      overrides: [
        authProvider.overrideWith(() => SettableAuth(auth ?? loggedIn())),
        routinesRiverpodProvider.overrideWith(
          routinesStub ??
              () => StubRoutines(routines ?? [routine(1, addDays(today, -30), addDays(today, 10))]),
        ),
        pendingUploadCountProvider.overrideWith((ref) => counts.stream),
        reminderSchedulerProvider.overrideWithValue(fake),
        ownerTimeZoneProvider.overrideWithValue(null),
        reminderLangProvider.overrideWith((ref) => ref.watch(_lang)),
        if (gym != null) gymStateProvider.overrideWith(() => _FixedGym(gym)),
        remindersEngineProvider.overrideWith((ref) {
          final e = RemindersEngine(
            ref,
            scheduler: fake,
            zone: () async => zone,
            lifecycle: () => life,
            platformSupported: platform,
            listenLifecycle: false,
          );
          ref.onDispose(e.dispose);
          return e;
        }),
      ],
    );
    if (startModule) {
      c.listen(_host, (_, _) {});
    } else {
      c.listen(remindersEngineProvider, (_, _) {});
    }
    settle();
  }

  final FakeAsync async;
  final FakeReminderScheduler fake;
  final bool platform;
  final counts = StreamController<int>.broadcast();
  late final ProviderContainer c;
  AppLifecycleState life;
  ResolvedZone zone = zoneOf('America/Sao_Paulo');

  RemindersEngine get engine => c.read(remindersEngineProvider);

  void settle([Duration d = const Duration(seconds: 3)]) {
    async.flushMicrotasks();
    async.elapse(d);
    async.flushMicrotasks();
  }

  void run(Future<void> Function() f) {
    unawaited(f());
    settle();
  }

  void reset() {
    fake.ops.clear();
    fake.scheduled.clear();
  }

  Future<void> change(ReminderSettings Function(ReminderSettings) u) =>
      c.read(reminderSettingsProvider.notifier).change(u);

  void emit(int count) {
    counts.add(count);
    async.flushMicrotasks();
  }

  List<ReplanReason> get replans => engine.replans;

  StubRoutines get stub => c.read(routinesRiverpodProvider.notifier) as StubRoutines;

  void setAuth(AuthState a) {
    (c.read(authProvider.notifier) as SettableAuth).set(a);
    settle();
  }

  R6Episode episode() {
    R6Episode? e;
    unawaited(c.read(reminderSettingsStoreProvider).r6Episode().then((x) => e = x));
    async.flushMicrotasks();
    return e!;
  }
}

Future<void> Function(FakeAsync) seededWithEpisode(ReminderSettings s, R6Episode e) => (fa) async {
  await seeded(s)(fa);
  await ReminderSettingsStore(SharedPreferencesAsync()).setR6Episode(e);
};

AuthState withStatus(AuthStatus status) => loggedIn().copyWith(status: status);

void engineTest(
  String name,
  Future<void> Function(FakeAsync async) seed,
  void Function(FakeAsync async) body,
) {
  test(name, () async {
    freshPrefs();
    await seed(FakeAsync());
    fakeAsync(body, initialTime: t0);
  });
}

Future<void> Function(FakeAsync) seeded(
  ReminderSettings s, {
  String owner = 'https://a.example|1',
}) => (_) async {
  await seedSettings(s);
  await SharedPreferencesAsync().setString(kPrefOwner, owner);
};

const r8 = ReminderSettings(r8Enabled: true);
const r5r8 = ReminderSettings(r5Enabled: true, r8Enabled: true);

void main() {
  setUpAll(initTz);

  engineTest('E1 logged out', seeded(r8), (async) {
    final h = Harness(async, auth: loggedOut);
    expect(h.fake.scheduled, isEmpty);
    expect(h.fake.mutations, isNotEmpty);
    expect(h.fake.mutations.every((o) => o.startsWith('cancel')), isTrue);
  });

  engineTest('E2 idempotent replan', seeded(r8), (async) {
    final h = Harness(async)..reset();
    h.run(() => h.engine.replan(ReplanReason.resumed));
    h.run(() => h.engine.replan(ReplanReason.resumed));
    expect(h.fake.mutations, ['schedule(1081)', 'schedule(1081)']);
    expect(h.fake.pendingMap.keys, [kReminderIdR8]);
  });

  engineTest('E3 never touches id 1', seeded(r8), (async) {
    final h = Harness(async, pending: {1: null});
    h.run(() => h.engine.replan(ReplanReason.resumed));
    h.run(() => h.engine.cancelRange());
    expect(h.fake.ops, isNot(contains('cancel(1)')));
    expect(h.fake.pendingMap.keys, contains(1));
  });

  engineTest('E4 stray id cancelled', seeded(r8), (async) {
    final h = Harness(async, pending: {1077: null});
    final m = h.fake.mutations;
    expect(m, contains('cancel(1077)'));
    expect(m.indexOf('cancel(1077)'), greaterThan(m.indexOf('schedule(1081)')));
  });

  engineTest('E5 resume cancels r1 first', seeded(r8), (async) {
    final h = Harness(async, pending: {1001: 'freya:v1:routine/42'})..reset();
    h.run(h.engine.onResumed);
    expect(h.fake.ops.first, 'cancel(1001)');
    expect(h.fake.pendingMap.keys, isNot(contains(1001)));
  });

  engineTest(
    'E6 hide touches only 1001',
    seeded(const ReminderSettings(r1Enabled: true, r5Enabled: true, r8Enabled: true)),
    (async) {
      final h = Harness(async, gym: openGym());
      h.c.read(gymModeVisibleProvider.notifier).set(true);
      expect(h.fake.pendingMap.keys, containsAll([1051, 1081]));
      h.reset();
      h.life = AppLifecycleState.hidden;
      h.run(h.engine.onHidden);
      expect(h.fake.ops, ['schedule(1001)']);
      final r = h.fake.scheduled.single;
      expect(r.payload, 'freya:v1:routine/42');
      // hidden at t0 + 3 s (after the harness settled), delay 1 h
      expect(r.at.toUtc(), t0.add(const Duration(hours: 1, seconds: 3)));
    },
  );

  engineTest('E7 hide with gym closed (E4)', seeded(const ReminderSettings(r1Enabled: true)), (
    async,
  ) {
    final h = Harness(async, gym: openGym())..reset();
    expect(h.c.read(gymModeVisibleProvider), isFalse);
    h.run(h.engine.onHidden);
    expect(h.fake.ops, isEmpty);
  });

  engineTest(
    'E8 background launch',
    seeded(const ReminderSettings(r1Enabled: true, r8Enabled: true)),
    (async) {
      final h = Harness(async, life: AppLifecycleState.hidden, gym: openGym());
      h.c.read(gymModeVisibleProvider.notifier).set(true);
      (h.c.read(routinesRiverpodProvider.notifier) as StubRoutines).set([]);
      h.emit(3);
      h.settle();
      h.run(h.engine.onHidden);
      expect(h.fake.ops, isEmpty);
      expect(h.engine.dirty, isTrue);
    },
  );

  engineTest('E9 pending edge only', seeded(const ReminderSettings(r6Enabled: true)), (async) {
    final h = Harness(async);
    final store = h.c.read(reminderSettingsStoreProvider);
    R6Episode? episode;
    void readEpisode() {
      unawaited(store.r6Episode().then((e) => episode = e));
      async.flushMicrotasks();
    }

    for (final n in [0, 3, 4, 2]) {
      h.emit(n);
      h.settle();
    }
    readEpisode();
    // emitted at t0 + 6 s, settled by the 2 s debounce
    expect(episode!.pendingSince, t0.add(const Duration(seconds: 8)));
    expect(h.fake.pendingMap.keys, contains(kReminderIdR6));
    h.emit(0);
    h.settle();
    readEpisode();
    expect(episode!.pendingSince, isNull);
    expect(h.replans.where((r) => r == ReplanReason.pendingEdge), hasLength(2));
    expect(h.fake.mutations, containsAllInOrder(['schedule(1061)', 'cancel(1061)']));
  });

  engineTest('E10 pending debounce', seeded(const ReminderSettings(r6Enabled: true)), (async) {
    final h = Harness(async);
    h.emit(0);
    h.settle();
    for (final n in [1, 0, 1]) {
      h.emit(n);
      async.elapse(const Duration(milliseconds: 300));
    }
    h.settle();
    expect(h.replans.where((r) => r == ReplanReason.pendingEdge), hasLength(1));
  });

  final ep = t0.subtract(const Duration(hours: 30));
  // scheduled for this episode, still in the future (e.g. a 24 h threshold pushed past a 15-min floor)
  final firesAt = t0.add(const Duration(hours: 2));
  final scheduledEpisode = R6Episode(pendingSince: ep, lastFiredFor: ep, firesAt: firesAt);
  engineTest(
    'E11 r6 once per episode',
    seededWithEpisode(const ReminderSettings(r6Enabled: true), scheduledEpisode),
    (async) {
      final h = Harness(async, pending: {kReminderIdR6: 'freya:v1:sync'});
      h.emit(2);
      h.settle();
      for (var i = 0; i < 3; i++) {
        h.run(h.engine.onResumed);
      }
      // re-added under the same id at the same instant (replaces itself), never a new time
      final r6s = h.fake.scheduled.where((r) => r.id == kReminderIdR6).toList();
      expect(r6s, hasLength(3));
      expect(r6s.every((r) => r.at.isAtSameMomentAs(firesAt)), isTrue);
      expect(h.fake.ops, isNot(contains('cancel(1061)')));
      final e = h.episode();
      expect((e.lastFiredFor, e.firesAt), (ep, firesAt));
    },
  );

  engineTest(
    'E21 cold start keeps r6 until the pending count is known (F1)',
    seededWithEpisode(const ReminderSettings(r6Enabled: true), scheduledEpisode),
    (async) {
      final h = Harness(async, pending: {kReminderIdR6: 'freya:v1:sync'});
      expect(h.replans, isNotEmpty); // the started replan ran, before any emission
      expect(h.fake.ops, isNot(contains('cancel(1061)')));
      expect(h.fake.pendingMap.keys, contains(kReminderIdR6));
      h.emit(2);
      h.settle();
      expect(h.fake.ops, isNot(contains('cancel(1061)')));
      expect(h.fake.pendingMap.keys, contains(kReminderIdR6));
      expect(h.fake.pendingMap[kReminderIdR6], 'freya:v1:sync');
    },
  );

  engineTest(
    'E21b baseline with an episode never scheduled schedules r6 (F1)',
    seededWithEpisode(const ReminderSettings(r6Enabled: true), R6Episode(pendingSince: ep)),
    (async) {
      final h = Harness(async);
      expect(h.fake.ops, isNot(contains('schedule(1061)')));
      h.emit(2);
      h.settle();
      expect(h.fake.pendingMap.keys, contains(kReminderIdR6));
      expect(h.episode().lastFiredFor, ep);
      expect(h.replans.last, ReplanReason.pendingBaseline);
    },
  );

  engineTest(
    'E21c r6 switched off before the count is known is cancelled (F1)',
    seededWithEpisode(const ReminderSettings(r8Enabled: true), scheduledEpisode),
    (async) {
      final h = Harness(async, pending: {kReminderIdR6: 'freya:v1:sync'});
      expect(h.fake.ops, contains('cancel(1061)'));
    },
  );

  void moveEnd(Harness h) {
    (h.c.read(routinesRiverpodProvider.notifier) as StubRoutines).set([
      routine(1, addDays(today, -30), addDays(today, 3)),
    ]);
    h.settle();
  }

  engineTest('E12 stale id cancelled only', seeded(r5r8), (async) {
    final h = Harness(async);
    expect(h.fake.pendingMap.keys, containsAll([1051, 1052, 1081]));
    h.reset();
    moveEnd(h);
    expect(h.fake.mutations, ['schedule(1052)', 'schedule(1081)', 'cancel(1051)']);
  });

  engineTest('E13 add before cancel', seeded(r5r8), (async) {
    final h = Harness(async)..reset();
    moveEnd(h);
    final m = h.fake.mutations;
    final lastSchedule = m.lastIndexWhere((o) => o.startsWith('schedule'));
    final firstCancel = m.indexWhere((o) => o.startsWith('cancel'));
    expect(lastSchedule, lessThan(firstCancel));
  });

  engineTest('E14 listener while backgrounded', seeded(r5r8), (async) {
    final h = Harness(async);
    final before = h.replans.length;
    h.life = AppLifecycleState.hidden;
    moveEnd(h);
    expect(h.replans.length, before);
    expect(h.engine.dirty, isTrue);
    h.life = AppLifecycleState.resumed;
    h.run(h.engine.onResumed);
    expect(h.replans.sublist(before), [ReplanReason.resumed]);
    expect(h.fake.pendingMap.keys, isNot(contains(1051)));
  });

  engineTest('E15 permission denied', seeded(r8), (async) {
    final h = Harness(async, pending: {1081: 'freya:v1:week'});
    h.fake.permission = false;
    h.reset();
    h.run(() => h.engine.replan(ReplanReason.resumed));
    expect(h.fake.scheduled, isEmpty);
    expect(h.fake.ops, contains('cancel(1081)'));
    expect(h.fake.pendingMap, isEmpty);
  });

  engineTest('E16 locale switch', seeded(r8), (async) {
    final h = Harness(async);
    expect(h.fake.scheduled.last.body, reminderWeeklySummaryPtBr);
    h.c.read(_lang.notifier).set(ReminderLang.en);
    h.settle();
    expect(h.fake.scheduled.last.id, kReminderIdR8);
    expect(h.fake.scheduled.last.body, reminderWeeklySummaryEn);
    expect(h.replans.last, ReplanReason.localeChanged);
  });

  engineTest(
    'E17 owner switch',
    seeded(
      ReminderSettings(
        r8Enabled: true,
        trainingDays: TrainingDays(weekdays: const {1, 3}, since: today),
      ),
    ),
    (async) {
      final h = Harness(async, startModule: true);
      expect(h.c.read(freyaTrainingWeekdaysProvider), {1, 3});
      // The widget's N/M uses the same `since` as the weekly summary (widget plan §4.4, reminders F7).
      final since = h.c.read(freyaTrainingDaysSinceProvider)!;
      expect(
        [since.year, since.month, since.day, since.isUtc],
        [today.year, today.month, today.day, true],
      );
      h.reset();
      (h.c.read(authProvider.notifier) as SettableAuth).set(loggedIn(user: '2'));
      h.settle();
      bool? r8On;
      unawaited(SharedPreferencesAsync().getBool(kPrefR8Enabled).then((v) => r8On = v));
      async.flushMicrotasks();
      expect(r8On, isNull);
      expect(h.fake.ops, contains('cancel(1081)'));
      expect(h.fake.pendingMap, isEmpty);
      expect(h.c.read(freyaTrainingWeekdaysProvider), isNull);
      expect(h.c.read(freyaTrainingDaysSinceProvider), isNull);
    },
  );

  engineTest('E18 debounce', seeded(r5r8), (async) {
    final h = Harness(async);
    final before = h.replans.length;
    final stub = h.c.read(routinesRiverpodProvider.notifier) as StubRoutines;
    for (var i = 0; i < 10; i++) {
      stub.set([routine(1, addDays(today, -30), addDays(today, 10 + i))]);
      async.elapse(const Duration(milliseconds: 100));
    }
    h.settle();
    expect(h.replans.sublist(before), [ReplanReason.dataChanged]);
  });

  engineTest('E19 non-ios', seeded(const ReminderSettings(r1Enabled: true, r8Enabled: true)), (
    async,
  ) {
    final h = Harness(async, platform: false, gym: openGym());
    h.c.read(gymModeVisibleProvider.notifier).set(true);
    h.run(h.engine.onHidden);
    h.run(h.engine.onResumed);
    h.run(h.engine.scheduleTestSamples);
    expect(h.fake.ops, isEmpty);
  });

  engineTest('E20 test samples', seeded(r8.copyWith(testMode: true)), (async) {
    final h = Harness(async)..reset();
    h.run(h.engine.scheduleTestSamples);
    final samples = h.fake.scheduled.where((r) => r.id >= kReminderIdTestFirst).toList();
    expect(samples.map((r) => r.id), kReminderTestIds);
    for (final s in samples) {
      expect(s.at.toUtc(), t0.add(const Duration(minutes: 1, seconds: 3)));
      expect(reminderLockScreenTexts, containsAll([s.title, s.body]));
      expect(s.payload, matches(kReminderPayloadPattern));
    }
    h.run(() => h.engine.replan(ReplanReason.resumed));
    expect(h.fake.ops.where((o) => o.startsWith('cancel(109')), isEmpty);
    expect(h.fake.pendingMap.keys, containsAll(kReminderTestIds));
  });

  engineTest(
    'E22 hide schedules r1 at once, not behind a running replan (F2)',
    seeded(const ReminderSettings(r1Enabled: true, r8Enabled: true)),
    (async) {
      final h = Harness(async, gym: openGym());
      h.c.read(gymModeVisibleProvider.notifier).set(true);
      h
        ..reset()
        ..fake.gate = Completer<void>();
      unawaited(h.engine.replan(ReplanReason.dataChanged)); // stuck in pending()
      async.flushMicrotasks();
      expect(h.fake.ops.last, 'pending');
      h.life = AppLifecycleState.hidden;
      unawaited(h.engine.onHidden());
      async.flushMicrotasks();
      expect(h.fake.ops, contains('schedule(1001)'));
      h.fake.gate!.complete();
      h.settle();
      // the replan that was in flight does not take R1 back: only a resume cancels 1001
      expect(h.fake.ops, isNot(contains('cancel(1001)')));
      expect(h.fake.pendingMap.keys, contains(kReminderIdR1));
    },
  );

  engineTest(
    'E23 cold start with routines loading keeps r5/r8 (F3)',
    seeded(r5r8),
    (async) {
      final h = Harness(
        async,
        pending: {1051: 'freya:v1:routine/1', 1081: 'freya:v1:week'},
        routinesStub: LoadingRoutines.new,
      );
      h.emit(0);
      h.settle();
      expect(h.c.read(routinesRiverpodProvider).isLoading, isTrue);
      expect(h.fake.mutations.where((o) => o.startsWith('cancel')), isEmpty);
      expect(h.fake.pendingMap.keys, containsAll([1051, 1081]));
      h.stub.set([routine(1, addDays(today, -30), addDays(today, 10))]);
      h.settle();
      expect(h.fake.mutations, containsAll(['schedule(1051)', 'schedule(1052)', 'schedule(1081)']));
      expect(h.fake.ops, isNot(contains('cancel(1051)')));
    },
  );

  engineTest(
    'E24 routines in error: r6 still planned, a rule switched off still cancelled (F3)',
    seededWithEpisode(
      const ReminderSettings(r6Enabled: true, r8Enabled: true),
      R6Episode(pendingSince: ep),
    ),
    (async) {
      final h = Harness(async, pending: {1081: 'freya:v1:week'}, routinesStub: ErrorRoutines.new);
      h.emit(2);
      h.settle();
      final routines = h.c.read(routinesRiverpodProvider);
      expect((routines.hasError, routines.hasValue), (true, false));
      expect(h.fake.pendingMap.keys, containsAll([kReminderIdR6, kReminderIdR8]));
      expect(h.fake.ops, isNot(contains('cancel(1081)')));
      unawaited(h.change((s) => s.copyWith(r8Enabled: false)));
      h.settle();
      expect(h.fake.ops, contains('cancel(1081)'));
      expect(h.fake.pendingMap.keys, [kReminderIdR6]);
    },
  );

  for (final status in [
    AuthStatus.powerSyncUnreachable,
    AuthStatus.appUpdateRequired,
    AuthStatus.serverUpdateRequired,
  ]) {
    engineTest('E25 ${status.name} keeps the reminders (F4)', seeded(r8), (async) {
      final h = Harness(async)..reset();
      expect(h.fake.pendingMap.keys, [kReminderIdR8]);
      h.setAuth(withStatus(status));
      h.run(() => h.engine.replan(ReplanReason.resumed));
      expect(h.fake.mutations, isEmpty);
      expect(h.engine.dirty, isTrue);
      h.setAuth(loggedOut);
      expect(h.fake.ops, contains('cancel(1081)'));
    });
  }

  engineTest('E26 resume without a hide does not replan (F8)', seeded(r8), (async) {
    final h = Harness(async)..reset();
    final before = h.replans.length;
    h.engine.handleResume(); // inactive → resumed (Control Center)
    h.settle();
    expect(h.fake.ops, isEmpty);
    expect(h.replans.length, before);
    h.life = AppLifecycleState.hidden;
    h.engine.handleHide();
    h.life = AppLifecycleState.resumed;
    h.engine.handleResume();
    h.settle();
    expect(h.fake.ops.first, 'cancel(1001)');
    expect(h.replans.sublist(before), [ReplanReason.resumed]);
  });

  engineTest(
    'E26b first foreground after a background launch replans without a hide (F8)',
    seeded(r8),
    (async) {
      final h = Harness(async, life: AppLifecycleState.hidden);
      expect(h.replans, isEmpty);
      h.life = AppLifecycleState.resumed;
      h.engine.handleResume();
      h.settle();
      expect(h.replans, [ReplanReason.resumed]);
      expect(h.fake.pendingMap.keys, [kReminderIdR8]);
    },
  );

  engineTest(
    'E27 hide while not logged in schedules nothing (F8)',
    seeded(const ReminderSettings(r1Enabled: true)),
    (async) {
      final h = Harness(async, gym: openGym());
      h.c.read(gymModeVisibleProvider.notifier).set(true);
      h.setAuth(withStatus(AuthStatus.powerSyncUnreachable));
      h
        ..reset()
        ..life = AppLifecycleState.hidden;
      h.run(h.engine.onHidden);
      expect(h.fake.ops, isEmpty);
    },
  );

  engineTest(
    "E28 user switch waits for the new user's routines (F8)",
    seeded(r8),
    (async) {
      final h = Harness(async);
      h.setAuth(loggedIn(user: '2')); // settings reset for user 2
      h.reset();
      unawaited(h.change((s) => s.copyWith(r5Enabled: true)));
      h.settle();
      // user 1's routine ends in 10 days: R5 must not be planned from it
      expect(h.fake.ops, isNot(contains('schedule(1051)')));
      h.stub.set([routine(9, addDays(today, -3), addDays(today, 20))]);
      h.settle();
      expect(h.fake.ops, contains('schedule(1051)'));
      expect(h.fake.scheduled.last.payload, 'freya:v1:routine/9');
    },
  );

  engineTest('Z9 zone change re-adds r8', seeded(r8), (async) {
    final h = Harness(async);
    expect(h.fake.scheduled.last.at.location.name, 'America/Sao_Paulo');
    h
      ..reset()
      ..zone = zoneOf('Europe/Lisbon');
    h.run(h.engine.onResumed);
    final r = h.fake.scheduled.last;
    expect((r.id, r.at.location.name), (kReminderIdR8, 'Europe/Lisbon'));
    expect(h.fake.ops, isNot(contains('cancel(1081)')));
  });
}
