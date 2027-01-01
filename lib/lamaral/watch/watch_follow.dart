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

// Freya (lamaral fork) — step 5 (tool/lamaral/watch/STEP5-PLAN.md §2.9, §4): the phone follows a workout the watch
// leads. The watch is its only writer; the phone shows its last `live` and sends numbered commands by message only.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/link.dart';

/// What a reply says about a command the phone sent (§2.9 "Settling").
enum WatchSettle {
  /// The watch took it: a `live` of the same workout whose `lastSeq` reached its seq.
  applied,

  /// The watch refused it (its rules, §3): the same workout, `lastSeq` still below.
  refused,

  /// The workout is gone: `idle`, another workout or account, or it ended without taking it.
  gone,

  /// No reply that says anything: not sent ("Não enviado ao relógio"); a retry sends the same seq.
  noAnswer,
}

WatchSettle settleWatchCommand(WatchLinkCommand sent, String? reply) {
  final m = reply == null ? null : parseWatchLink(reply).message;
  if (m is WatchLinkIdle) {
    return WatchSettle.gone;
  }
  if (m is! WatchLinkLive) {
    return WatchSettle.noAnswer;
  }
  if (m.sessionId != sent.sessionId || m.owner != sent.owner) {
    return WatchSettle.gone;
  }
  if (m.lastSeq >= sent.seq!) {
    return WatchSettle.applied;
  }
  return m.phase == WatchLinkPhase.ended ? WatchSettle.gone : WatchSettle.refused;
}

/// The seq of the phone's next command: above the last one the watch applied and the last one the phone sent (which
/// may still apply). The watch takes any seq above its own last, once.
int nextWatchSeq(WatchLinkLive live, {required int? lastSent}) =>
    (lastSent != null && lastSent > live.lastSeq ? lastSent : live.lastSeq) + 1;

/// What the follower says besides the watch's screen (§4.4, §2.9).
enum WatchFollowNotice {
  /// "A última série não foi registrada": the watch refused the phone's `log`, or its workout ended while the phone
  /// held numbers it hadn't logged. They are not sent again.
  lastSetNotLogged,

  /// "Não enviado ao relógio": no answer in time; what was typed stays, Tentar de novo sends the same command.
  notSent,
}

/// The phone following the watch's own workout: the watch's last `live` and what the phone is doing about it.
@immutable
class WatchFollow {
  const WatchFollow({
    required this.live,
    required this.led,
    this.reachable = true,
    this.sending = false,
    this.ended = false,
    this.notice,
    this.unsent,
  });

  final WatchLinkLive live;

  /// The watch reported `freya_led`: it applies the phone's commands. Without it the follower is read-only (§2.10),
  /// whatever `live.canLog` says.
  final bool led;

  /// The last ask was answered ("Relógio fora de alcance" otherwise; asking goes on).
  final bool reachable;

  /// A command is in flight: one at a time.
  final bool sending;

  /// The watch's workout ended (or gave way): the follower closes.
  final bool ended;

  final WatchFollowNotice? notice;

  /// The command that got no answer, for Tentar de novo (same seq and payload).
  final WatchLinkCommand? unsent;

  /// Whether a button may send now.
  bool get canAct => led && reachable && !sending && !ended && unsent == null;

  WatchFollow copyWith({
    WatchLinkLive? live,
    bool? reachable,
    bool? sending,
    bool? ended,
    WatchFollowNotice? Function()? notice,
    WatchLinkCommand? Function()? unsent,
  }) => WatchFollow(
    live: live ?? this.live,
    led: led,
    reachable: reachable ?? this.reachable,
    sending: sending ?? this.sending,
    ended: ended ?? this.ended,
    notice: notice == null ? this.notice : notice(),
    unsent: unsent == null ? this.unsent : unsent(),
  );
}

/// How long a command or an ask waits for the watch's reply.
const watchFollowAnswerWithin = Duration(seconds: 3);

/// The follower (step 5). Null when the phone follows nothing. It never writes a row, a session or a rest: every set
/// is the watch's (§2.1).
class WatchFollowNotifier extends Notifier<WatchFollow?> {
  int? _lastSent;

