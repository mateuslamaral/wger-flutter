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

// Freya (lamaral fork) — health runbooks/freya-phone-watch-interaction-REVIEW.md §4.2 and rank 9: gym mode's stored
// rest, apart from the page on screen. 80_watch patches upstream gym state to hold one (`freyaRest`), set when a set
// is logged under the shared rest rule ([watchRestRule]), moved by +30 s, cleared by Pular, saved with the workout.
// The rest getters (`restStartedAt`/`restEndsAt`) read it first, so the notification and the Live Activity follow it
// on any page; [FreyaRestAlarm] is the one rest-end vibration, on any gym-mode page.

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/watch/link.dart' show watchRestRule;

final _logger = Logger('FreyaStoredRest');

/// The page-level rest-end vibrations (upstream's countdown page, Freya's rest page) give way to [FreyaRestAlarm].
const freyaRestAlertsElsewhere = true;

/// One rest: from [startedAt] for [total]. Named by [endsAtMillis] on the link (PROTOCOL §8).
@immutable
class FreyaStoredRest {
  const FreyaStoredRest({required this.setKey, required this.startedAt, required this.total});

  /// The logged set that started it, as the link names sets (`<slotEntryId>:<n>`).
  final String setKey;
  final DateTime startedAt;
  final Duration total;

  DateTime get endsAt => startedAt.add(total);

  /// Whole ms since 1970, the rest's name on the link.
  int get endsAtMillis => endsAt.millisecondsSinceEpoch;

  /// `+30 s`: counted from now when the rest is already over; the start stays.
  FreyaStoredRest extendedBy(Duration extra, DateTime now) {
    final end = (endsAt.isAfter(now) ? endsAt : now).add(extra);
    return FreyaStoredRest(setKey: setKey, startedAt: startedAt, total: end.difference(startedAt));
  }

