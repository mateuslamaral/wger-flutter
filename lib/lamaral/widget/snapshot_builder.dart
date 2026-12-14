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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.2–§5.4

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/core/date.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/strings.dart';

// Pure: no Riverpod, no I/O. Dates are date-only DateTime.utc(y, m, d) "keys" cut in the snapshot's zone.

DateTime _d(DateTime x) => DateTime.utc(x.year, x.month, x.day);

DateTime _add(DateTime day, int n) => DateTime.utc(day.year, day.month, day.day + n);

String _two(int n) => n.toString().padLeft(2, '0');

/// "YYYY-MM-DD"
String freyaYmd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';

/// The day of [instant] in [zone] (empty = the device zone), as a date-only UTC key.
DateTime freyaDayIn(DateTime instant, String zone) =>
    _d(dayIn(instant, zone.isEmpty ? null : zone));

/// The freyaWeekStartsOn (Monday) on or before [day].
DateTime freyaMondayOf(DateTime day) {
  final d = _d(day);
  return _add(d, -((d.weekday - freyaWeekStartsOn) % DateTime.daysPerWeek));
}

/// ≤ 40 characters, a trailing "…" when cut.
String freyaCap(String s) => s.length <= kFreyaWidgetMaxNameLength
    ? s
    : '${s.substring(0, kFreyaWidgetMaxNameLength - 1).trimRight()}…';

