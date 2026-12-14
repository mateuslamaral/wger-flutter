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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §7, §12.2

// A Dart model of FreyaWorkoutActivityPlugin's sync/end rules (FreyaLaRules in
// tool/lamaral/swift/live_activity/model.swift, tested in Swift by test/lamaral/live_activity/swift/logic_test.swift).
// Keep the two in step: any change to one changes the other in the same commit (plan R12).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:wger/lamaral/live_activity/protocol.dart';

const _dismissTtlSeconds = 5 * 3600;
const _startedMaxAgeSeconds = 8 * 3600;
const _bootToleranceSeconds = 60;

class FakeActivity {
  FakeActivity(this.id, this.key, this.state, {this.staleDate});

  final String id;
  final String key;
  Map<String, Object?>? state;
  double? staleDate;

  /// active | stale | ended | dismissed
  String activityState = 'active';

  bool get live => activityState == 'active' || activityState == 'stale';
}

class FakeActivityHost {
  FakeActivityHost({required this.now});

  /// Epoch seconds.
  final double Function() now;

  final activities = <FakeActivity>[];

  /// FreyaLaRules.Started: the session, the boot time and when it was requested.
  ({String key, double boot, double at})? started;

  /// sysctl kern.boottime (epoch seconds); a reboot changes it.
  double bootTime = 1000;
  ({String key, double at})? dismissed;
  bool enabled = true;
  bool appActive = true;

  /// The next request throws ActivityAuthorizationError (→ notStarted).
  bool throwAuthError = false;

  /// The next request throws another error (→ START_FAILED).
  bool throwStartFailed = false;

  int requests = 0;
  int updates = 0;
  final ends = <Map<String, Object?>>[];
  final syncs = <Map<String, Object?>>[];
  final statuses = <String>[];
  int _ids = 0;

  String? get startedKey => started?.key;

  /// A killed process left this behind: a live activity for [key] and its started record.
  void seedLeftover(String key) {
    activities.add(FakeActivity('left${_ids++}', key, null));
    started = (key: key, boot: bootTime, at: now());
  }

  /// The phone restarts: every activity is gone, the boot time moves (UserDefaults survive).
  void simulateReboot() {
    activities.clear();
    bootTime += 3600;
  }

  /// Live Activities switched off for the app in iOS Settings: iOS removes ours.
  void simulateDisable() {
    enabled = false;
    activities.clear();
  }

  /// The person swipes the live activity away while the app is suspended (no observer runs).
  void simulateSwipe() {
    for (final a in activities.where((a) => a.live)) {
      a.activityState = 'dismissed';
    }
  }

  /// The observer fast path: the swipe is seen while the app runs.
  void simulateSwipeObserved() {
    for (final a in activities.where((a) => a.live)) {
      a.activityState = 'dismissed';
      dismissed = (key: a.key, at: now());
      started = null;
    }
  }

  List<FakeActivity> get live => activities.where((a) => a.live).toList();

  int _size(Map<String, Object?>? a, Map<String, Object?>? s) =>
      (a == null ? 0 : utf8.encode(jsonEncode(a)).length) +
      (s == null ? 0 : utf8.encode(jsonEncode(s)).length);

  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map).cast<String, Object?>();
    switch (call.method) {
      case kLaMethodSync:
        syncs.add(args);
        final status = _sync(args);
        statuses.add(status);
        return {'status': status};
      case kLaMethodEnd:
        _end(args);
        return null;
    }
    throw MissingPluginException();
  }

  String _sync(Map<String, Object?> args) {
    final attributes = (args['attributes']! as Map).cast<String, Object?>();
    final state = (args['state']! as Map).cast<String, Object?>();
    final n = _size(attributes, state);
    if (n > kLaMaxEncodedBytes) {
      throw PlatformException(code: kLaErrorBadArgs, message: 'content too large: $n bytes');
    }
    final key = attributes['sessionKey']! as String;
    final foreground = args['foreground']! as bool;
    // 2.
    if (!enabled) {
      started = null;
      return kLaStatusDisabled;
    }
    // 3.
    final d = dismissed;
    if (d != null) {
      if (now() - d.at < _dismissTtlSeconds) {
        if (d.key == key) {
          return kLaStatusDismissed;
        }
      } else {
        dismissed = null;
      }
    }
    // 4.
    for (final other in live.where((a) => a.key != key)) {
      other.activityState = 'ended';
      activities.remove(other);
    }
    final mine = live.where((a) => a.key == key).toList();
    if (mine.isNotEmpty) {
      mine.skip(1).forEach(activities.remove);
      mine.first
        ..state = state
        ..staleDate = args['staleDate'] as double?;
      updates++;
      return kLaStatusUpdated;
    }
    // 5.
    final st = started;
    if (st != null && st.key == key) {
      final rebooted = (st.boot - bootTime).abs() > _bootToleranceSeconds;
      final tooOld = now() - st.at > _startedMaxAgeSeconds;
      final systemEnded = activities.any((a) => a.activityState == 'ended' && a.key == key);
      started = null;
      if (!(rebooted || tooOld || systemEnded)) {
        dismissed = (key: key, at: now());
        return kLaStatusDismissed;
      }
    }
    // 6.
    if (!foreground || !appActive) {
      return kLaStatusNotStarted;
    }
    // 7.
    activities.removeWhere((a) => a.activityState == 'ended');
    requests++;
    if (throwAuthError) {
      throwAuthError = false;
      return kLaStatusNotStarted;
    }
    if (throwStartFailed) {
      throwStartFailed = false;
      throw PlatformException(code: kLaErrorStartFailed, message: 'request failed');
    }
    activities.add(
      FakeActivity('a${_ids++}', key, state, staleDate: args['staleDate'] as double?),
    );
    started = (key: key, boot: bootTime, at: now());
    return kLaStatusStarted;
  }

  void _end(Map<String, Object?> args) {
    ends.add(args);
    final reason = args['reason'];
    started = null;
    if (reason == kLaReasonFinished || reason == kLaReasonAbandoned) {
      dismissed = null;
    }
    final state = args['state'] as Map?;
    for (final a in live) {
      if (state != null) {
        a.state = state.cast<String, Object?>();
      }
      a.activityState = 'ended';
      if (args['policy'] == kLaPolicyImmediate) {
        activities.remove(a);
      }
    }
  }
}
