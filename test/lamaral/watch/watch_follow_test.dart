// Freya (lamaral fork) — step 5 (tool/lamaral/watch/STEP5-PLAN.md §2.9): the phone's numbered commands to the
// watch's own workout and how a reply settles them.

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/watch_follow.dart';

const _owner = '7@3f2a9c1e';
const _sid = '0193f1a2-7b00-7c3d-8e4f-00000000000a';

WatchLinkLive _live({
  String sid = _sid,
  String owner = _owner,
  int lastSeq = 0,
  WatchLinkPhase phase = WatchLinkPhase.active,
  WatchLinkRest? rest,
  bool canLog = true,
  int sentAt = 1797500001000,
}) => WatchLinkLive(
  owner: owner,
  sessionId: sid,
  routineId: 3,
  dayId: 11,
  iteration: 1,
  setKey: '101:1',
  draft: null,
  canLog: canLog,
  rest: rest,
  paused: false,
  phase: phase,
  done: const [],
  lastSeq: lastSeq,
  unsent: 0,
  workoutStart: 1797500000000,
  sentAt: sentAt,
  exercise: 'Supino reto',
);

WatchLinkCommand _pause(int seq) =>
    WatchLinkCommand.pause(owner: _owner, sessionId: _sid, seq: seq, paused: true);