  /// Numbers typed on the phone and not logged yet (the set page says so): a refusal or an end then says the last
  /// set wasn't logged.
  bool _holding = false;

  /// The phone's `log` in flight or unsent, until a `live` shows the watch applied it (its `lastSeq` reached it) or
  /// refused it. An end before that says the last set wasn't logged, typed on the phone or not.
  WatchLinkCommand? _log;

  FreyaWatchChannel get _channel => ref.read(freyaWatchChannelProvider);

  @override
  WatchFollow? build() => null;

  /// Follows the watch's workout [live] (status first found it, §2.7); [led]: `freya_led`.
  void begin(WatchLinkLive live, {required bool led}) {
    _lastSent = null;
    _holding = false;
    _log = null;
    state = WatchFollow(live: live, led: led);
  }

  void stop() => state = null;

  void holding(bool held) => _holding = held;

  /// `status`: the watch's workout as it is now (every 3 s while the follower shows, §2.7).
  Future<void> ask() async {
    final f = state;
    if (f == null || f.ended) {
      return;
    }
    final reply = await _send(encodeWatchLink(const WatchLinkStatus()));
    final now = state;
    if (now == null || now.ended || now.live.sessionId != f.live.sessionId) {
      return;
    }
    final m = reply == null ? null : parseWatchLink(reply).message;
    if (m is WatchLinkLive && m.sessionId == now.live.sessionId && m.owner == now.live.owner) {
      final settled = _settleByLive(now, m);
      if (m.phase == WatchLinkPhase.ended) {
        return _end(settled, m);
      }
      state = settled.copyWith(live: _newer(settled.live, m), reachable: true);
    } else if (m is WatchLinkIdle || m is WatchLinkLive) {
      _end(now, null); // gone: its workout ended (or another one runs)
    } else {
      state = now.copyWith(reachable: false);
    }
  }

  /// What the watch made of it ([WatchSettle.applied]: logged there), or null when nothing was sent.
  Future<WatchSettle?> log(String setKey, WatchLinkValues values) => _command(
    (seq, live) => WatchLinkCommand.log(
      owner: live.owner,
      sessionId: live.sessionId,
      seq: seq,
      setKey: setKey,
      values: values,
      at: clock.now().millisecondsSinceEpoch,
    ),
  );

  Future<void> skipRest() => _restCommand(skip: true);

  Future<void> addRest() => _restCommand(skip: false);

  Future<void> pause(bool paused) => _command(
    (seq, live) => WatchLinkCommand.pause(
      owner: live.owner,
      sessionId: live.sessionId,
      seq: seq,
      paused: paused,
    ),
  );

  /// Encerrar treino, after the phone's confirmation: the watch ends at this tap and saves to Health at once.
  Future<void> end() => _command(
    (seq, live) => WatchLinkCommand.watchEnd(
      owner: live.owner,
      sessionId: live.sessionId,
      seq: seq,
      at: clock.now().millisecondsSinceEpoch,
    ),
  );

  /// Tentar de novo: the command that got no answer, the same seq and payload (the watch takes a seq once).
  Future<void> retry() async {
    final f = state;
    final c = f?.unsent;
    if (f == null || c == null || f.sending || f.ended) {
      return;
    }
    state = f.copyWith(sending: true, notice: () => null);
    await _settle(c);
  }

  /// Drops an unsent pause, rest or end ("Não enviado ao relógio"): the buttons work again. An unsent `log` is not
  /// dropped this way (Tentar de novo, or close and log it on the watch). Sent by message only, the dropped command
  /// may still reach the watch; a later `live` then shows it.
  void drop() {
    final f = state;
    final c = f?.unsent;
    if (f == null || c == null || f.sending || c.op == WatchLinkOp.log) {
      return;
    }
    state = f.copyWith(unsent: () => null, notice: () => null);
  }

