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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §6.3, §6.4, §7

// The bridge between hook H2 and FreyaWorkoutActivityPlugin: phase tracking, dedupe, a coalescing queue, the
// foreground refresh timer and flush(). One Live Activity per gym-mode session (decision D1).

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:wger/lamaral/live_activity/content.dart';
import 'package:wger/lamaral/live_activity/protocol.dart';
import 'package:wger/lamaral/surfaces.dart';

final _logger = Logger('Freya.liveActivity');

/// flush() gives up after this, under G's 3 s per-surface cap (freyaSurfaceFlushTimeout), so the bridge's own
/// timeout and log are the ones that fire.
const kLaFlushTimeout = Duration(milliseconds: 2500);

/// How the last sync attempt ended.
enum _Outcome { none, shown, deferred, startFailed }

/// One queued channel call.
class _Op {
  _Op.sync(this.content, {required this.foreground}) : end = null;

  _Op.end(Map<String, Object?> this.end) : content = null, foreground = false;

  final FreyaActivityContent? content;
  final bool foreground;
  final Map<String, Object?>? end;

  bool get isSync => content != null;
}

/// Whole-workout Live Activity surface (LiveActivityModule.createWorkoutSurface).
class FreyaWorkoutActivity extends FreyaWorkoutSurface {
  FreyaWorkoutActivity({
    MethodChannel? channel,
    DateTime Function()? now,
    bool? isIOS,
    void Function()? onOwnershipChanged,
  }) : _channel = channel ?? const MethodChannel(kLaChannel),
       _now = now ?? (() => clock.now()),
       _isIOSOverride = isIOS,
       _onOwnershipChanged = onOwnershipChanged;

  final MethodChannel _channel;
  final DateTime Function() _now;
  final bool? _isIOSOverride;

  /// Called (in a microtask) when ownsRestActivity flips, so the controller re-runs and #1409's visibility follows
  /// (LiveActivityModule wires it to WorkoutNotificationController.update).
  final void Function()? _onOwnershipChanged;

  bool get _isIOS => _isIOSOverride ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  /// MissingPluginException seen (iOS < 16.2 or the plugin is absent): no more calls this process.
  bool _unavailable = false;

  /// Any end sent this process (T0 cleanup runs at most once and never after a finish/abandon end).
  bool _endedOnce = false;

  /// The latest content built for the running session (sent or not); null when no session is running.
  FreyaActivityContent? _session;

  /// The plugin answered started/updated for this session (ownsRestActivity).
  bool _shownThisSession = false;

  /// The content of the last sync the plugin answered started/updated.
  FreyaActivityContent? _lastSent;
  DateTime? _lastSentAt;
  String? _lastStatus;
  _Outcome _outcome = _Outcome.none;

  /// The content of the last queued sync (pending or in flight or answered).
  FreyaActivityContent? _lastQueued;

  /// Content the plugin refused with BAD_ARGS: never re-sent.
  FreyaActivityContent? _badContent;
  String? _dismissedKey;
  FreyaGymSnapshot? _snapshot;
  bool _wasResumed = false;

  final List<_Op> _pending = [];
  Future<void>? _inFlight;
  Timer? _timer;

  /// Due time of the armed timer, and of the last one that fired: a timer is never re-armed to a due time not
  /// after the one that just fired (a refresh that cannot move the date forward must not loop).
  DateTime? _armedDue;
  DateTime? _firedDue;

  @visibleForTesting
  FreyaActivityContent? get lastSent => _lastSent;

  @visibleForTesting
  String? get dismissedKey => _dismissedKey;

  @visibleForTesting
  bool get refreshTimerActive => _timer?.isActive ?? false;

  @visibleForTesting
  String? get lastStatus => _lastStatus;

  /// G-REQ-2 / v3.1 errata, implementation review fix 5: true only once the plugin answered started/updated for
  /// this session (and the plugin is present). Then #1409 gets visible:false and its first such call ends its
  /// activity; until then (and when disabled / not started) #1409 runs as upstream.
  @override
  bool get ownsRestActivity => _isIOS && !_unavailable && _shownThisSession;

  /// Runs [change], then tells the controller if ownsRestActivity flipped.
  void _watchOwnership(void Function() change) {
    final before = ownsRestActivity;
    change();
    final notify = _onOwnershipChanged;
    if (ownsRestActivity != before && notify != null) {
      scheduleMicrotask(() {
        try {
          notify();
        } catch (e, st) {
          _logger.warning('Live Activity ownership callback failed', e, st);
        }
      });
    }
  }

  @override
  void onState(FreyaGymSnapshot s) {
    if (!_isIOS || _unavailable) {
      return;
    }
    _snapshot = s;
    final cameResumed = s.resumed && !_wasResumed;
    _wasResumed = s.resumed;
    if (!s.inForeground) {
      // The app may be suspended any second; a pending Dart timer would only fire on resume (T15 handles that).
      _cancelTimer();
    }
    _process(s, cameResumed: cameResumed);
  }

