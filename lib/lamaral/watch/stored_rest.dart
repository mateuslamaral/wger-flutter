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
// is logged under the shared rest rule ([watchRestRule]) or a countdown page is reached with no rest running, moved
// by +30 s, cleared by Pular (which also ends its page's countdown), saved with the workout. The rest getters
// (`restStartedAt`/`restEndsAt`) read it first; [FreyaRestAlarm] is the one rest-end vibration, on any gym-mode page.
// The notification (80_watch WN) and the Live Activity follow it on any page too, through those getters.

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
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

/// Each set of [day] in gym mode's order, with its slot and its key on the link (`<slotEntryId>:<n>`, numbered per
/// entry across the day, as gym mode's pages are).
List<(SlotData, SetConfigData, String)> _setsOf(DayData day) {
  final seen = <int, int>{};
  return [
    for (final slot in day.slots)
      for (final c in slot.setConfigs)
        (
          slot,
          c,
          '${c.slotEntryId}:${seen.update(c.slotEntryId, (n) => n + 1, ifAbsent: () => 1)}',
        ),
  ];
}

/// The rest that follows logging [logPage] (shared rule: planned > 0, 0 = none, nothing planned = the default
/// countdown when on, never inside a superset round), or null. The round is found by set key in the current routine,
/// not by the page's config object: gym mode opened again keeps its pages but loads the routine anew. As on the watch,
/// the round goes on only while the next member is not logged yet (a round logged out of order rests).
FreyaStoredRest? freyaRestAfter(GymModeState s, SlotPageEntry logPage, DateTime now) {
  final config = logPage.setConfigData;
  final setKey = RegExp(r'^log:(\d{1,10}:\d{1,4})$').firstMatch(logPage.key)?.group(1);
  if (config == null || setKey == null) {
    return null;
  }
  final day = s.routine.dayDataGym
      .where((d) => d.iteration == s.iteration && d.day?.id == s.dayId)
      .firstOrNull;
  final sets = day == null ? const <(SlotData, SetConfigData, String)>[] : _setsOf(day);
  final i = sets.indexWhere((e) => e.$3 == setKey);
  final inRound =
      i >= 0 &&
      freyaRoundContinues(sets[i].$1, sets[i].$2) &&
      !s.progressOf('log:${sets[i + 1].$3}').done;
  final seconds = watchRestRule(
    planned: config.restTime?.round(),
    defaultSeconds: s.useCountdownBetweenSets ? s.countdownDuration.inSeconds : null,
    insideSupersetRound: inRound,
  );
  return seconds == null
      ? null
      : FreyaStoredRest(
          setKey: setKey,
          startedAt: now,
          total: Duration(seconds: seconds),
        );
}

/// The rest of the countdown page [page] (its timer from [startedAt]), when no stored rest is running at [now] and
/// this one is: a countdown reached by swiping, without a logged set, then alerts and takes +30 s like any rest.
FreyaStoredRest? freyaRestOfPage(
  GymModeState s,
  SlotPageEntry page,
  DateTime startedAt,
  DateTime now,
) {
  final setKey = RegExp(r'^timer:(\d{1,10}:\d{1,4})$').firstMatch(page.key)?.group(1);
  final running = s.freyaRest;
  if (setKey == null || (running != null && running.endsAt.isAfter(now))) {
    return null;
  }
  final duration = s.restDurationFor(page);
  if (duration == null) {
    return null;
  }
  final rest = FreyaStoredRest(setKey: setKey, startedAt: startedAt, total: duration);
  return rest.endsAt.isAfter(now) ? rest : null;
}

/// Pular: the countdowns it ends, by page key → the start that makes them end at [now]. They are the stored rest's
/// own timer page and the timer page on screen, each only while it still counts down, so swiping back to it shows
/// it over and neither it nor [FreyaRestAlarm] brings the skipped rest back.
Map<String, DateTime> freyaSkippedTimers(GymModeState s, DateTime now) {
  final current = s.getSlotEntryPageByIndex();
  final keys = {
    if (s.freyaRest case final r?) 'timer:${r.setKey}',
    if (current != null && current.type == SlotPageType.timer) current.key,
  };
  final out = <String, DateTime>{};
  for (final key in keys) {
    final page = s.getSlotPageByKey(key);
    final duration = page == null ? null : s.restDurationFor(page);
    final start = s.progressOf(key).timerStartedAt;
    if (duration != null && start != null && start.add(duration).isAfter(now)) {
      out[key] = now.subtract(duration);
    }
  }
  return out;
}

/// Whether a notification's +30 s or Pular is for the rest running now. One that names its rest by its end
/// (`restEndsAt`) acts only on that rest, on any page, as on the watch, so a late action can't move or skip a newer
/// rest; one from before that field acts on the countdown page it names, as upstream.
bool freyaActsOnRest(GymModeState s, WorkoutNotificationPayload p) {
  final named = p.restEndsAt;
  if (named != null) {
    return s.restEndsAt?.millisecondsSinceEpoch == named;
  }
  return s.getSlotEntryPageByIndex()?.key == p.restSlotKey;
}

/// The stored rest after the set of [logPage] was logged at [at]: the rest after it, unless a later rest started (one
/// still running, or a set logged after [at], whose rest may have been skipped with Pular). A watch log that reached
/// the phone late never replaces or brings back the rest of a set logged after it.
GymModeState freyaRestOnLog(GymModeState s, SlotPageEntry logPage, DateTime at) {
  final later =
      (s.freyaRest?.startedAt.isAfter(at) ?? false) ||
      s.progress.entries.any(
        (e) =>
            e.key != logPage.key &&
            e.value.done &&
            (e.value.loggedEntry?.date.isAfter(at) ?? false),
      );
  return later ? s : freyaWithRest(s, freyaRestAfter(s, logPage, at));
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