void main() {
  group('settleWatchCommand: what the reply says about the command', () {
    test('applied: a live of the same workout whose lastSeq reached the seq', () {
      final c = _pause(4);
      expect(settleWatchCommand(c, encodeWatchLink(_live(lastSeq: 4))), WatchSettle.applied);
      expect(settleWatchCommand(c, encodeWatchLink(_live(lastSeq: 9))), WatchSettle.applied);
    });

    test('refused: the same workout, its lastSeq below the seq', () {
      expect(
        settleWatchCommand(_pause(4), encodeWatchLink(_live(lastSeq: 3))),
        WatchSettle.refused,
      );
    });

    test('gone: idle, another workout, another account, or ended without taking it', () {
      final c = _pause(4);
      expect(settleWatchCommand(c, encodeWatchLink(const WatchLinkIdle())), WatchSettle.gone);
      expect(
        settleWatchCommand(c, encodeWatchLink(_live(sid: '0193f1a2-7b00-7c3d-8e4f-00000000000b'))),
        WatchSettle.gone,
      );
      expect(settleWatchCommand(c, encodeWatchLink(_live(owner: '9@aaaaaaaa'))), WatchSettle.gone);
      expect(
        settleWatchCommand(c, encodeWatchLink(_live(lastSeq: 3, phase: WatchLinkPhase.ended))),
        WatchSettle.gone,
      );
      expect(
        settleWatchCommand(c, encodeWatchLink(_live(lastSeq: 4, phase: WatchLinkPhase.ended))),
        WatchSettle.applied,
        reason: 'the end itself (or a command it took before ending)',
      );
    });

    test('no answer: no reply, or one that does not parse', () {
      expect(settleWatchCommand(_pause(4), null), WatchSettle.noAnswer);
      expect(settleWatchCommand(_pause(4), '{"v":2}'), WatchSettle.noAnswer);
    });
  });

  test('nextWatchSeq: above the last the watch applied and the last the phone sent', () {
    expect(nextWatchSeq(_live(), lastSent: null), 1);
    expect(nextWatchSeq(_live(lastSeq: 6), lastSent: null), 7);
    expect(nextWatchSeq(_live(lastSeq: 6), lastSent: 9), 10, reason: 'a sent one may still apply');
    expect(nextWatchSeq(_live(lastSeq: 12), lastSent: 9), 13);
  });

  group('the follower (WatchFollowNotifier)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel(freyaWatchChannelName);
    late List<Map<String, Object?>> sent;
    late FutureOr<String?> Function(Map<String, Object?> m) reply;
    const values = WatchLinkValues(reps: 9, weight: 62.5, rir: 2);
    final tap = DateTime.utc(2026, 12, 30, 10, 5);

    setUp(() {
      sent = [];
      reply = (_) => encodeWatchLink(_live());
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'sendLink') {
          return null;
        }
        final m = jsonDecode(call.arguments as String) as Map<String, Object?>;
        sent.add(m);
        final r = await reply(m);
        if (r == null) {
          throw PlatformException(code: 'UNREACHABLE');
        }
        return r;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    ProviderContainer follower({WatchLinkLive? live, bool led = true}) {
      final c = ProviderContainer.test();
      c.read(watchFollowProvider.notifier).begin(live ?? _live(lastSeq: 3), led: led);
      return c;
    }

    String answer(
      Map<String, Object?> m, {
      int? lastSeq,
      WatchLinkPhase phase = WatchLinkPhase.active,
    }) => encodeWatchLink(_live(lastSeq: lastSeq ?? m['seq']! as int, phase: phase));

    test(
      'log: the next seq, the shown set, the typed numbers, the tap time; applied updates the live',
      () async {
        final c = follower();
        final n = c.read(watchFollowProvider.notifier);
        reply = (m) => answer(m);
        await withClock(Clock.fixed(tap), () => n.log('101:1', values));
        expect(sent.single, {
          'v': 2,
          'kind': 'cmd',
          'op': 'log',
          'owner': _owner,
          'sessionId': _sid,
          'seq': 4,
          'setKey': '101:1',
          'values': {'reps': 9, 'weight': 62.5, 'rir': 2, 'weightUnit': null},
          'rest': null,
          'paused': null,
          'saveToHealth': null,
          'at': tap.millisecondsSinceEpoch,
          'base': null,
        });
        final f = c.read(watchFollowProvider)!;
        expect(f.live.lastSeq, 4);
        expect(f.notice, isNull);
        expect(f.canAct, isTrue);
      },
    );

    test(
      "log says what the watch made of it (the screen vibrates on applied only, as gym mode's save)",
      () async {
        final n = follower().read(watchFollowProvider.notifier);
        reply = (m) => answer(m);
        expect(await n.log('101:1', values), WatchSettle.applied);
        reply = (m) => answer(m, lastSeq: 4);
        expect(await n.log('101:2', values), WatchSettle.refused);
        reply = (_) => null;
        expect(await n.log('101:2', values), WatchSettle.noAnswer);
        expect(
          await n.log('101:2', values),
          isNull,
          reason: 'an unsent command waits: nothing sent',
        );
      },
    );

    test('a refused log says the last set was not logged, and sends nothing again', () async {
      final c = follower();
      final n = c.read(watchFollowProvider.notifier)..holding(true);
      reply = (m) => answer(m, lastSeq: 3);
      await n.log('101:1', values);
      expect(c.read(watchFollowProvider)!.notice, WatchFollowNotice.lastSetNotLogged);
      expect(sent, hasLength(1));
    });

    test(
      'no answer: not sent, buttons wait for Tentar de novo, which sends the same seq and payload',
      () async {
        final c = follower();
        final n = c.read(watchFollowProvider.notifier);
        reply = (_) => null;
        await n.pause(true);
        var f = c.read(watchFollowProvider)!;
        expect(f.notice, WatchFollowNotice.notSent);
        expect(f.reachable, isFalse);
        expect(f.canAct, isFalse);
        await n.pause(false);
        expect(sent, hasLength(1), reason: 'nothing new before the retry');
        reply = (m) => answer(m);
        await n.retry();
        expect(sent, hasLength(2));
        expect(sent[1], sent[0], reason: 'the same seq and payload');
        f = c.read(watchFollowProvider)!;
        expect(f.notice, isNull);
        expect(f.canAct, isTrue);
        await n.pause(false);
        expect(sent[2]['seq'], 5);
      },
    );

    test('no answer within 3 s counts as none', () {
      fakeAsync((async) {
        final c = follower();
        final n = c.read(watchFollowProvider.notifier);
        reply = (_) => Completer<String?>().future;
        unawaited(n.pause(true));
        async.elapse(const Duration(milliseconds: 2900));
        expect(c.read(watchFollowProvider)!.sending, isTrue);
        async.elapse(const Duration(milliseconds: 200));
        expect(c.read(watchFollowProvider)!.notice, WatchFollowNotice.notSent);
      });
    });

    test('without freya_led no button sends, even with canLog true (an older watch app)', () async {
      final c = follower(led: false);
      final n = c.read(watchFollowProvider.notifier);
      expect(c.read(watchFollowProvider)!.live.canLog, isTrue);
      expect(c.read(watchFollowProvider)!.canAct, isFalse);
      await n.log('101:1', values);
      await n.pause(true);
      await n.end();
      expect(sent, isEmpty);
    });

    test('one command at a time', () async {
      final c = follower();
      final n = c.read(watchFollowProvider.notifier);
      final gate = Completer<void>();
      reply = (m) async {
        await gate.future;
        return answer(m);
      };
      final first = n.pause(true);
      await n.pause(false);
      expect(sent, hasLength(1));
      gate.complete();
      await first;
    });

    test('Pular and +30 s name the rest the phone shows', () async {
      const rest = WatchLinkRest(endsAt: 1797500090000, total: 90);
      final c = follower(live: _live(lastSeq: 3, rest: rest));
      final n = c.read(watchFollowProvider.notifier);
      const longer = WatchLinkRest(endsAt: 1797500120000, total: 120);
      reply = (m) => encodeWatchLink(
        _live(lastSeq: m['seq']! as int, rest: m['op'] == 'addRest' ? longer : null),
      );
      await n.addRest();
      await n.skipRest();
      expect(sent.map((m) => (m['op'], m['seq'], m['rest'])).toList(), [
        ('addRest', 4, rest.endsAt),
        ('skipRest', 5, longer.endsAt),
      ]);
      await n.skipRest();
      expect(sent, hasLength(2), reason: 'the rest is over: nothing to skip');
    });

    test(
      "Encerrar treino: the end with the tap's time; the ended reply closes, nothing held, nothing said",
      () async {
        final c = follower();
        final n = c.read(watchFollowProvider.notifier);
        reply = (m) => answer(m, phase: WatchLinkPhase.ended);
        await withClock(Clock.fixed(tap), n.end);
        expect(sent.single['op'], 'end');
        expect(sent.single['at'], tap.millisecondsSinceEpoch);
        expect(sent.single['saveToHealth'], isNull);
        final f = c.read(watchFollowProvider)!;
        expect(f.ended, isTrue);
        expect(f.notice, isNull);
      },
    );

    test(
      'ask: the newer live; out of reach; its workout ended with numbers held says the set was not logged',
      () async {
        final c = follower();
        final n = c.read(watchFollowProvider.notifier);
        reply = (_) => encodeWatchLink(_live(lastSeq: 7));
        await n.ask();
        expect(sent.single, {'v': 2, 'kind': 'status'});
        expect(c.read(watchFollowProvider)!.live.lastSeq, 7);
        reply = (_) => null;
        await n.ask();
        expect(c.read(watchFollowProvider)!.reachable, isFalse);
        expect(c.read(watchFollowProvider)!.ended, isFalse, reason: 'asking goes on');
        n.holding(true);
        reply = (_) => encodeWatchLink(const WatchLinkIdle());
        await n.ask();
        final f = c.read(watchFollowProvider)!;
        expect(f.ended, isTrue);
        expect(f.notice, WatchFollowNotice.lastSetNotLogged);
      },
    );

    test('an unsent command is settled by any later live whose lastSeq reached it', () async {
      final c = follower();
      final n = c.read(watchFollowProvider.notifier);
      reply = (_) => null;
      await n.pause(true);
      expect(c.read(watchFollowProvider)!.unsent?.seq, 4);
      // The message reached the watch after all: its next status shows it applied.
      reply = (_) => encodeWatchLink(_live(lastSeq: 4));
      await n.ask();
      final f = c.read(watchFollowProvider)!;
      expect(f.unsent, isNull);
      expect(f.notice, isNull, reason: 'not "not sent" any more');
      expect(f.canAct, isTrue);
      // One below it settles nothing.
      reply = (_) => null;
      await n.pause(false);
      reply = (_) => encodeWatchLink(_live(lastSeq: 4));
      await n.ask();
      expect(c.read(watchFollowProvider)!.unsent?.seq, 5);
    });

    test('an unsent pause, rest or end can be dropped; an unsent log cannot', () async {
      final c = follower(
        live: _live(lastSeq: 3, rest: const WatchLinkRest(endsAt: 1797500090000, total: 90)),
      );
      final n = c.read(watchFollowProvider.notifier);
      final shown = encodeWatchLink(
        _live(lastSeq: 3, rest: const WatchLinkRest(endsAt: 1797500090000, total: 90)),
      );
      for (final send in [() => n.pause(true), n.skipRest, n.addRest, n.end]) {
        reply = (_) => null;
        await send();
        expect(c.read(watchFollowProvider)!.unsent, isNotNull);
        n.drop();
        final f = c.read(watchFollowProvider)!;
        expect((f.unsent, f.notice), (null, null));
        // In reach again (the next ask): the buttons work
        reply = (_) => shown;
        await n.ask();
        expect(c.read(watchFollowProvider)!.canAct, isTrue);
      }
      reply = (_) => null;
      await n.log('101:1', values);
      n.drop();
      expect(c.read(watchFollowProvider)!.unsent?.op, WatchLinkOp.log);
    });

    test(
      'a log never applied counts as not logged at the end, typed on the phone or not',
      () async {
        // Unsent, the numbers untouched (the watch's draft): the workout then ends without it.
        var c = follower();
        var n = c.read(watchFollowProvider.notifier);
        reply = (_) => null;
        await n.log('101:1', values);
        reply = (_) => encodeWatchLink(const WatchLinkIdle());
        await n.ask();
        expect(c.read(watchFollowProvider)!.notice, WatchFollowNotice.lastSetNotLogged);
        // In flight when the watch ends: an ended live below its seq.
        c = follower();
        n = c.read(watchFollowProvider.notifier);
        reply = (_) => encodeWatchLink(_live(lastSeq: 3, phase: WatchLinkPhase.ended));
        await n.log('101:1', values);
        expect(c.read(watchFollowProvider)!.notice, WatchFollowNotice.lastSetNotLogged);
        // Applied late (unsent, then an ended live that reached it): logged, nothing said.
        c = follower();
        n = c.read(watchFollowProvider.notifier);
        reply = (_) => null;
        await n.log('101:1', values);
        reply = (_) => encodeWatchLink(_live(lastSeq: 4, phase: WatchLinkPhase.ended));
        await n.ask();
        expect(c.read(watchFollowProvider)!.ended, isTrue);
        expect(c.read(watchFollowProvider)!.notice, isNull);
      },
    );

    test('a live older than the one shown is not shown (a late reply)', () async {
      final c = follower(live: _live(lastSeq: 3, sentAt: 1797500005000));
      final n = c.read(watchFollowProvider.notifier);
      reply = (_) => encodeWatchLink(
        _live(
          lastSeq: 3,
          sentAt: 1797500002000,
          rest: const WatchLinkRest(endsAt: 1797500090000, total: 90),
        ),
      );
      await n.ask();
      final f = c.read(watchFollowProvider)!;
      expect(f.live.sentAt, 1797500005000);
      expect(f.live.rest, isNull);
      expect(f.reachable, isTrue, reason: 'it answered');
      reply = (_) => encodeWatchLink(
        _live(
          lastSeq: 3,
          sentAt: 1797500009000,
          rest: const WatchLinkRest(endsAt: 1797500090000, total: 90),
        ),
      );
      await n.ask();
      expect(c.read(watchFollowProvider)!.live.rest, isNotNull);
    });

    test('ended without numbers held: closes and says nothing more', () async {
      final c = follower();
      final n = c.read(watchFollowProvider.notifier);
      reply = (_) => encodeWatchLink(_live(lastSeq: 3, phase: WatchLinkPhase.ended));
      await n.ask();
      final f = c.read(watchFollowProvider)!;
      expect(f.ended, isTrue);
      expect(f.notice, isNull);
    });
  });
}