  void _process(FreyaGymSnapshot s, {required bool cameResumed}) {
    final now = _now();
    final content = buildFreyaActivityContent(
      s.state,
      visible: s.visible,
      now: now,
      i18n: s.i18n,
      languageCode: s.locale.languageCode,
    );
    if (content == null) {
      _onNoContent(s, now);
      return;
    }
    if (_session != null && _session!.attributes.sessionKey != content.attributes.sessionKey) {
      // Another day/iteration: Swift ends the other session's activity at the next sync.
      _resetSessionState();
    }
    _session = content;
    if (content.attributes.sessionKey == _dismissedKey) {
      _cancelTimer();
      return;
    }
    if (_badContent != null && content == _badContent) {
      return;
    }
    if (!_shouldSend(content, now, cameResumed: cameResumed)) {
      _armTimerIfIdle(s);
      return;
    }
    _enqueue(_Op.sync(content, foreground: s.inForeground));
  }

  bool _shouldSend(FreyaActivityContent content, DateTime now, {required bool cameResumed}) {
    if (_outcome == _Outcome.deferred || _outcome == _Outcome.startFailed) {
      // notStarted / disabled / START_FAILED: retried at the next foreground (resumed) transition only.
      final sameSession = _lastQueued?.attributes.sessionKey == content.attributes.sessionKey;
      return cameResumed || !sameSession;
    }
    if (content != _lastQueued) {
      return true;
    }
    if (_busy) {
      return false;
    }
    if (_outcome != _Outcome.shown) {
      return true;
    }
    return _refreshDue(_lastQueued!, now);
  }

  /// The plugin last got a staleDate that is within kStaleRefreshMargin of now (or past).
  bool _refreshDue(FreyaActivityContent sent, DateTime now) {
    final stale = sent.staleDate;
    if (stale == null || sent.state.phase == FreyaActivityPhase.resting) {
      return false;
    }
    return !now.isBefore(stale.subtract(kStaleRefreshMargin));
  }

  void _onNoContent(FreyaGymSnapshot s, DateTime now) {
    _cancelTimer();
    final session = _session;
    if (session != null) {
      // Content is null because the state was cleared or gym mode was closed.
      // T9: the workout reached the summary (clear() while still visible) → finished.
      // T10 + owner answer to plan §20 Q3 (2026-12-14): closing gym mode with X after logging sets also shows
      // "Treino concluído" (10 min); with nothing logged the activity goes at once (abandoned).
      final finished = s.visible || session.state.doneSets > 0;
      if (finished) {
        final last = session.state.asFinished(
          languageCode: s.locale.languageCode,
          i18n: s.i18n,
          now: now,
        );
        _sendEnd(
          state: last.toMap(),
          policy: kLaPolicyAfter,
          afterSeconds: kFinishedLinger.inSeconds.toDouble(),
          reason: kLaReasonFinished,
        );
      } else {
        _sendEnd(policy: kLaPolicyImmediate, reason: kLaReasonAbandoned);
      }
      _session = null;
      _dismissedKey = null;
      _resetSessionState();
      return;
    }
    if (!_endedOnce && s.resumed) {
      // T0: orphans of an earlier process, only once the app is really open (upstream's cleanUpWhenIdle rule);
      // a background launch for a notification action never ends the activity (plan v3 #4).
      _sendEnd(policy: kLaPolicyImmediate, reason: kLaReasonCleanup);
    }
  }

  void _resetSessionState() {
    _watchOwnership(() => _shownThisSession = false);
    _firedDue = null;
    _lastSent = null;
    _lastSentAt = null;
    _lastQueued = null;
    _lastStatus = null;
    _outcome = _Outcome.none;
    _badContent = null;
  }

  void _sendEnd({
    Map<String, Object?>? state,
    required String policy,
    double? afterSeconds,
    required String reason,
  }) {
    _endedOnce = true;
    _enqueue(
      _Op.end({
        'state': state,
        'policy': policy,
        'afterSeconds': afterSeconds,
        'reason': reason,
      }),
    );
  }

  bool get _busy => _inFlight != null || _pending.isNotEmpty;

  /// Coalescing queue: a pending sync is replaced by any newer call (latest wins); ends are never dropped.
  void _enqueue(_Op op) {
    if (_pending.isNotEmpty && _pending.last.isSync) {
      _pending.removeLast();
    }
    _pending.add(op);
    if (op.isSync) {
      _lastQueued = op.content;
    }
    _pump();
  }

  void _pump() {
    if (_inFlight != null || _pending.isEmpty) {
      return;
    }
    final op = _pending.removeAt(0);
    _inFlight = _run(op).whenComplete(() {
      _inFlight = null;
      _pump();
    });
  }

