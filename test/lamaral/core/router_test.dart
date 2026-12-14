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

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart' hide Day;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/lamaral/lamaral.dart';

final _refProvider = Provider<Ref>((ref) => ref);

class _Harness {
  _Harness({
    NavigatorState? nav,
    Stream<Uri>? links,
    Future<Uri?> Function()? initialLink,
    Future<String?> Function()? launchPayload,
    FreyaRouteHandler? weightHandler,
  }) : navState = nav ?? NavigatorState() {
    final container = ProviderContainer.test();
    ref = container.read(_refProvider);
    FreyaRouteHandler rec(String kind) => (r, n, t) {
      refs.add(r);
      calls.add(t);
    };
    router = FreyaRouter(
      ref: ref,
      navigator: () => navAvailable ? navState : null,
      handlers: {
        for (final k in [
          'routine',
          'gym',
          'weight',
          'week',
          'sync',
          'settings',
          'settings/reminders',
          'home',
        ])
          k: rec(k),
        'weight': ?weightHandler,
      },
      links: links,
      initialLink: initialLink,
      launchPayload: launchPayload,
      scheduleFrame: frames.add,
      elapsed: () => now.difference(DateTime(2026)),
    );
  }

  late final Ref ref;
  late final FreyaRouter router;
  final NavigatorState navState;
  bool navAvailable = true;

  /// Drives the injected monotonic time (elapsed = now - 2026-01-01).
  DateTime now = DateTime(2026, 12, 14, 12);
  final calls = <FreyaTarget>[];
  final refs = <Ref>[];
  final frames = <VoidCallback>[];

  void runFrame() {
    final f = List.of(frames);
    frames.clear();
    for (final cb in f) {
      cb();
    }
  }
}

Uri link(String path) => Uri.parse('wger://freya/$path');

Routine routineWith({required List<DayData> dayData, required List<DayData> gym}) =>
    Routine(id: 3, name: 'R', dayData: dayData, dayDataGym: gym);

DayData dd(int iteration, int dayId, DateTime date) => DayData(
  iteration: iteration,
  date: date,
  day: Day(id: dayId, routineId: 3, name: 'D'),
);