/// FNV-1a 32 of "serverUrl|userId" → 8 hex: an identity tag that stops merges across accounts, not a secret.
String freyaOwnerTag(String serverUrl, String userId) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode('$serverUrl|$userId')) {
    h ^= b;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

@immutable
class FreyaWidgetInputs {
  const FreyaWidgetInputs({
    required this.now,
    required this.zone,
    required this.languageCode,
    required this.routines,
    required this.sessions,
    required this.exerciseById,
    required this.ownerTag,
    this.trainingWeekdays,
    this.trainingDaysSince,
    this.wantsWeight = false,
    this.latestWeight,
    this.weightKnown = true,
    this.daysFetchedAt,
  });

  final DateTime now;

  /// The owner's profile zone, else the device's IANA zone; empty = unknown (Dart and Swift then use the device
  /// zone).
  final String zone;

  /// "pt" or "en" (the snapshot locale; also the exercise translation asked for).
  final String languageCode;
  final List<Routine> routines;
  final List<WorkoutSession> sessions;
  final Exercise? Function(int id) exerciseById;
  final String ownerTag;

  /// freyaTrainingWeekdaysProvider: null = not set / reminders off.
  final Set<int>? trainingWeekdays;

  /// freyaTrainingDaysSinceProvider: the day the weekdays last changed.
  final DateTime? trainingDaysSince;

  /// Some placed widget has "Mostrar peso" on.
  final bool wantsWeight;
  final FreyaWidgetWeight? latestWeight;

  /// False while the weight stream hasn't emitted for a wanted weight (merge M7 keeps the previous one).
  final bool weightKnown;

  /// The sync's record of the last successful full fetch.
  final DateTime? daysFetchedAt;
}

/// Plan §5.3 rule 2: templates ignored; active = latest start (then latest created) covering today; else the
/// soonest future one; else ended if any routine exists; else none.
({Routine? routine, FreyaRoutineStatus status}) selectFreyaRoutine(
  List<Routine> routines,
  DateTime today,
) {
  final t = _d(today);
  final normal = routines.where((r) => !r.isTemplate).toList();
  final active = normal.where((r) => !_d(r.start).isAfter(t) && !t.isAfter(_d(r.end))).toList()
    ..sort((a, b) {
      final s = _d(b.start).compareTo(_d(a.start));
      return s != 0 ? s : b.created.compareTo(a.created);
    });
  if (active.isNotEmpty) {
    return (routine: active.first, status: FreyaRoutineStatus.active);
  }
  final future = normal.where((r) => _d(r.start).isAfter(t)).toList()
    ..sort((a, b) => _d(a.start).compareTo(_d(b.start)));
  if (future.isNotEmpty) {
    return (routine: future.first, status: FreyaRoutineStatus.future);
  }
  if (normal.isNotEmpty) {
    return (routine: null, status: FreyaRoutineStatus.ended);
  }
  return (routine: null, status: FreyaRoutineStatus.none);
}

/// M for the week starting at [weekStart] (plan §4.4), the same way the weekly summary computes its target:
/// - training weekdays set: expectedTrainingDays(weekStart, weekdays, routines, since) — and, like the summary, no
///   target for a week that ends before [since] (or without a since);
/// - weekdays unset: the planned `train` days of that week when [days] covers all 7 of its dates; else null.
int? freyaWidgetWeekTarget({
  required DateTime weekStart,
  required Set<int>? weekdays,
  required List<Routine> routines,
  required List<FreyaWidgetDay> days,
  DateTime? since,
}) {
  final ws = _d(weekStart);
  if (weekdays != null) {
    if (since == null || _add(ws, 6).isBefore(_d(since))) {
      return null;
    }
    return expectedTrainingDays(
      weekStart: ws,
      weekdays: weekdays,
      routines: [
        for (final r in routines)
          if (!r.isTemplate) (start: _d(r.start), end: _d(r.end)),
      ],
      since: _d(since),
    );
  }
  final byDate = {for (final d in days) d.date: d};
  var planned = 0;
  for (var i = 0; i < DateTime.daysPerWeek; i++) {
    final d = byDate[freyaYmd(_add(ws, i))];
    if (d == null) {
      return null;
    }
    if (d.kind == FreyaDayKind.train) {
      planned++;
    }
  }
  return planned;
}

/// The session days that count as N in "N/M treinos" for the week starting at [weekStart] (decision 2026-12-14,
/// Mateus): the same days as the weekly summary's `WeekReport.trained`.
/// - Training weekdays set and the week not before [since] (the summary's `missedLogicOn`): only days ≥ [since] on a
///   training weekday inside a (non-template) routine span that have a session — a session on a rest/extra day
///   raises neither N nor M.
/// - Otherwise (weekdays unset, no since, or a week that ends before since; M is then the planned-days fallback or
///   none): every distinct session day of the week.
/// Days are cut in [zone] like the summary's sessionsPerDayOf; sorted "YYYY-MM-DD" keys.
List<String> freyaWidgetSessionDates({
  required DateTime weekStart,
  required String zone,
  required List<WorkoutSession> sessions,
  required Set<int>? weekdays,
  required DateTime? since,
  required List<Routine> routines,
}) {
  final ws = _d(weekStart);
  final weekEnd = _add(ws, 6);
  final spans = [
    for (final r in routines)
      if (!r.isTemplate) (start: _d(r.start), end: _d(r.end)),
  ];
  bool counts(DateTime d) {
    if (weekdays == null || since == null || weekEnd.isBefore(_d(since))) {
      return true;
    }
    return !d.isBefore(_d(since)) &&
        weekdays.contains(d.weekday) &&
        spans.any((s) => !d.isBefore(s.start) && !d.isAfter(s.end));
  }

  return {
    for (final s in sessions)
      if (!freyaDayIn(s.datetimeStart, zone).isBefore(ws) &&
          !freyaDayIn(s.datetimeStart, zone).isAfter(weekEnd) &&
          counts(freyaDayIn(s.datetimeStart, zone)))
        freyaYmd(freyaDayIn(s.datetimeStart, zone)),
  }.toList()..sort();
}

/// The latest weight entry for the widget: in the profile's unit, one decimal, dated in [zone].
FreyaWidgetWeight? freyaWidgetWeightOf(
  MeasurementEntry? entry, {
  required bool isMetric,
  required String categoryUnit,
  required String zone,
}) {
  if (entry == null) {
    return null;
  }
  final unit = weightDisplayUnit(isMetric);
  final v = entry.valueIn(unit, categoryUnit: categoryUnit);
  return FreyaWidgetWeight(
    value: (v * 10).roundToDouble() / 10,
    unit: unit,
    date: freyaYmd(freyaDayIn(entry.date, zone)),
  );
}

FreyaWidgetDay _dayOf(DateTime date, Routine routine, FreyaWidgetInputs i) {
  final dd = routine.dayData.firstWhereOrNull((x) => _d(x.date) == date);
  final key = freyaYmd(date);
  final day = dd?.day;
  if (dd == null || day == null) {
    return FreyaWidgetDay(date: key, kind: FreyaDayKind.none);
  }
  // Exercises in slot order, each once (supersets repeat ids); a warm-up-only exercise is labelled like LA's
  // warm-up sets ("Aquecimento · …"); unknown exercises and empty names are skipped.
  final order = <int>[];
  final working = <int>{};
  for (final slot in dd.slots) {
    for (final c in slot.setConfigs) {
      if (!order.contains(c.exerciseId)) {
        order.add(c.exerciseId);
      }
      if (c.type != SlotEntryType.warmup) {
        working.add(c.exerciseId);
      }
    }
  }
  final pt = i.languageCode == 'pt';
  final names = <String>[];
  for (final id in order) {
    final name = i.exerciseById(id)?.getTranslation(i.languageCode).name.trim() ?? '';
    if (name.isEmpty) {
      continue;
    }
    names.add(freyaCap(working.contains(id) ? name : '${widgetWarmUp(pt)} · $name'));
  }
  return FreyaWidgetDay(
    date: key,
    kind: day.isRest ? FreyaDayKind.rest : FreyaDayKind.train,
    dayId: day.id,
    name: freyaCap(day.name),
    exercises: names.take(kFreyaWidgetMaxExercises).toList(),
    more: names.length > kFreyaWidgetMaxExercises ? names.length - kFreyaWidgetMaxExercises : 0,
  );
}

List<FreyaWidgetWeekTarget> _targets(
  DateTime weekStart,
  FreyaWidgetInputs i,
  List<FreyaWidgetDay> days,
) => [
  for (final ws in [weekStart, _add(weekStart, 7)])
    FreyaWidgetWeekTarget(
      start: freyaYmd(ws),
      m: freyaWidgetWeekTarget(
        weekStart: ws,
        weekdays: i.trainingWeekdays,
        routines: i.routines,
        days: days,
        since: i.trainingDaysSince,
      ),
    ),
];

/// The two week targets for [days], with everything else from [i] (merge M3 recomputes them from kept days).
List<FreyaWidgetWeekTarget> freyaWidgetTargets(FreyaWidgetInputs i, List<FreyaWidgetDay> days) =>
    _targets(freyaMondayOf(freyaDayIn(i.now, i.zone)), i, days);

/// Plan §5.3.
FreyaWidgetSnapshot buildFreyaWidgetSnapshot(FreyaWidgetInputs i) {
  final today = freyaDayIn(i.now, i.zone);
  final weekStart = freyaMondayOf(today);
  final sel = selectFreyaRoutine(i.routines, today);
  final r = sel.routine;

  var daysState = FreyaDaysState.none;
  final days = <FreyaWidgetDay>[];
  if (r != null) {
    if (r.isHydrated) {
      daysState = FreyaDaysState.hydrated;
      final start = _d(r.start);
      final end = _d(r.end);
      for (var n = 0; n < kFreyaWidgetMaxDays; n++) {
        final date = _add(weekStart, n);
        if (date.isAfter(_add(today, 13))) {
          break;
        }
        if (date.isBefore(start) || date.isAfter(end)) {
          continue;
        }
        days.add(_dayOf(date, r, i));
      }
    } else {
      daysState = FreyaDaysState.pending;
    }
  }

  final sessionDates = freyaWidgetSessionDates(
    weekStart: weekStart,
    zone: i.zone,
    sessions: i.sessions,
    weekdays: i.trainingWeekdays,
    since: i.trainingDaysSince,
    routines: i.routines,
  );

  return FreyaWidgetSnapshot(
    writtenAt: i.now.millisecondsSinceEpoch ~/ 1000,
    owner: i.ownerTag,
    zone: i.zone,
    locale: i.languageCode == 'pt' ? 'pt' : 'en',
    routineStatus: sel.status,
    routine: r == null || r.id == null
        ? null
        : FreyaWidgetRoutine(
            id: r.id!,
            name: freyaCap(r.name),
            start: freyaYmd(_d(r.start)),
            end: freyaYmd(_d(r.end)),
          ),
    daysState: daysState,
    daysFetchedAt: daysState == FreyaDaysState.hydrated && i.daysFetchedAt != null
        ? i.daysFetchedAt!.millisecondsSinceEpoch ~/ 1000
        : null,
    days: days,
    week: FreyaWidgetWeek(
      start: freyaYmd(weekStart),
      sessionDates: sessionDates,
      targets: _targets(weekStart, i, days),
    ),
    weight: i.wantsWeight ? i.latestWeight : null,
  );
}

/// Plan §5.4 (M1–M9). [retarget] recomputes the week targets for carried days (M3, the planned-days fallback).
FreyaWidgetSnapshot mergeFreyaWidgetSnapshot(
  FreyaWidgetSnapshot? previous,
  FreyaWidgetSnapshot next, {
  required bool weightKnown,
  List<FreyaWidgetWeekTarget> Function(List<FreyaWidgetDay> days)? retarget,
}) {
  // M1: nothing to carry, or another account's data (never carried).
  if (previous == null ||
      previous.v != kFreyaWidgetSnapshotVersion ||
      previous.owner != next.owner) {
    return next;
  }
  // M6/M7: a weight that is wanted but not yet known keeps the previous one; off/unknown config → none.
  final weight = next.weight ?? (weightKnown ? null : previous.weight);
  var out = next.copyWith(weight: weight);
  // M5: no active/future routine → no days.
  if (next.routineStatus == FreyaRoutineStatus.ended ||
      next.routineStatus == FreyaRoutineStatus.none) {
    return out.copyWith(days: const [], daysState: FreyaDaysState.none, daysFetchedAt: null);
  }
  // M2: fresh days win.
  if (next.daysState == FreyaDaysState.hydrated) {
    return out;
  }
  // M3 (offline cold start, M9 zone change): same routine, previously hydrated → keep its days by date string,
  // re-windowed to the new week and clipped to the routine.
  if (next.daysState == FreyaDaysState.pending &&
      previous.daysState == FreyaDaysState.hydrated &&
      next.routine != null &&
      previous.routine?.id == next.routine!.id) {
    final from = next.week.start;
    final r = next.routine!;
    final kept = [
      for (final d in previous.days)
        if (d.date.compareTo(from) >= 0 &&
            d.date.compareTo(r.start) >= 0 &&
            d.date.compareTo(r.end) <= 0)
          d,
    ];
    out = out.copyWith(
      days: kept,
      daysState: FreyaDaysState.hydrated,
      daysFetchedAt: previous.daysFetchedAt,
    );
    if (retarget != null) {
      out = out.copyWith(week: out.week.copyWith(targets: retarget(kept)));
    }
    return out;
  }
  // M4: a different routine never shows the old one's days.
  return out.copyWith(days: const [], daysState: FreyaDaysState.pending, daysFetchedAt: null);
}

int _bytes(String s) => utf8.encode(s).length;

/// ≤ kFreyaWidgetMaxBytes (plan §5.2): 1. drop exercise names from the farthest future days first (raising `more`;
/// today's and earlier days' names are kept);
/// 2. drop days beyond today + 7 (N1: tomorrow still sees a full week ahead); 3. pending without days (impossible with the caps).
String encodeWithinBudget(FreyaWidgetSnapshot s, {required DateTime today}) {
  var cur = s;
  var json = cur.encode();
  if (_bytes(json) <= kFreyaWidgetMaxBytes) {
    return json;
  }
  final todayKey = freyaYmd(_d(today));
  final days = [...cur.days];
  for (var k = days.length - 1; k >= 0; k--) {
    final d = days[k];
    if (d.exercises.isEmpty || d.date.compareTo(todayKey) <= 0) {
      continue;
    }
    days[k] = d.copyWith(exercises: const [], more: d.more + d.exercises.length);
    cur = cur.copyWith(days: [...days]);
    json = cur.encode();
    if (_bytes(json) <= kFreyaWidgetMaxBytes) {
      return json;
    }
  }
  final limit = freyaYmd(_add(_d(today), 7));
  cur = cur.copyWith(
    days: [
      for (final d in days)
        if (d.date.compareTo(limit) <= 0) d,
    ],
  );
  json = cur.encode();
  if (_bytes(json) <= kFreyaWidgetMaxBytes) {
    return json;
  }
  return cur
      .copyWith(days: const [], daysState: FreyaDaysState.pending, daysFetchedAt: null)
      .encode();
}
