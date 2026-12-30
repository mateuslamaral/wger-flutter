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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §5, §6.2

// Pure builder: gym-mode state → the whole-workout Live Activity content. No I/O.
// Privacy (LockScreenPolicy, decision E2): weight may appear only in `detail` / `nextDetail`, which only the expanded
// Dynamic Island reads (tool/lamaral/checks/live_activity.sh). Lock-safe lines are built by freyaSetLine
// (Set X of Y + reps), never by upstream's setOf (which appends the weight).

import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/misc.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/live_activity/protocol.dart';
import 'package:wger/lamaral/live_activity/strings.dart';
import 'package:wger/lamaral/router.dart';

/// = Swift FreyaWorkoutPhase (the raw values are the wire format).
enum FreyaActivityPhase { general, working, resting, countUp, restOver, finished }

const kWorkingStale = Duration(minutes: 45);
const kCountUpStale = Duration(minutes: 15);

/// The foreground refresh timer fires this long before staleDate.
const kStaleRefreshMargin = Duration(minutes: 5);

/// The resting refresh fires at restEnd + this, sending the explicit restOver.
const kRestOverNudge = Duration(seconds: 1);

/// "Treino concluído" stays this long after the end.
const kFinishedLinger = Duration(minutes: 10);

/// A dismissed session stays hidden at most this long (= gym mode's own resume window, gym_state.dart).
const kDismissTtl = DEFAULT_DURATION;

/// UTF-8 bytes per string field as it travels in JSON (escapes counted: `"` → 2, a control char → 6), '…'
/// included.
const kLaStringMaxBytes = 160;

/// The only ContentState fields that may carry a weight (== LockScreenPolicy: only activityExpanded shows it).
const kExpandedOnlyFields = {'detail', 'nextDetail'};

const _ellipsis = '…';

double _epoch(DateTime d) => d.millisecondsSinceEpoch / 1000;

/// Static per activity, never displayed.
class FreyaActivityAttributes extends Equatable {
  const FreyaActivityAttributes({
    required this.routineId,
    required this.dayId,
    required this.iteration,
    required this.sessionKey,
    this.deepLink,
  });

  final int routineId;
  final int dayId;
  final int iteration;

  /// `r<routine>:d<day>:i<iteration>` — no validUntil (plan v3 #1).
  final String sessionKey;

  /// freyaUri(FreyaGymTarget(r, d, i)) when kFreyaActivityDeepLink.
  final String? deepLink;

  Map<String, Object?> toMap() => {
    'routineId': routineId,
    'dayId': dayId,
    'iteration': iteration,
    'sessionKey': sessionKey,
    'deepLink': deepLink,
  };

  @override
  List<Object?> get props => [routineId, dayId, iteration, sessionKey, deepLink];
}

/// = Swift FreyaWorkoutContentState, field for field (plan §5.1). Strings are byte-capped by the builder.
class FreyaActivityState extends Equatable {
  const FreyaActivityState({
    required this.phase,
    required this.title,
    required this.setLine,
    this.setNo,
    this.setCount,
    this.detail,
    this.nextTitle,
    this.nextSetLine,
    this.nextLine,
    this.nextDetail,
    this.restStart,
    this.restEnd,
    required this.workoutStart,
    required this.doneSets,
    required this.totalSets,
    required this.progressText,
    required this.restLabel,
    required this.restOverText,
    required this.staleText,
  });

  final FreyaActivityPhase phase;

  /// Lock-safe: exercise name or phase title.
  final String title;

  /// Lock-safe: "Série 2 de 4 · 10 rep."
  final String setLine;
  final int? setNo;
  final int? setCount;

  /// EXPANDED-ONLY: "10 × 60 kg" (may contain the weight).
  final String? detail;
  final String? nextTitle;
  final String? nextSetLine;

  /// Lock-safe: "A seguir: Supino · Série 3 de 4 · 10 rep."
  final String? nextLine;

  /// EXPANDED-ONLY: the next set's "10 × 60 kg".
  final String? nextDetail;
  final DateTime? restStart;

  /// Null = count-up rest.
  final DateTime? restEnd;
  final DateTime workoutStart;
  final int doneSets;
  final int totalSets;
  final String progressText;
  final String restLabel;
  final String restOverText;
  final String staleText;