void main() {
  setUp(debugResetFreyaRouterProcessState);
  tearDown(debugResetFreyaRouterProcessState);

  group('parsing', () {
    const seven = {
      'routine/12': FreyaRoutineTarget(12),
      'gym/3/7': FreyaGymTarget(3, 7),
      'weight': FreyaWeightTarget(),
      'week': FreyaWeekTarget(),
      'sync': FreyaSyncTarget(),
      'settings': FreyaSettingsTarget(),
      'settings/reminders': FreyaRemindersSettingsTarget(),
    };

    test('parses the seven targets from links', () {
      seven.forEach((path, target) => expect(freyaTargetFromUri(link(path)), target, reason: path));
      expect(freyaTargetFromUri(link('routine/12/')), const FreyaRoutineTarget(12));
    });

    test('parses the seven targets from payloads', () {
      seven.forEach(
        (path, target) => expect(freyaTargetFromPayload('freya:v1:$path'), target, reason: path),
      );
    });

    test('kinds are the exact literals', () {
      expect(seven.values.map((t) => t.kind).toList(), [
        'routine',
        'gym',
        'weight',
        'week',
        'sync',
        'settings',
        'settings/reminders',
      ]);
      expect(const FreyaHomeTarget().kind, 'home');
    });

    test('gym with iteration', () {
      final t = freyaTargetFromUri(link('gym/3/7/2'))! as FreyaGymTarget;
      expect([t.routineId, t.dayId, t.iteration], [3, 7, 2]);
      expect(freyaTargetFromUri(link('gym/3')), isNull);
    });

    test('round-trips canonical paths', () {
      const all = [
        FreyaRoutineTarget(12),
        FreyaGymTarget(3, 7),
        FreyaGymTarget(3, 7, 4),
        FreyaWeightTarget(),
        FreyaWeekTarget(),
        FreyaSyncTarget(),
        FreyaSettingsTarget(),
        FreyaRemindersSettingsTarget(),
      ];
      for (final t in all) {
        expect(freyaTargetFromUri(freyaUri(t)), t);
        expect(freyaTargetFromPayload(freyaPayload(t)), t);
      }
      expect(freyaPayload(const FreyaWeightTarget()), 'freya:v1:weight');
      expect(freyaUri(const FreyaRoutineTarget(12)).toString(), 'wger://freya/routine/12');
    });

    test('ignores other links', () {
      expect(freyaTargetFromUri(Uri.parse('wger://app-auth#token=x&state=y')), isNull);
      expect(freyaTargetFromUri(Uri.parse('https://freya/weight')), isNull);
      expect(freyaTargetFromUri(Uri.parse('wger://other/weight')), isNull);
      expect(freyaTargetFromPayload('{"routine":1}'), isNull);
      expect(freyaTargetFromPayload(null), isNull);
    });

    test('rejects bad ids', () {
      for (final id in ['abc', '0', '-1', '99999999999']) {
        expect(freyaTargetFromUri(link('routine/$id')), isNull, reason: id);
      }
    });

    test('unknown target or version goes home', () {
      expect(freyaTargetFromPayload('freya:v1:dance'), const FreyaHomeTarget());
      expect(freyaTargetFromPayload('freya:v2:weight'), const FreyaHomeTarget());
      expect(freyaTargetFromUri(link('dance')), const FreyaHomeTarget());
    });

    test('ignores over-long input', () {
      expect(freyaTargetFromUri(link('weight?x=${'a' * 300}')), isNull);
      expect(freyaTargetFromPayload('freya:v1:${'a' * 300}'), isNull);
    });

    test('query and fragment ignored', () {
      expect(freyaTargetFromUri(link('weight?a=1#b')), const FreyaWeightTarget());
    });
  });

  group('gate and navigation', () {
    test('a home handler is required', () {
      final container = ProviderContainer.test();
      expect(
        () => FreyaRouter(ref: container.read(_refProvider), navigator: () => null, handlers: {}),
        throwsArgumentError,
      );
    });

    test('logged in navigates at once', () {
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      expect(h.calls, [const FreyaWeightTarget()]);
      expect(identical(h.refs.single, h.ref), isTrue);
    });

    test('logged out drops', () {
      final h = _Harness()..router.setAuth(FreyaAuthGate.closed);
      h.router.handleUri(link('weight'));
      h.router.setAuth(FreyaAuthGate.open);
      expect(h.calls, isEmpty);
      expect(h.router.pending, isNull);
    });

    test('pending until login, then once', () {
      final h = _Harness();
      h.router.handleUri(link('routine/12'));
      expect(h.calls, isEmpty);
      h.router.setAuth(FreyaAuthGate.open);
      h.router.setAuth(FreyaAuthGate.open);
      expect(h.calls, [const FreyaRoutineTarget(12)]);
    });

    test('waits for the navigator', () {
      final h = _Harness()..navAvailable = false;
      h.router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      h.runFrame();
      expect(h.calls, isEmpty);
      h.navAvailable = true;
      h.runFrame();
      expect(h.calls, [const FreyaWeightTarget()]);
      h.runFrame();
      expect(h.calls, hasLength(1));
      expect(h.frames, isEmpty);
    });

    test('gives up after maxFrameRetries', () {
      final h = _Harness()..navAvailable = false;
      h.router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      for (var i = 0; i < 11; i++) {
        h.runFrame();
      }
      expect(h.calls, isEmpty);
      expect(h.router.pending, isNull);
      expect(h.frames, isEmpty);
    });

    test('a target dropped for want of a navigator is not de-duped later', () {
      final h = _Harness()..navAvailable = false;
      h.router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      for (var i = 0; i < 11; i++) {
        h.runFrame();
      }
      expect(h.router.pending, isNull);
      h.navAvailable = true;
      h.router.handleUri(link('weight'));
      expect(h.calls, [const FreyaWeightTarget()]);
    });

    test('a target dropped by logout is not de-duped after login', () {
      final h = _Harness();
      h.router.handleUri(link('weight'));
      h.router.setAuth(FreyaAuthGate.closed);
      h.router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      expect(h.calls, [const FreyaWeightTarget()]);
    });

    test('latest pending wins', () {
      final h = _Harness();
      h.router.handleUri(link('routine/1'));
      h.router.handleUri(link('weight'));
      h.router.setAuth(FreyaAuthGate.open);
      expect(h.calls, [const FreyaWeightTarget()]);
    });

    test('logout clears pending', () {
      final h = _Harness();
      h.router.handleUri(link('weight'));
      expect(h.router.pending, isNotNull);
      h.router.setAuth(FreyaAuthGate.closed);
      expect(h.router.pending, isNull);
    });

    test('de-dups within 5 s', () async {
      final links = StreamController<Uri>.broadcast();
      late _Harness h;
      h = _Harness(
        links: links.stream,
        initialLink: () async => link('weight'),
      );
      h.router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      h.now = h.now.add(const Duration(seconds: 1));
      links.add(link('weight'));
      await pumpEventQueue();
      expect(h.calls, hasLength(1));
      await h.router.dispose();
      await links.close();
    });

    test('default time source is monotonic and de-dups', () {
      final container = ProviderContainer.test();
      final calls = <FreyaTarget>[];
      final router = FreyaRouter(
        ref: container.read(_refProvider),
        navigator: NavigatorState.new,
        handlers: {'home': (r, n, t) => calls.add(t), 'weight': (r, n, t) => calls.add(t)},
        scheduleFrame: (_) {},
      )..setAuth(FreyaAuthGate.open);
      router.handleUri(link('weight'));
      router.handleUri(link('weight'));
      expect(calls, [const FreyaWeightTarget()]);
    });

    test('malformed links and payloads are logged by kind only', () {
      final records = <String>[];
      final previous = Logger.root.level;
      Logger.root.level = Level.ALL;
      final sub = Logger.root.onRecord.listen((r) {
        if (r.loggerName == 'Freya.router') {
          records.add(r.message);
        }
      });
      addTearDown(() {
        sub.cancel();
        Logger.root.level = previous;
      });
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('routine/98765x'));
      h.router.handlePayload('freya:v1:gym/4321/abc');
      h.router.handleUri(link('zzz-secret/1'));
      expect(h.calls, [const FreyaHomeTarget()]);
      expect(records, contains('malformed Freya link ignored (routine)'));
      expect(records, contains('malformed Freya payload ignored (gym)'));
      expect(records.join(' '), isNot(contains('98765')));
      expect(records.join(' '), isNot(contains('4321')));
    });

    test('same target after the window navigates again', () async {
      final links = StreamController<Uri>.broadcast();
      final h = _Harness(links: links.stream)..router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      links.add(link('weight'));
      await pumpEventQueue();
      h.now = h.now.add(const Duration(seconds: 6));
      links.add(link('weight'));
      await pumpEventQueue();
      expect(h.calls, hasLength(2));
      await h.router.dispose();
      await links.close();
    });

    test('cold start read once per process', () async {
      var links = 0;
      var payloads = 0;
      _Harness make() => _Harness(
        initialLink: () async {
          links++;
          return null;
        },
        launchPayload: () async {
          payloads++;
          return null;
        },
      );
      final a = make();
      await a.router.start();
      await a.router.dispose();
      await make().router.start();
      expect([links, payloads], [1, 1]);
      debugResetFreyaRouterProcessState();
      await make().router.start();
      expect([links, payloads], [2, 2]);
    });

    test('launch payload routes', () async {
      final h = _Harness(launchPayload: () async => 'freya:v1:routine/5')
        ..router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      expect(h.calls, [const FreyaRoutineTarget(5)]);
    });

    test('notification tap forwards freya payloads only', () async {
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      freyaNotificationTap(
        const NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          payload: 'freya:v1:weight',
        ),
      );
      freyaNotificationTap(
        const NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          payload: '{"r":1,"d":2,"i":1,"s":"k"}',
        ),
      );
      freyaNotificationTap(
        const NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
        ),
      );
      expect(h.calls, [const FreyaWeightTarget()]);
    });

    test('tap without an active router is a no-op', () {
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      freyaNotificationTap(
        const NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          payload: 'freya:v1:weight',
        ),
      );
      expect(h.calls, isEmpty);
    });

    test('handler errors are contained', () {
      final h = _Harness(weightHandler: (r, n, t) => throw StateError('boom'))
        ..router.setAuth(FreyaAuthGate.open);
      h.router.handleUri(link('weight'));
      h.router.handleUri(link('routine/1'));
      expect(h.calls, [const FreyaRoutineTarget(1)]);
    });

    test('source errors are contained', () async {
      final links = StreamController<Uri>.broadcast();
      final h = _Harness(
        links: links.stream,
        initialLink: () async => throw StateError('no link'),
      )..router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      links.addError(StateError('stream'));
      links.add(link('weight'));
      await pumpEventQueue();
      expect(h.calls, [const FreyaWeightTarget()]);
      await h.router.dispose();
      await links.close();
    });

    test('feature handlers override defaults', () {
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      final got = <String>[];
      final refs = <Ref>[];
      h.router.register('week', (r, n, t) {
        refs.add(r);
        got.add('h:${t.path}');
      });
      h.router.register('gym', (r, n, t) {
        refs.add(r);
        got.add('g:${t.path}');
      });
      h.router.handleUri(link('week'));
      h.router.handleUri(link('gym/3/7'));
      expect(got, ['h:week', 'g:gym/3/7']);
      expect(h.calls, isEmpty);
      expect(refs.every((r) => identical(r, h.ref)), isTrue);
    });

    test('dispose stops being active', () async {
      final h = _Harness()..router.setAuth(FreyaAuthGate.open);
      await h.router.start();
      await h.router.dispose();
      freyaNotificationTap(
        const NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          payload: 'freya:v1:weight',
        ),
      );
      expect(h.calls, isEmpty);
    });
  });

  group('gym resolver', () {
    final now = DateTime(2026, 12, 14, 9);

    test('gym: visible → no-op', () {
      final r = routineWith(dayData: [], gym: [dd(1, 7, now)]);
      expect(
        freyaResolveGym(const FreyaGymTarget(3, 7), gymVisible: true, routine: r, now: now),
        isA<FreyaGymNoop>(),
      );
      expect(
        freyaResolveGym(const FreyaGymTarget(9, 9), gymVisible: true, routine: null, now: now),
        isA<FreyaGymNoop>(),
      );
    });

    test("gym: resolves today's iteration", () {
      final r = routineWith(dayData: [dd(2, 7, now)], gym: [dd(1, 7, now), dd(2, 7, now)]);
      final d = freyaResolveGym(
        const FreyaGymTarget(3, 7),
        gymVisible: false,
        routine: r,
        now: now,
      );
      final args = (d as FreyaGymOpen).args;
      expect([args.routineId, args.dayId, args.iteration], [3, 7, 2]);
    });

    test('gym: no dated entry → iteration 1', () {
      final r = routineWith(dayData: [dd(2, 7, DateTime(2026, 1, 1))], gym: [dd(1, 7, now)]);
      final d = freyaResolveGym(
        const FreyaGymTarget(3, 7),
        gymVisible: false,
        routine: r,
        now: now,
      );
      expect((d as FreyaGymOpen).args.iteration, 1);
    });

    test('gym: explicit iteration wins', () {
      final r = routineWith(dayData: [dd(2, 7, now)], gym: [dd(4, 7, now)]);
      final d = freyaResolveGym(
        const FreyaGymTarget(3, 7, 4),
        gymVisible: false,
        routine: r,
        now: now,
      );
      expect((d as FreyaGymOpen).args.iteration, 4);
    });

    test('gym: day not in that iteration → routine', () {
      final r = routineWith(dayData: [dd(2, 7, now)], gym: [dd(1, 7, now)]);
      final d = freyaResolveGym(
        const FreyaGymTarget(3, 7),
        gymVisible: false,
        routine: r,
        now: now,
      );
      expect((d as FreyaGymRoutineOnly).routineId, 3);
    });

    test('gym: unknown routine → home', () {
      expect(
        freyaResolveGym(const FreyaGymTarget(3, 7), gymVisible: false, routine: null, now: now),
        isA<FreyaGymHome>(),
      );
    });
  });
}