  Future<void> _run(_Op op) async {
    if (_unavailable) {
      return;
    }
    try {
      if (op.isSync) {
        await _runSync(op);
      } else {
        await _channel.invokeMethod<void>(kLaMethodEnd, op.end);
      }
    } on MissingPluginException {
      _watchOwnership(() => _unavailable = true);
      _pending.clear();
      _cancelTimer();
      _logger.fine('Live Activity plugin absent (iOS < 16.2 or feature not built)');
    } on PlatformException catch (e) {
      _onPlatformError(op, e);
    } catch (e, st) {
      _logger.warning('Live Activity call failed', e, st);
      if (op.isSync) {
        _lastQueued = null;
        _outcome = _Outcome.none;
      }
    }
  }

  Future<void> _runSync(_Op op) async {
    final content = op.content!;
    final result = await _channel.invokeMapMethod<String, Object?>(kLaMethodSync, {
      'attributes': content.attributes.toMap(),
      'state': content.state.toMap(),
      'staleDate': content.staleDate == null
          ? null
          : content.staleDate!.millisecondsSinceEpoch / 1000,
      'foreground': op.foreground,
    });
    final status = result?['status'] as String?;
    _lastStatus = status;
    switch (status) {
      case kLaStatusStarted || kLaStatusUpdated:
        _watchOwnership(() => _shownThisSession = true);
        _outcome = _Outcome.shown;
        _lastSent = content;
        _lastSentAt = _now();
        final s = _snapshot;
        if (s != null && s.inForeground && identical(_lastQueued, content)) {
          _armTimer(content);
        }
      case kLaStatusDismissed:
        // T12: stop syncing this session; finish/abandon still send `end` (it clears Swift's entry).
        _dismissedKey = content.attributes.sessionKey;
        _outcome = _Outcome.none;
        _lastSent = null;
        _cancelTimer();
      case kLaStatusNotStarted || kLaStatusDisabled:
        _outcome = _Outcome.deferred;
        _lastSent = null;
      default:
        _logger.warning('Live Activity: unknown sync status $status');
        _outcome = _Outcome.none;
        _lastQueued = null;
    }
  }

  void _onPlatformError(_Op op, PlatformException e) {
    if (e.code == kLaErrorBadArgs) {
      _logger.severe('Live Activity refused the content: ${e.message}');
      if (op.isSync) {
        _badContent = op.content;
        _lastQueued = null;
        _outcome = _Outcome.none;
      }
      return;
    }
    if (!op.isSync) {
      _logger.warning('Live Activity end failed: ${e.code}');
      return;
    }
    _logger.warning('Live Activity sync failed: ${e.code}');
    _lastSent = null;
    if (e.code == kLaErrorStartFailed) {
      _outcome = _Outcome.startFailed;
    } else {
      _lastQueued = null;
      _outcome = _Outcome.none;
    }
  }

  // ---- T17: foreground refresh timer (plan v3 #3) ----

  void _armTimerIfIdle(FreyaGymSnapshot s) {
    final sent = _lastSent;
    if (s.inForeground &&
        _timer == null &&
        _outcome == _Outcome.shown &&
        sent != null &&
        sent == _session) {
      _armTimer(sent);
    }
  }

  void _armTimer(FreyaActivityContent sent) {
    _cancelTimer();
    final DateTime due;
    if (sent.state.phase == FreyaActivityPhase.resting && sent.state.restEnd != null) {
      due = sent.state.restEnd!.add(kRestOverNudge);
    } else if (sent.staleDate != null && sent.state.phase != FreyaActivityPhase.finished) {
      due = sent.staleDate!.subtract(kStaleRefreshMargin);
    } else {
      return;
    }
    final fired = _firedDue;
    if (fired != null && !due.isAfter(fired)) {
      return;
    }
    _armedDue = due;
    var delay = due.difference(_now());
    if (delay < const Duration(seconds: 1)) {
      delay = const Duration(seconds: 1);
    }
    _timer = Timer(delay, _onTimer);
  }

  void _onTimer() {
    _timer = null;
    _firedDue = _armedDue;
    final s = _snapshot;
    if (s == null || !s.inForeground || _unavailable) {
      return;
    }
    _process(s, cameResumed: false);
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Waits until no call is in flight or pending (G-REQ-3: handleAction awaits this before actionHandled).
  @override
  Future<void> flush() async {
    Future<void> drain() async {
      while (_inFlight != null) {
        await _inFlight;
      }
    }

    try {
      await drain().timeout(kLaFlushTimeout);
    } on TimeoutException {
      _logger.warning('Live Activity flush timed out after ${kLaFlushTimeout.inMilliseconds} ms');
    }
  }

  @visibleForTesting
  DateTime? get lastSentAt => _lastSentAt;
}