  /// [m] of the same workout settles what the phone sent: an unsent command its `lastSeq` reached was applied after
  /// all (no retry, no notice), and so was a `log` in flight.
  WatchFollow _settleByLive(WatchFollow f, WatchLinkLive m) {
    final log = _log;
    if (log != null && m.lastSeq >= log.seq!) {
      _log = null;
      _holding = false;
    }
    final unsent = f.unsent;
    if (unsent == null || m.lastSeq < unsent.seq!) {
      return f;
    }
    return f.copyWith(
      reachable: true,
      unsent: () => null,
      notice: () => f.notice == WatchFollowNotice.notSent ? null : f.notice,
    );
  }

  /// The `live` to show: [m], unless the watch sent it before the one shown (a late reply).
  static WatchLinkLive _newer(WatchLinkLive shown, WatchLinkLive m) =>
      m.sentAt < shown.sentAt ? shown : m;

  Future<void> _restCommand({required bool skip}) {
    final rest = state?.live.rest;
    if (rest == null) {
      return Future.value();
    }
    return _command(
      (seq, live) => skip
          ? WatchLinkCommand.skipRest(
              owner: live.owner,
              sessionId: live.sessionId,
              seq: seq,
              rest: rest.endsAt,
            )
          : WatchLinkCommand.addRest(
              owner: live.owner,
              sessionId: live.sessionId,
              seq: seq,
              rest: rest.endsAt,
            ),
    );
  }

  Future<WatchSettle?> _command(
    WatchLinkCommand Function(int seq, WatchLinkLive live) build,
  ) async {
    final f = state;
    if (f == null || !f.canAct) {
      return null;
    }
    final c = build(nextWatchSeq(f.live, lastSent: _lastSent), f.live);
    _lastSent = c.seq;
    if (c.op == WatchLinkOp.log) {
      _log = c;
    }
    state = f.copyWith(sending: true, notice: () => null);
    return _settle(c);
  }

  Future<WatchSettle?> _settle(WatchLinkCommand c) async {
    final reply = await _send(encodeWatchLink(c));
    final f = state;
    if (f == null || f.live.sessionId != c.sessionId) {
      return null;
    }
    final m = reply == null ? null : parseWatchLink(reply).message;
    final settle = settleWatchCommand(c, reply);
    switch (settle) {
      case WatchSettle.applied:
        final live = m! as WatchLinkLive;
        final settled = _settleByLive(f, live);
        if (live.phase == WatchLinkPhase.ended) {
          _end(settled.copyWith(sending: false, unsent: () => null), live);
          return settle;
        }
        state = settled.copyWith(
          live: _newer(f.live, live),
          reachable: true,
          sending: false,
          unsent: () => null,
        );
      case WatchSettle.refused:
        final live = m! as WatchLinkLive;
        final notLogged = c.op == WatchLinkOp.log;
        if (notLogged) {
          _holding = false; // not sent again
          _log = null;
        }
        state = f.copyWith(
          live: _newer(f.live, live),
          reachable: true,
          sending: false,
          unsent: () => null,
          notice: () => notLogged ? WatchFollowNotice.lastSetNotLogged : null,
        );
      case WatchSettle.gone:
        _end(f.copyWith(sending: false, unsent: () => null), null);
      case WatchSettle.noAnswer:
        state = f.copyWith(
          reachable: false,
          sending: false,
          unsent: () => c,
          notice: () => WatchFollowNotice.notSent,
        );
    }
    return settle;
  }

  void _end(WatchFollow f, WatchLinkLive? last) {
    // Typed and not logged, or a log the watch never applied (in flight, unsent), edited or not: the last `live`
    // settled it first (_settleByLive) when its lastSeq reached it.
    final notLogged = _holding || _log != null;
    _holding = false;
    _log = null;
    state = f.copyWith(
      live: last,
      ended: true,
      notice: () => notLogged ? WatchFollowNotice.lastSetNotLogged : null,
    );
  }

  /// One message with its reply, or null after [watchFollowAnswerWithin] or on any failure.
  Future<String?> _send(String json) async {
    try {
      final r = await _channel.sendLink(json).timeout(watchFollowAnswerWithin);
      return r.reply;
    } on TimeoutException {
      return null;
    }
  }
}

final watchFollowProvider = NotifierProvider<WatchFollowNotifier, WatchFollow?>(
  WatchFollowNotifier.new,
);
