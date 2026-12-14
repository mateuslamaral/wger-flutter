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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §12.2 (B1–B24)

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/lamaral/live_activity/live_activity.dart';
import 'package:wger/lamaral/surfaces.dart';

import 'fake_activity_host.dart';
import 'helpers.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(kLaChannel);
  final t0 = DateTime.utc(2026, 12, 14, 18);
  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall call) respond;
  late List<LogRecord> logs;
  StreamSubscription<LogRecord>? logSub;

  Future<Object?> started(MethodCall c) async =>
      c.method == kLaMethodSync ? {'status': 'started'} : null;

  setUp(() {
    calls = [];
    respond = started;
    logs = [];
    logSub = Logger.root.onRecord.listen(logs.add);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) {
      calls.add(c);
      return respond(c);
    });
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    unawaited(logSub?.cancel());
  });

  List<MethodCall> syncs() => calls.where((c) => c.method == kLaMethodSync).toList();
  List<MethodCall> ends() => calls.where((c) => c.method == kLaMethodEnd).toList();
  Map<String, Object?> argsOf(MethodCall c) => (c.arguments as Map).cast<String, Object?>();
  Map<String, Object?> stateOf(MethodCall c) =>
      (argsOf(c)['state']! as Map).cast<String, Object?>();
  double epoch(DateTime d) => d.millisecondsSinceEpoch / 1000;

  /// Runs [body] in fake time starting at t0 (clock.now() and Timers follow it).
  void fa(void Function(FakeAsync async) body) => fakeAsync(body, initialTime: t0);

  test('B1 non-iOS makes no calls', () {
    fa((async) {
      final f = LaFixture()..onPage(LaFixture().logs[0]);
      final a = FreyaWorkoutActivity(isIOS: false);
      for (var i = 0; i < 3; i++) {
        a.onState(f.snap());
        a.onState(f.snap(visible: false));
      }
      async.flushMicrotasks();
      expect(calls, isEmpty);
      expect(a.ownsRestActivity, isFalse);
    });
  });

  test('B2 first resumed idle state ends orphans once', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap(visible: false));
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(calls.length, 1);
      expect(argsOf(calls.single), {
        'state': null,
        'policy': kLaPolicyImmediate,
        'afterSeconds': null,
        'reason': kLaReasonCleanup,
      });
    });
  });

  test('B2b background idle state never ends', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      for (var i = 0; i < 3; i++) {
        a.onState(f.snap(visible: false, inForeground: false, resumed: false));
      }
      async.flushMicrotasks();
      expect(calls, isEmpty);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(ends().length, 1);
      expect(argsOf(ends().single)['reason'], kLaReasonCleanup);
    });
  });

  test('B2c cleanup never cuts the finished linger', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      f.onPage(f.logs[0]);
      a.onState(f.snap(resumed: false));
      async.flushMicrotasks();
      f.notifier.clear();
      a.onState(f.snap(resumed: false));
      async.flushMicrotasks();
      expect(argsOf(ends().single)['reason'], kLaReasonFinished);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(ends().length, 1);
    });
  });

  test('B3 open in foreground starts', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      final args = argsOf(syncs().single);
      final attrs = (args['attributes']! as Map).cast<String, Object?>();
      expect(
        attrs.keys,
        containsAll(['routineId', 'dayId', 'iteration', 'sessionKey', 'deepLink']),
      );
      expect(attrs['sessionKey'], 'r${f.state.routine.id}:d${f.state.dayId}:i1');
      expect(stateOf(syncs().single)['v'], 1);
      expect(args['foreground'], isTrue);
      expect(args['staleDate'], isA<double>());
      expect(a.lastStatus, kLaStatusStarted);
      expect(a.ownsRestActivity, isTrue);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test('B4 identical state is deduped', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 30));
      a.onState(f.snap());
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 1);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test('B5 stale refresh margin re-sends', () {
    fa((async) {
      final f = LaFixture()..onPage(LaFixture().logs[0]);
      f.onPage(f.logs[0]);
      final a = FreyaWorkoutActivity(isIOS: true);
      // background: no refresh timer, only the margin rule
      a.onState(f.snap(inForeground: false, resumed: false));
      async.flushMicrotasks();
      expect(argsOf(syncs().single)['staleDate'], epoch(t0.add(kWorkingStale)));
      async.elapse(const Duration(minutes: 41));
      a.onState(f.snap(inForeground: false, resumed: false));
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(
        argsOf(syncs().last)['staleDate'],
        epoch(t0.add(const Duration(minutes: 41)).add(kWorkingStale)),
      );
    });
  });

  test('B6 coalescing keeps the latest', () {
    fa((async) {
      final f = LaFixture();
      final gate = Completer<void>();
      respond = (c) async {
        if (syncs().length == 1) {
          await gate.future;
        }
        return started(c);
      };
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      for (var i = 0; i < 5; i++) {
        f.onPage(f.logs[i]);
        a.onState(f.snap());
      }
      async.flushMicrotasks();
      expect(syncs().length, 1);
      gate.complete();
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(stateOf(syncs().last)['setLine'], contains('Série'));
      expect(stateOf(syncs().last)['title'], 'Side raises');
      expect(stateOf(syncs().last)['setNo'], 1);
    });
  });

  test('B7 flush waits for the in-flight call', () {
    fa((async) {
      final f = LaFixture();
      final gate = Completer<void>();
      respond = (c) async {
        await gate.future;
        return started(c);
      };
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      var flushed = false;
      unawaited(a.flush().then((_) => flushed = true));
      async.flushMicrotasks();
      expect(flushed, isFalse);
      gate.complete();
      async.flushMicrotasks();
      expect(flushed, isTrue);
    });
  });

  test("B8 flush gives up after 2.5 s, under G's 3 s cap (review fix 9)", () {
    fa((async) {
      final f = LaFixture();
      respond = (c) => Completer<Object?>().future;
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      var flushed = false;
      unawaited(a.flush().then((_) => flushed = true));
      async.elapse(const Duration(milliseconds: 2400));
      expect(flushed, isFalse);
      async.elapse(const Duration(milliseconds: 101));
      expect(flushed, isTrue);
      expect(kLaFlushTimeout, lessThan(freyaSurfaceFlushTimeout));
      expect(
        logs.any((r) => r.level == Level.WARNING && r.message.contains('flush timed out')),
        isTrue,
      );
    });
  });

  test('B9 background start is deferred', () {
    fa((async) {
      final f = LaFixture();
      respond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusNotStarted} : null;
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap(inForeground: false, resumed: false));
      async.flushMicrotasks();
      a.onState(f.snap(inForeground: false, resumed: false));
      async.flushMicrotasks();
      expect(syncs().length, 1);
      respond = started;
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(argsOf(syncs().last)['foreground'], isTrue);
      expect(a.lastStatus, kLaStatusStarted);
    });
  });

  test('B10 dismissed stops this session until finish/abandon', () {
    fa((async) {
      final f = LaFixture();
      final routine = f.state.routine;
      respond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusDismissed} : null;
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      final keyA = a.dismissedKey;
      expect(keyA, isNotNull);
      f.onPage(f.logs[1]);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 1);
      // another day: a new key syncs
      respond = started;
      f.notifier.initData(routine, routine.days[1].id!, 1);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(stateOf(syncs().last), isNotNull);
      // back to the dismissed day: nothing
      f.notifier.initData(routine, routine.days.first.id!, 1);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      // finish clears it; the same r:d:i shows again
      f.notifier.clear();
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(argsOf(ends().last)['reason'], kLaReasonFinished);
      expect(a.dismissedKey, isNull);
      f.notifier.initData(routine, routine.days.first.id!, 1);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 3);
      expect(
        (argsOf(syncs().last)['attributes']! as Map)['sessionKey'],
        keyA,
      );
    });
  });

  test('B11 abandoned (nothing logged) ends immediately', () {
    fa((async) {
      final f = LaFixture()..onPage(LaFixture().logs[0]);
      f.onPage(f.logs[0]);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(argsOf(ends().single), {
        'state': null,
        'policy': kLaPolicyImmediate,
        'afterSeconds': null,
        'reason': kLaReasonAbandoned,
      });
      expect(a.refreshTimerActive, isFalse);
    });
  });

  test('B11b closing with X after logging sets shows "Treino concluído" (owner answer §20)', () {
    fa((async) {
      final f = LaFixture();
      f.markDone(2);
      f.onPage(f.logs[2]);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      final args = argsOf(ends().single);
      expect(args['policy'], kLaPolicyAfter);
      expect(args['afterSeconds'], 600);
      expect(args['reason'], kLaReasonFinished);
      final s = (args['state']! as Map).cast<String, Object?>();
      expect(s['phase'], 'finished');
      expect(s['title'], 'Treino concluído');
      expect(s['progressText'], '2/7 séries · 0 min');
    });
  });

  test('B12 finished ends with the final content', () {
    fa((async) {
      final f = LaFixture();
      final a = FreyaWorkoutActivity(isIOS: true);
      f.markDone(7);
      f.onPage(f.logs.last);
      a.onState(f.snap());
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 52));
      f.notifier.clear();
      a.onState(f.snap());
      async.flushMicrotasks();
      final args = argsOf(ends().single);
      expect(args['policy'], kLaPolicyAfter);
      expect(args['afterSeconds'], 600);
      expect(args['reason'], kLaReasonFinished);
      final s = (args['state']! as Map).cast<String, Object?>();
      expect(s['phase'], 'finished');
      expect(s['progressText'], '7/7 séries · 52 min');
      expect(s['detail'], isNull);
      expect(s['restEnd'], isNull);
    });
  });

  test('B13 platform error retries', () {
    fa((async) {
      final f = LaFixture();
      respond = (c) async => throw PlatformException(code: 'X');
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      respond = started;
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(a.lastStatus, kLaStatusStarted);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test('B14 missing plugin stops for good', () {
    fa((async) {
      final f = LaFixture();
      respond = (c) async => throw MissingPluginException();
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(a.ownsRestActivity, isFalse);
      for (var i = 0; i < 3; i++) {
        f.onPage(f.logs[i]);
        a.onState(f.snap());
      }
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(calls.length, 1);
    });
  });

  test('B15 disabled retries on foreground; #1409 keeps the rest meanwhile', () {
    fa((async) {
      final f = LaFixture();
      respond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusDisabled} : null;
      final a = FreyaWorkoutActivity(isIOS: true);
      expect(a.ownsRestActivity, isFalse);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(a.ownsRestActivity, isFalse);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 1);
      respond = started;
      a.onState(f.snap(inForeground: false, resumed: false));
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(a.ownsRestActivity, isTrue);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test(
    'B29 ownsRestActivity only after started/updated this session; flips notify (review fix 5)',
    () {
      fa((async) {
        final f = LaFixture();
        var flips = 0;
        respond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusNotStarted} : null;
        final a = FreyaWorkoutActivity(isIOS: true, onOwnershipChanged: () => flips++);
        expect(a.ownsRestActivity, isFalse);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(a.ownsRestActivity, isFalse, reason: 'notStarted');
        expect(flips, 0);
        respond = (c) async => c.method == kLaMethodSync ? {'status': kLaStatusUpdated} : null;
        a.onState(f.snap(inForeground: false, resumed: false));
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(a.ownsRestActivity, isTrue);
        expect(flips, 1);
        f.onPage(f.logs[1]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(flips, 1, reason: 'no flip, no call');
        // the session ends → #1409 is upstream's again
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
        expect(a.ownsRestActivity, isFalse);
        expect(flips, 2);
      });
    },
  );

  test("B16 BAD_ARGS isn't retried for the same content", () {
    fa((async) {
      final f = LaFixture();
      respond = (c) async =>
          throw PlatformException(code: kLaErrorBadArgs, message: 'content too large: 3812 bytes');
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      a.onState(f.snap());
      a.onState(f.snap(inForeground: false, resumed: false));
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 1);
      expect(logs.any((r) => r.level == Level.SEVERE && r.message.contains('3812')), isTrue);
      // other content is still tried
      f.onPage(f.logs[1]);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
    });
  });

  test('B17 foreground refresh timer re-sends before staleDate', () {
    fa((async) {
      final f = LaFixture();
      f.onPage(f.logs[0]);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(a.refreshTimerActive, isTrue);
      async.elapse(const Duration(minutes: 40));
      expect(syncs().length, 2);
      expect(
        argsOf(syncs().last)['staleDate'],
        epoch(t0.add(const Duration(minutes: 40)).add(kWorkingStale)),
      );
      async.elapse(const Duration(minutes: 40));
      expect(syncs().length, 3);
      expect(
        argsOf(syncs().last)['staleDate'],
        epoch(t0.add(const Duration(minutes: 80)).add(kWorkingStale)),
      );
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
      expect(a.refreshTimerActive, isFalse);
    });
  });

  test('B18 background cancels the refresh timer', () {
    fa((async) {
      final f = LaFixture();
      f.onPage(f.logs[0]);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      async.elapse(const Duration(minutes: 1));
      a.onState(f.snap(inForeground: false, resumed: false));
      async.elapse(const Duration(hours: 2));
      expect(syncs().length, 1);
      expect(a.refreshTimerActive, isFalse);
      // foreground again: the stale refresh is due → re-sent, and the timer is re-armed
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(syncs().length, 2);
      expect(a.refreshTimerActive, isTrue);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test('B19 resting refresh flips to restOver at restEnd + 1 s', () {
    fa((async) {
      final f = LaFixture();
      f.onPage(f.timers[0], restStartedAt: t0);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(stateOf(syncs().single)['phase'], 'resting');
      async.elapse(const Duration(seconds: 90));
      expect(syncs().length, 1);
      async.elapse(const Duration(seconds: 1));
      expect(syncs().length, 2);
      expect(stateOf(syncs().last)['phase'], 'restOver');
      expect(
        argsOf(syncs().last)['staleDate'],
        epoch(t0.add(const Duration(seconds: 91)).add(kWorkingStale)),
      );
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  test('B25 count-up in the foreground: the refresh timer never loops (review fix 1)', () {
    fa((async) {
      final f = LaFixture(routine: laRoutine(restA: null));
      f.onPage(f.timers[0], restStartedAt: t0);
      final a = FreyaWorkoutActivity(isIOS: true);
      a.onState(f.snap());
      async.flushMicrotasks();
      expect(stateOf(syncs().single)['phase'], 'countUp');
      async.elapse(const Duration(minutes: 20));
      expect(syncs().length, lessThanOrEqualTo(3));
      // each refresh moves staleDate forward
      final stales = syncs().map((c) => argsOf(c)['staleDate']! as double).toList();
      for (var i = 1; i < stales.length; i++) {
        expect(stales[i], greaterThan(stales[i - 1]));
      }
      expect(a.refreshTimerActive, isTrue);
      a.onState(f.snap(visible: false));
      async.flushMicrotasks();
    });
  });

  group('FakeActivityHost (Swift rules)', () {
    late FakeActivityHost host;

    void useHost() {
      host = FakeActivityHost(now: () => clockNowSeconds());
      respond = host.handle;
    }

    test('B20 cold resume makes exactly one request', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        final key = 'r${f.state.routine.id}:d${f.state.dayId}:i1';
        host.seedLeftover(key);
        final a = FreyaWorkoutActivity(isIOS: true);
        // cleanUpWhenIdle → refresh → H2 with no gym state
        a.onState(f.snap(state: LaFixture.emptyState()));
        async.flushMicrotasks();
        // open(): initData (fresh validUntil) ...
        a.onState(f.snap());
        async.flushMicrotasks();
        // ... then _restoreProgress (stored validUntil, page 5, a done set)
        f.notifier.state = f.state.copyWith(
          validUntil: t0.add(const Duration(hours: 2)),
          currentPage: f.logs[2].pageIndex,
          progress: {f.logs[0].key: const PageProgress(done: true)},
        );
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.ends.length, 1);
        expect(host.ends.single['reason'], kLaReasonCleanup);
        expect(host.requests, 1);
        expect(host.updates, greaterThanOrEqualTo(1));
        expect(
          host.syncs.map((s) => (s['attributes']! as Map)['sessionKey']).toSet(),
          {key},
        );
        expect(host.live.single.state!['doneSets'], 1);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B20b in-process open → restore: one request', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        f.notifier.state = f.state.copyWith(validUntil: t0.add(const Duration(hours: 1)));
        a.onState(f.snap());
        f.onPage(f.logs[1]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.requests, 1);
        expect(host.live.length, 1);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B21 dismissal by absence', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses, [kLaStatusStarted]);
        host.simulateSwipe();
        // a notification action in the background
        f.onPage(f.logs[1]);
        a.onState(f.snap(inForeground: false, resumed: false));
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusDismissed);
        expect(host.dismissed?.key, a.dismissedKey);
        expect(host.startedKey, isNull);
        final n = host.syncs.length;
        f.onPage(f.logs[2]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.syncs.length, n);
        f.notifier.clear();
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.ends.last['reason'], kLaReasonFinished);
        expect(host.dismissed, isNull);
      });
    });

    test('B21b observer path: a swipe seen while running holds too', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        host.simulateSwipeObserved();
        f.onPage(f.logs[1]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusDismissed);
        expect(host.requests, 1);
      });
    });

    test('B22 Swift-side background guard', () {
      fa((async) {
        useHost();
        host.appActive = false;
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.single, kLaStatusNotStarted);
        expect(host.requests, 0);
        host.appActive = true;
        a.onState(f.snap(inForeground: true, resumed: false));
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusStarted);
        expect(host.requests, 1);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B23 authorization error → notStarted, not START_FAILED', () {
      fa((async) {
        useHost();
        host.throwAuthError = true;
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.single, kLaStatusNotStarted);
        f.onPage(f.logs[1]);
        a.onState(f.snap());
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.syncs.length, 1);
        expect(logs.where((r) => r.level >= Level.WARNING), isEmpty);
        a.onState(f.snap(inForeground: false, resumed: false));
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.syncs.length, 2);
        expect(host.statuses.last, kLaStatusStarted);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B23b START_FAILED retries once per foreground transition', () {
      fa((async) {
        useHost();
        host.throwStartFailed = true;
        final f = LaFixture();
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        f.onPage(f.logs[1]);
        async.flushMicrotasks();
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.syncs.length, 1);
        a.onState(f.snap(inForeground: false, resumed: false));
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.syncs.length, 2);
        expect(host.statuses.last, kLaStatusStarted);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B26 reboot mid-workout: the gone activity is not a dismissal (review fix 3)', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        f.onPage(f.logs[0]);
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses, [kLaStatusStarted]);
        host.simulateReboot();
        async.elapse(const Duration(minutes: 3));
        // a new process restores the workout
        final b = FreyaWorkoutActivity(isIOS: true);
        f.onPage(f.logs[1]);
        b.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusStarted);
        expect(host.dismissed, isNull);
        expect(host.live.length, 1);
        b.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B27 Live Activities off then on mid-workout: requested anew (review fix 3)', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        f.onPage(f.logs[0]);
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        host.simulateDisable();
        a.onState(f.snap(inForeground: false, resumed: false));
        f.onPage(f.logs[1]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusDisabled);
        expect(host.startedKey, isNull);
        host.enabled = true;
        a.onState(f.snap(inForeground: false, resumed: false));
        f.onPage(f.logs[2]);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusStarted);
        expect(host.dismissed, isNull);
        expect(host.requests, 2);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B28 iOS ended it (8 h limit, card still listed): not a dismissal (review fix 3)', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        f.onPage(f.logs[0]);
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        host.live.single.activityState = 'ended';
        f.onPage(f.logs[1]);
        a.onState(f.snap(inForeground: false, resumed: false));
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusNotStarted);
        expect(host.dismissed, isNull);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.last, kLaStatusStarted);
        expect(host.live.length, 1);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });

    test('B24 dismissed entry expires after 5 h', () {
      fa((async) {
        useHost();
        final f = LaFixture();
        final key = 'r${f.state.routine.id}:d${f.state.dayId}:i1';
        host.dismissed = (key: key, at: clockNowSeconds());
        async.elapse(kDismissTtl + const Duration(seconds: 1));
        final a = FreyaWorkoutActivity(isIOS: true);
        a.onState(f.snap());
        async.flushMicrotasks();
        expect(host.statuses.single, kLaStatusStarted);
        expect(host.dismissed, isNull);
        a.onState(f.snap(visible: false));
        async.flushMicrotasks();
      });
    });
  });
}
