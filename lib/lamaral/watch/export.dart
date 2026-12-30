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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.1–§3.2; PROTOCOL.md §1

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart'
    show freyaDayIn, freyaMondayOf, freyaWidgetSessionDates, selectFreyaRoutine;

// Pure: no Riverpod, no I/O. Dates are date-only DateTime.utc keys cut in the copy's zone (same as the widget).

DateTime _d(DateTime x) => DateTime.utc(x.year, x.month, x.day);

DateTime _add(DateTime day, int n) => DateTime.utc(day.year, day.month, day.day + n);

/// One unit of the copy's `units` lists.
@immutable
class WatchUnit {
  const WatchUnit(this.id, this.name, this.type);

  final int id;
  final String name;
  final String type;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'type': type};
}

/// PROTOCOL §1 type mapping by id (live server 2026-12-16); unknown id → `other`.
String watchRepsUnitType(int id) => switch (id) {
  1 => 'reps',
  2 => 'failure',
  3 => 'seconds',
  4 => 'minutes',
  5 => 'miles',
  6 => 'kilometers',
  7 => 'maxReps',
  8 => 'meters',
  _ => 'other',
};

String watchWeightUnitType(int id) => switch (id) {
  1 => 'kg',
  2 => 'lb',
  3 => 'bodyweight',
  4 => 'plates',
  5 => 'kmh',
  6 => 'mph',
  _ => 'other',
};

/// The unit lists (from the synced `core_repetitionunit` / `core_weightunit` tables; the server's list when they
/// are empty).
@immutable
class WatchUnits {
  const WatchUnits({required this.reps, required this.weight});

  /// Built from (id, name) rows.
  factory WatchUnits.fromRows(List<(int, String)> reps, List<(int, String)> weight) => WatchUnits(
    reps: reps.isEmpty
        ? defaults.reps
        : [for (final (id, n) in reps) WatchUnit(id, watchCap(n, 40), watchRepsUnitType(id))],
    weight: weight.isEmpty
        ? defaults.weight
        : [for (final (id, n) in weight) WatchUnit(id, watchCap(n, 40), watchWeightUnitType(id))],
  );

  final List<WatchUnit> reps;
  final List<WatchUnit> weight;

  static const defaults = WatchUnits(
    reps: [
      WatchUnit(1, 'Repetitions', 'reps'),
      WatchUnit(2, 'Until Failure', 'failure'),
      WatchUnit(3, 'Seconds', 'seconds'),
      WatchUnit(4, 'Minutes', 'minutes'),
      WatchUnit(5, 'Miles', 'miles'),
      WatchUnit(6, 'Kilometers', 'kilometers'),
      WatchUnit(7, 'Max Reps', 'maxReps'),
      WatchUnit(8, 'Meters', 'meters'),
    ],
    weight: [
      WatchUnit(1, 'kg', 'kg'),
      WatchUnit(2, 'lb', 'lb'),
      WatchUnit(3, 'Body Weight', 'bodyweight'),
      WatchUnit(4, 'Plates', 'plates'),
      WatchUnit(5, 'km/h', 'kmh'),
      WatchUnit(6, 'mph', 'mph'),
    ],
  );

  String? repsType(int id) => reps.firstWhereOrNull((u) => u.id == id)?.type;

  String? weightType(int id) => weight.firstWhereOrNull((u) => u.id == id)?.type;

  Map<String, Object?> toJson() => {
    'reps': [for (final u in reps) u.toJson()],
    'weight': [for (final u in weight) u.toJson()],
  };
}

@immutable
class WatchExportInputs {
  const WatchExportInputs({
    required this.now,
    required this.zone,
    required this.locale,
    required this.owner,
    required this.ownerName,
    required this.routines,
    required this.sessions,
    required this.exerciseName,
    this.units = WatchUnits.defaults,
    this.trainingWeekdays,
    this.trainingDaysSince,
    this.acked = const [],
    this.lastAckAt,
    this.review = 0,
    this.plateStep = 2.5,
    this.defaultRestSeconds,
  });

  final DateTime now;

  /// The owner's profile zone, else the device zone; empty = unknown.
  final String zone;

  /// "pt" | "en".
  final String locale;
  final String owner;
  final String ownerName;
  final List<Routine> routines;
  final List<WorkoutSession> sessions;

  /// The exercise's name in [locale] (null/empty → `#<id>`).
  final String? Function(int exerciseId) exerciseName;
  final WatchUnits units;
  final Set<int>? trainingWeekdays;
  final DateTime? trainingDaysSince;
  final List<WatchAck> acked;
  final DateTime? lastAckAt;
  final int review;
  final double plateStep;

  /// Gym mode's countdown between sets when that option is on, else null: a set with no rest of its own gets it
  /// (the shared rest rule, PROTOCOL §8), so the watch alone rests as the phone does.
  final int? defaultRestSeconds;
}