  /// Dates as double epoch seconds, nil as null (Swift: JSONDecoder, .secondsSince1970).
  Map<String, Object?> toMap() => {
    'v': kLaSchema,
    'phase': phase.name,
    'title': title,
    'setLine': setLine,
    'setNo': setNo,
    'setCount': setCount,
    'detail': detail,
    'nextTitle': nextTitle,
    'nextSetLine': nextSetLine,
    'nextLine': nextLine,
    'nextDetail': nextDetail,
    'restStart': restStart == null ? null : _epoch(restStart!),
    'restEnd': restEnd == null ? null : _epoch(restEnd!),
    'workoutStart': _epoch(workoutStart),
    'doneSets': doneSets,
    'totalSets': totalSets,
    'progressText': progressText,
    'restLabel': restLabel,
    'restOverText': restOverText,
    'staleText': staleText,
  };

  /// The final "Treino concluído" card (T9 / closing with X after logging sets): no rests, no detail.
  FreyaActivityState asFinished({
    required String languageCode,
    required AppLocalizations i18n,
    required DateTime now,
  }) {
    final minutes = now.difference(workoutStart).inMinutes.clamp(0, 24 * 60);
    final progress = freyaCapBytes(
      '${laProgress(languageCode, doneSets, totalSets)} · ${laDuration(languageCode, minutes)}',
    );
    return FreyaActivityState(
      phase: FreyaActivityPhase.finished,
      title: freyaCapBytes(i18n.workoutCompleted),
      setLine: '',
      workoutStart: workoutStart,
      doneSets: doneSets,
      totalSets: totalSets,
      progressText: progress,
      restLabel: restLabel,
      restOverText: restOverText,
      staleText: staleText,
    );
  }

  @override
  List<Object?> get props => [
    phase,
    title,
    setLine,
    setNo,
    setCount,
    detail,
    nextTitle,
    nextSetLine,
    nextLine,
    nextDetail,
    restStart,
    restEnd,
    workoutStart,
    doneSets,
    totalSets,
    progressText,
    restLabel,
    restOverText,
    staleText,
  ];
}

/// What one `sync` carries. Equality is attributes + state only: staleDate moves with `now` in most phases, so
/// it is refreshed by the bridge's timer / margin rule, not by equality.
class FreyaActivityContent extends Equatable {
  const FreyaActivityContent({required this.attributes, required this.state, this.staleDate});

  final FreyaActivityAttributes attributes;
  final FreyaActivityState state;
  final DateTime? staleDate;

  /// utf8 length of the JSON of attributes + state (Swift re-checks against kLaMaxEncodedBytes).
  int get encodedBytes =>
      utf8.encode(jsonEncode({'attributes': attributes.toMap(), 'state': state.toMap()})).length;

  @override
  List<Object?> get props => [attributes, state];
}

/// UTF-8 bytes of [text] inside a JSON string (jsonEncode's escapes, without the quotes).
int _jsonBytes(String text) => utf8.encode(jsonEncode(text)).length - 2;

/// Grapheme-safe cap measured after JSON escaping: whole grapheme clusters while bytes(kept) + 3 ('…') <=
/// maxBytes, then '…'. A single cluster larger than the room left is dropped whole, so a ZWJ sequence is never
/// split.
String freyaCapBytes(String text, [int maxBytes = kLaStringMaxBytes]) {
  if (_jsonBytes(text) <= maxBytes) {
    return text;
  }
  final room = maxBytes - utf8.encode(_ellipsis).length;
  final out = StringBuffer();
  var used = 0;
  for (final cluster in text.characters) {
    final n = _jsonBytes(cluster);
    if (used + n > room) {
      break;
    }
    out.write(cluster);
    used += n;
  }
  out.write(_ellipsis);
  return out.toString();
}

/// `r<routine>:d<day>:i<iteration>` (stable across initData → _restoreProgress → startWorkout).
String freyaSessionKey(GymModeState state) =>
    'r${state.routine.id}:d${state.dayId}:i${state.iteration}';

/// Lock-safe reps: unit repetitions → "10 rep." / "8–10 rep.", till failure → "até a falha", any other unit → null
/// (its name needs a BuildContext; the unit text stays in `detail`).
String? freyaRepsText(SetConfigData c, String languageCode) {
  switch (c.repetitionsUnitId) {
    case REP_UNIT_TILL_FAILURE_ID:
      return laTillFailure(languageCode);
    case REP_UNIT_REPETITIONS_ID:
      final reps = c.repetitions;
      if (reps == null) {
        return null;
      }
      final max = c.maxRepetitions;
      return max != null && max > reps
          ? laRepsRange(languageCode, formatNum(reps), formatNum(max))
          : laReps(languageCode, formatNum(reps));
    default:
      return null;
  }
}