  Map<String, Object?> toJson(DateTime workoutStart) => {
    'setKey': setKey,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'totalMs': total.inMilliseconds,
    'workoutStart': workoutStart.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is FreyaStoredRest &&
      other.setKey == setKey &&
      other.startedAt.isAtSameMomentAs(startedAt) &&
      other.total == total;

  @override
  int get hashCode => Object.hash(setKey, startedAt.millisecondsSinceEpoch, total);

  @override
  String toString() => 'FreyaStoredRest($setKey, ends $endsAt)';
}

/// Whether the set after [config] in [slot] (gym mode's order) is the next member of the same superset round: the slot
/// is a superset and the next set is another entry with the same set number. No rest, and no timer page, goes between
/// them. The watch's rule (Session.swift `restSeconds`): two entries in a slot that is not a superset keep their rest.
bool freyaRoundContinues(SlotData slot, SetConfigData config) {
  if (!slot.isSuperset) {
    return false;
  }
  final configs = slot.setConfigs;
  final i = configs.indexWhere((c) => identical(c, config));
  if (i < 0 || i + 1 >= configs.length) {
    return false;
  }
  final next = configs[i + 1];
  if (next.slotEntryId == config.slotEntryId) {
    return false;
  }
  int nr(int upTo, int entry) => configs.take(upTo + 1).where((c) => c.slotEntryId == entry).length;
  return nr(i, config.slotEntryId) == nr(i + 1, next.slotEntryId);
}

/// The rest that follows logging [logPage] (shared rule: planned > 0, 0 = none, nothing planned = the default
/// countdown when on, never inside a superset round), or null.
FreyaStoredRest? freyaRestAfter(GymModeState s, SlotPageEntry logPage, DateTime now) {
  final config = logPage.setConfigData;
  final setKey = RegExp(r'^log:(\d{1,10}:\d{1,4})$').firstMatch(logPage.key)?.group(1);
  if (config == null || setKey == null) {
    return null;
  }
  final slot = s.routine.dayDataGym
      .expand((d) => d.slots)
      .where((sl) => sl.setConfigs.any((c) => identical(c, config)))
      .firstOrNull;
  final seconds = watchRestRule(
    planned: config.restTime?.round(),
    defaultSeconds: s.useCountdownBetweenSets ? s.countdownDuration.inSeconds : null,
    insideSupersetRound: slot != null && freyaRoundContinues(slot, config),
  );
  return seconds == null
      ? null
      : FreyaStoredRest(
          setKey: setKey,
          startedAt: now,
          total: Duration(seconds: seconds),
        );
}

/// [s] with [rest] stored (null clears it).
GymModeState freyaWithRest(GymModeState s, FreyaStoredRest? rest) =>
    rest == null ? s.copyWith(clearFreyaRest: true) : s.copyWith(freyaRest: rest);

/// Saved apart from upstream's workout progress (its stored model is generated code), tied to the workout's start.
const freyaStoredRestKey = 'freya_stored_rest';

Future<void> freyaSaveRest(GymModeState s) async {
  try {
    final r = s.freyaRest;
    final prefs = PreferenceHelper.asyncPref;
    await (r == null
        ? prefs.remove(freyaStoredRestKey)
        : prefs.setString(freyaStoredRestKey, jsonEncode(r.toJson(s.workoutStart))));
  } catch (e) {
    _logger.warning('stored rest not saved (${e.runtimeType})');
  }
}

/// The rest saved for the workout that started at [workoutStart], or null (none, another workout, unreadable).
Future<FreyaStoredRest?> freyaLoadRest(DateTime workoutStart) async {
  try {
    final raw = await PreferenceHelper.asyncPref.getString(freyaStoredRestKey);
    if (raw == null) {
      return null;
    }
    final m = jsonDecode(raw) as Map<String, Object?>;
    final start = DateTime.parse(m['workoutStart']! as String);
    if (!start.isAtSameMomentAs(workoutStart)) {
      return null;
    }
    return FreyaStoredRest(
      setKey: m['setKey']! as String,
      startedAt: DateTime.parse(m['startedAt']! as String),
      total: Duration(milliseconds: m['totalMs']! as int),
    );
  } catch (e) {
    _logger.fine('stored rest unreadable (${e.runtimeType})');
    return null;
  }
}

/// Gym mode's one rest-end vibration (when "alert at the end of a rest" is on), on any page, once per end.
Widget freyaRestAlarm(Widget child) => FreyaRestAlarm(child: child);

class FreyaRestAlarm extends ConsumerStatefulWidget {
  const FreyaRestAlarm({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<FreyaRestAlarm> createState() => _FreyaRestAlarmState();
}

class _FreyaRestAlarmState extends ConsumerState<FreyaRestAlarm> {
  Timer? _timer;
  DateTime? _armedFor;

  /// Ends already alerted (or already over when first seen): each alerts at most once.
  final _done = <int>{};

  @override
  void initState() {
    super.initState();
    _arm(ref.read(gymStateProvider).restEndsAt);
  }

  /// [end]: the state's `restEndsAt`, i.e. the stored rest on any page, else the countdown page on screen (one reached
  /// by swiping, without a logged set, alerts too).
  void _arm(DateTime? end) {
    if (end == _armedFor) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _armedFor = end;
    if (end == null || _done.contains(end.millisecondsSinceEpoch)) {
      return;
    }
    final left = end.difference(clock.now());
    if (left <= Duration.zero) {
      // Over before the alarm saw it (gym mode opened again later, an old countdown page swiped back to): no late buzz.
      _done.add(end.millisecondsSinceEpoch);
      return;
    }
    _timer = Timer(left, () => _fire(end));
  }

  void _fire(DateTime end) {
    if (!mounted || !_done.add(end.millisecondsSinceEpoch)) {
      return;
    }
    final s = ref.read(gymStateProvider);
    if (s.restEndsAt != end || !s.alertOnCountdownEnd) {
      return;
    }
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.alert);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(gymStateProvider.select((s) => s.restEndsAt), (_, end) => _arm(end));
    return widget.child;
  }
}