/// One planned set of a day (PROTOCOL §1 Page).
@immutable
class WatchPage {
  const WatchPage(this.json);

  final Map<String, Object?> json;

  String get key => json['key']! as String;
}

/// The log pages of a gym day: the same walk and keys as `GymStateNotifier.calculatePages`
/// (`<slotEntryId>:<setNr>` counted over the whole day) and the same planned values as `_draftFor`
/// (`Log.fromSetConfigData`). Timer, overview and added-exercise pages are not exported. A set with no rest of its own
/// gets [defaultRestSeconds] (gym mode's countdown when on); a rest of 0 stays 0 (no rest).
List<WatchPage> watchPagesFor(
  DayData day,
  String Function(int exerciseId) nameOf, {
  int? defaultRestSeconds,
}) {
  final totals = <int, int>{};
  for (final slot in day.slots) {
    for (final c in slot.setConfigs) {
      totals.update(c.slotEntryId, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final setsPerEntry = <int, int>{};
  final pages = <WatchPage>[];
  for (final (slotIndex, slot) in day.slots.indexed) {
    for (final c in slot.setConfigs) {
      final nr = (setsPerEntry[c.slotEntryId] ?? 0) + 1;
      setsPerEntry[c.slotEntryId] = nr;
      pages.add(
        WatchPage({
          'key': '${c.slotEntryId}:$nr',
          'slotEntryId': c.slotEntryId,
          'slotIndex': slotIndex,
          'isSuperset': slot.isSuperset,
          'type': c.type.name,
          'exerciseId': c.exerciseId,
          'exerciseName': watchCap(nameOf(c.exerciseId), watchNameMax),
          'setNr': nr,
          'setsTotal': totals[c.slotEntryId],
          'reps': c.repetitions,
          'repsMax': c.maxRepetitions,
          'repsUnitId': c.repetitionsUnitId ?? REP_UNIT_REPETITIONS_ID,
          'weight': c.weight,
          'weightMax': c.maxWeight,
          // Log.fromSetConfigData's rule: the explicit unit, else the resolved one, else kg.
          'weightUnitId': c.weightUnitId ?? c.weightUnit?.id ?? WEIGHT_UNIT_KG,
          'rir': c.rir,
          'rirMax': c.maxRir,
          'rpe': c.rpe,
          'restSeconds': c.restTime == null ? defaultRestSeconds : watchRestSeconds(c.restTime),
        }),
      );
    }
  }
  return pages;
}

/// Everything the copy references, for the import's referential check (W-F3).
/// Rest in whole seconds for the watch: 0..3600, anything else (negative, above an hour, non-finite) → null.
int? watchRestSeconds(num? rest) {
  if (rest == null || !rest.isFinite) {
    return null;
  }
  final s = rest.round();
  return s < 0 || s > 3600 ? null : s;
}

/// Gym mode's countdown between sets as the copy's default rest: its seconds when the option is on, else null.
int? watchDefaultRestSeconds({required bool countdownOn, required int seconds}) =>
    countdownOn ? watchRestSeconds(seconds) : null;

Map<WatchRefKind, Set<int>> watchCopyRefs(Map<String, Object?> copy) {
  final out = {for (final k in WatchRefKind.values) k: <int>{}};
  final r = copy['routine'];
  final routineId = r is Map && r['id'] is int ? r['id'] as int : null;
  if (routineId != null) {
    out[WatchRefKind.routine]!.add(routineId);
  }
  for (final d in (copy['days'] as List?) ?? const []) {
    final day = d as Map;
    final dayId = day['dayId'] as int;
    out[WatchRefKind.day]!.add(dayId);
    if (routineId != null) {
      out[WatchRefKind.routineDay]!.add(watchRefPair(routineId, dayId));
    }
    for (final pg in day['pages'] as List) {
      final page = pg as Map;
      final slot = page['slotEntryId'] as int;
      final exercise = page['exerciseId'] as int;
      out[WatchRefKind.slot]!.add(slot);
      out[WatchRefKind.exercise]!.add(exercise);
      out[WatchRefKind.daySlot]!.add(watchRefPair(dayId, slot));
      out[WatchRefKind.slotExercise]!.add(watchRefPair(slot, exercise));
    }
  }
  return out;
}

int _plannedDaysOf(Routine r, DateTime weekStart) {
  var n = 0;
  for (var i = 0; i < DateTime.daysPerWeek; i++) {
    final date = _add(weekStart, i);
    final dd = r.dayData.firstWhereOrNull((x) => _d(x.date) == date);
    if (dd?.day != null && !dd!.day!.isRest) {
      n++;
    }
  }
  return n;
}

/// Plan §3.1 routine copy (PROTOCOL §1), before the size guard. Days come from `dayDataGym` at today's iteration
/// (one entry per day id, in day order); a routine that isn't hydrated yet yields no days (the sync waits for the
/// hydration instead of sending an empty copy).
Map<String, Object?> buildWatchCopy(WatchExportInputs i) {
  final today = freyaDayIn(i.now, i.zone);
  final r = selectFreyaRoutine(i.routines, today).routine;

  String nameOf(int id) {
    final n = i.exerciseName(id)?.trim() ?? '';
    return n.isEmpty ? '#$id' : n;
  }

  final days = <Map<String, Object?>>[];
  Map<String, Object?>? todayRef;
  if (r != null && r.isHydrated) {
    final todayDd = r.dayData.firstWhereOrNull((x) => _d(x.date) == today);
    final nextDd = r.dayData.where((x) => !_d(x.date).isBefore(today)).firstOrNull;
    final iteration = todayDd?.iteration ?? nextDd?.iteration ?? 1;
    final seen = <int>{};
    final gym =
        r.dayDataGym
            .where((x) => x.iteration == iteration && x.day?.id != null && seen.add(x.day!.id!))
            .toList()
          ..sort((a, b) => a.day!.order.compareTo(b.day!.order));
    for (final dd in gym) {
      final day = dd.day!;
      days.add({
        'dayId': day.id,
        'name': watchCap(day.name, watchNameMax),
        'iteration': dd.iteration,
        'isRest': day.isRest,
        'pages': day.isRest
            ? const []
            : [
                for (final p in watchPagesFor(dd, nameOf, defaultRestSeconds: i.defaultRestSeconds))
                  p.json,
              ],
      });
    }
    final td = todayDd?.day?.id;
    if (td != null && days.any((d) => d['dayId'] == td)) {
      todayRef = {'dayId': td, 'iteration': todayDd!.iteration};
    }
  }

  final days7 = <Map<String, Object?>>[];
  for (var n = 0; n < 7; n++) {
    final date = _add(today, n);
    final dd = r?.dayData.firstWhereOrNull((x) => _d(x.date) == date);
    final day = dd?.day;
    final train = day != null && !day.isRest;
    days7.add({
      'date': watchYmd(date),
      'dayName': train ? watchCap(day.name, watchNameMax) : null,
      'isRest': !train,
    });
  }

  final weekStart = freyaMondayOf(today);
  final done = freyaWidgetSessionDates(
    weekStart: weekStart,
    zone: i.zone,
    sessions: i.sessions,
    weekdays: i.trainingWeekdays,
    since: i.trainingDaysSince,
    routines: i.routines,
  ).length;
  int target;
  final weekdays = i.trainingWeekdays;
  if (weekdays != null && i.trainingDaysSince != null) {
    target = expectedTrainingDays(
      weekStart: weekStart,
      weekdays: weekdays,
      routines: [
        for (final x in i.routines)
          if (!x.isTemplate) (start: _d(x.start), end: _d(x.end)),
      ],
      since: _d(i.trainingDaysSince!),
    );
  } else {
    target = r == null ? 0 : _plannedDaysOf(r, weekStart);
  }

  return {
    'v': watchProtocolVersion,
    'kind': 'copy',
    'owner': i.owner,
    'ownerName': watchCap(i.ownerName, watchOwnerNameMax),
    'updatedAt': watchIso(i.now),
    'zone': i.zone,
    'locale': i.locale == 'pt' ? 'pt' : 'en',
    'routine': r == null || r.id == null
        ? null
        : {'id': r.id, 'name': watchCap(r.name, watchNameMax)},
    'days': days,
    'today': todayRef,
    'week': {'done': done, 'target': target},
    'days7': days7,
    'plateStep': i.plateStep,
    'units': i.units.toJson(),
    'acked': [for (final a in i.acked) a.toJson()],
    'lastAckAt': i.lastAckAt == null ? null : watchIso(i.lastAckAt!),
    'review': i.review,
  };
}

int _bytes(String s) => utf8.encode(s).length;

/// The size guard (PROTOCOL §1): the encoded copy ≤ 64 KiB, else `days` keeps only today's day.
String encodeWatchCopy(Map<String, Object?> copy, {int maxBytes = watchCopyMaxBytes}) {
  final json = jsonEncode(copy);
  if (_bytes(json) <= maxBytes) {
    return json;
  }
  final today = copy['today'] as Map?;
  final days = [
    for (final d in (copy['days'] as List? ?? const []))
      if (today != null && (d as Map)['dayId'] == today['dayId']) d,
  ];
  return jsonEncode({...copy, 'days': days});
}

/// The copy without `updatedAt`: identical content is not re-sent.
String watchCopyContentKey(String json) {
  final m = (jsonDecode(json) as Map<String, Object?>)..remove('updatedAt');
  return jsonEncode(m);
}