bool _isWarmUp(SlotPageEntry page) => page.setConfigData?.type == SlotEntryType.warmup;

/// The set's position among the WORKING sets of its exercise inside the page entry (like upstream's setOf, but
/// warm-ups don't count: owner decision 2026-12-14), 1-based; null for a warm-up set.
({int no, int count})? _setOf(SlotPageEntry page, GymModeState s) {
  final config = page.setConfigData;
  final entry = s.getPageByIndex(page.pageIndex);
  if (config == null || entry == null || _isWarmUp(page)) {
    return null;
  }
  final same = entry.slotPages
      .where(
        (p) =>
            p.type == SlotPageType.log &&
            !_isWarmUp(p) &&
            p.setConfigData?.exerciseId == config.exerciseId,
      )
      .toList();
  final i = same.indexOf(page);
  return i < 0 ? null : (no: i + 1, count: same.length);
}

/// "Série 2 de 4 · 10 rep." (a warm-up: "Aquecimento · 10 rep.") — Set X of Y + reps, NEVER the weight.
String freyaSetLine(
  SlotPageEntry page,
  GymModeState s,
  AppLocalizations i18n,
  String languageCode,
) {
  final pos = _setOf(page, s);
  final reps = page.setConfigData == null ? null : freyaRepsText(page.setConfigData!, languageCode);
  final label = _isWarmUp(page)
      ? laWarmUp(languageCode)
      : pos == null
      ? null
      : i18n.workoutNotificationSetOf(pos.no, pos.count);
  final parts = [?label, ?reps];
  return parts.join(' · ');
}

String _exerciseName(SlotPageEntry page, String languageCode) =>
    page.setConfigData!.exercise.getTranslation(languageCode).name;

/// Expanded-only "10 × 60 kg" (upstream's short representation, like the rest notification's values()).
String _detail(SlotPageEntry page) =>
    page.setConfigData!.textReprShort ?? page.setConfigData!.textRepr;

/// Gym-mode state → the activity content, or null when there is nothing to show (hidden or not initialised).
FreyaActivityContent? buildFreyaActivityContent(
  GymModeState state, {
  required bool visible,
  required DateTime now,
  required AppLocalizations i18n,
  required String languageCode,
}) {
  if (!visible || !state.isInitialized) {
    return null;
  }
  final routineId = state.routine.id;
  if (routineId == null) {
    return null;
  }
  const cap = freyaCapBytes;
  final logs = state.pages
      .expand((p) => p.slotPages)
      .where((p) => p.type == SlotPageType.log)
      .toList();
  final done = logs.where((p) => state.progressOf(p.key).done).length;
  final progressText = cap(laProgress(languageCode, done, logs.length));
  final restLabel = cap(i18n.pause);
  final restOverText = cap(i18n.workoutNotificationRestOver);
  final stale45 = cap(laNoUpdate(languageCode, kWorkingStale.inMinutes));
  final stale15 = cap(laNoUpdate(languageCode, kCountUpStale.inMinutes));

  final attributes = FreyaActivityAttributes(
    routineId: routineId,
    dayId: state.dayId,
    iteration: state.iteration,
    sessionKey: freyaSessionKey(state),
    deepLink: kFreyaActivityDeepLink
        ? freyaUri(FreyaGymTarget(routineId, state.dayId, state.iteration)).toString()
        : null,
  );

  FreyaActivityContent content(FreyaActivityState s, DateTime? staleDate) =>
      FreyaActivityContent(attributes: attributes, state: s, staleDate: staleDate);

  FreyaActivityState general() => FreyaActivityState(
    phase: FreyaActivityPhase.general,
    title: cap(i18n.workoutNotificationInProgress),
    setLine: progressText,
    workoutStart: state.workoutStart,
    doneSets: done,
    totalSets: logs.length,
    progressText: progressText,
    restLabel: restLabel,
    restOverText: restOverText,
    staleText: stale45,
  );

  FreyaActivityState working(SlotPageEntry page) {
    final pos = _setOf(page, state);
    return FreyaActivityState(
      phase: FreyaActivityPhase.working,
      title: cap(_exerciseName(page, languageCode)),
      setLine: cap(freyaSetLine(page, state, i18n, languageCode)),
      setNo: pos?.no,
      setCount: pos?.count,
      detail: cap(_detail(page)),
      workoutStart: state.workoutStart,
      doneSets: done,
      totalSets: logs.length,
      progressText: progressText,
      restLabel: restLabel,
      restOverText: restOverText,
      staleText: stale45,
    );
  }

  /// The rest from [restStart] (ending at the state's `restEndsAt`, null = counting up), with [next] as the set after it.
  FreyaActivityContent restPhase(DateTime restStart, SlotPageEntry? next) {
    final restEnd = state.restEndsAt;
    final nextTitle = next == null ? null : cap(_exerciseName(next, languageCode));
    final nextSetLine = next == null ? null : cap(freyaSetLine(next, state, i18n, languageCode));
    final nextDetail = next == null ? null : cap(_detail(next));
    final nextPos = next == null ? null : _setOf(next, state);
    if (restEnd != null && !restEnd.isAfter(now)) {
      return content(
        FreyaActivityState(
          phase: FreyaActivityPhase.restOver,
          title: nextTitle ?? restOverText,
          setLine: nextSetLine ?? '',
          setNo: nextPos?.no,
          setCount: nextPos?.count,
          detail: nextDetail,
          restStart: restStart,
          restEnd: restEnd,
          workoutStart: state.workoutStart,
          doneSets: done,
          totalSets: logs.length,
          progressText: progressText,
          restLabel: restLabel,
          restOverText: restOverText,
          staleText: stale45,
        ),
        now.add(kWorkingStale),
      );
    }
    final countUp = restEnd == null;
    final DateTime staleDate;
    if (countUp) {
      // The planned date only while the refresh timer (staleDate − margin) is still ahead; once it is due, the
      // refresh moves the date forward from now (else every refresh would re-send the same date, a 1 s loop).
      final planned = restStart.add(kCountUpStale);
      staleDate = planned.subtract(kStaleRefreshMargin).isAfter(now)
          ? planned
          : now.add(kCountUpStale);
    } else {
      staleDate = restEnd;
    }
    return content(
      FreyaActivityState(
        phase: countUp ? FreyaActivityPhase.countUp : FreyaActivityPhase.resting,
        title: restLabel,
        setLine: nextSetLine ?? '',
        setNo: nextPos?.no,
        setCount: nextPos?.count,
        nextTitle: nextTitle,
        nextSetLine: nextSetLine,
        nextLine: next == null
            ? null
            : cap(
                i18n.workoutNotificationNext(
                  '${_exerciseName(next, languageCode)} · '
                  '${freyaSetLine(next, state, i18n, languageCode)}',
                ),
              ),
        nextDetail: nextDetail,
        restStart: restStart,
        restEnd: restEnd,
        workoutStart: state.workoutStart,
        doneSets: done,
        totalSets: logs.length,
        progressText: progressText,
        restLabel: restLabel,
        restOverText: restOverText,
        staleText: countUp ? stale15 : stale45,
      ),
      staleDate,
    );
  }

  final current = state.getSlotEntryPageByIndex();
  // A rest kept apart from the page on screen (the watch link's stored rest, 80_watch): shown on any page while it
  // runs, with the set on screen next when it is still to do. Without that feature the rest getters are null here.
  final storedStart = state.restStartedAt;
  final storedEnd = state.restEndsAt;
  if (current != null &&
      current.type != SlotPageType.timer &&
      storedStart != null &&
      storedEnd != null &&
      storedEnd.isAfter(now)) {
    final onScreen = current.type == SlotPageType.log && !state.progressOf(current.key).done;
    return restPhase(storedStart, onScreen ? current : state.getNextLogPage(current.pageIndex));
  }
  switch (current?.type) {
    case SlotPageType.log:
      return content(working(current!), now.add(kWorkingStale));
    case SlotPageType.exerciseOverview:
      final first = state.getNextLogPage(current!.pageIndex);
      return first == null
          ? content(general(), now.add(kWorkingStale))
          : content(working(first), now.add(kWorkingStale));
    case SlotPageType.timer:
      final restStart = state.restStartedAt;
      if (restStart == null) {
        return content(general(), now.add(kWorkingStale));
      }
      return restPhase(restStart, state.getNextLogPage(current!.pageIndex));
    case null:
      return content(general(), now.add(kWorkingStale));
  }
}
