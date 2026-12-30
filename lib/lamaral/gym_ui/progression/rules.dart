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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §2

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/routines/models/base_config.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/slot_entry.dart';

/// How far under the start reps a heavier set may be and still be offered, except on a press with free weights.
const freyaMaxRepsUnderStart = 2;

int _cents(num x) => (x * 100).round();

/// The server keeps two decimals; null equals only null.
bool freyaSameNumber(num? a, num? b) => a == null || b == null ? a == b : _cents(a) == _cents(b);

num _fromCents(int c) => c % 100 == 0 ? c ~/ 100 : c / 100;

/// The server's `round_value`: to the nearest multiple of [base], a tie goes to the EVEN multiple (61.25 with base 2.5
/// is 60; Dart's `round()` would say 62.5).
num? freyaServerRound(num? x, num? base) {
  if (x == null) {
    return null;
  }
  final value = _cents(x);
  final step = base == null ? 0 : _cents(base);
  if (step <= 0) {
    return _fromCents(value);
  }
  var n = value ~/ step;
  final twice = 2 * (value - n * step);
  if (twice > step || (twice == step && n.isOdd)) {
    n++;
  }
  return _fromCents(n * step);
}

/// One slot entry of the plan: its stored (unrounded) load and reps, and what decides whether Freya may change them.
@immutable
class PlanEntry {
  const PlanEntry({
    required this.id,
    required this.routineId,
    required this.slotId,
    required this.exerciseId,
    required this.type,
    required this.weight,
    required this.reps,
    required this.sets,
    this.weightConfigId,
    this.repsConfigId,
    this.weightRounding,
    this.repsRounding,
    this.weightUnitId = WEIGHT_UNIT_KG,
    this.unitKnown = true,
    this.repUnitId = REP_UNIT_REPETITIONS_ID,
    this.repsRange = false,
    this.weightRange = false,
    this.plain = true,
    this.config,
  });

  factory PlanEntry.of(SlotEntry e, int routineId) {
    final weight = e.weightConfigs.firstOrNull;
    final reps = e.repetitionsConfigs.firstOrNull;
    bool fixed(BaseConfig? c) => c == null || (c.iteration == 1 && c.operation == 'r');
    return PlanEntry(
      id: e.id!,
      routineId: routineId,
      slotId: e.slotId,
      exerciseId: e.exerciseId,
      type: e.type,
      weight: weight?.value,
      reps: reps?.value,
      sets: (e.nrOfSetsConfigs.firstOrNull?.value ?? 1).toInt(),
      weightConfigId: weight?.id,
      repsConfigId: reps?.id,
      weightRounding: e.weightRounding,
      repsRounding: e.repetitionRounding,
      weightUnitId: e.weightUnitId ?? e.weightUnitObj?.id ?? WEIGHT_UNIT_KG,
      unitKnown: (e.weightUnitId ?? e.weightUnitObj?.id) != null,
      repUnitId: e.repetitionUnitId ?? REP_UNIT_REPETITIONS_ID,
      repsRange: e.maxRepetitionsConfigs.isNotEmpty,
      weightRange: e.maxWeightConfigs.isNotEmpty,
      plain: !e.hasProgressionRules && fixed(weight) && fixed(reps),
      config: e.config,
    );
  }

  final int id;
  final int routineId;
  final int slotId;
  final int exerciseId;
  final SlotEntryType type;

  /// As stored on the server, not rounded. Null: the plan has none.
  final num? weight;
  final num? reps;
  final int sets;
  final int? weightConfigId;
  final int? repsConfigId;
  final num? weightRounding;
  final num? repsRounding;
  final int weightUnitId;

  /// False: the plan names no weight unit, so [weightUnitId] is only the usual one.
  final bool unitKnown;
  final int repUnitId;
  final bool repsRange;
  final bool weightRange;

  /// One value from the first iteration on, no progression rules.
  final bool plain;

  /// The slot entry's free JSON, as the server sent it.
  final Object? config;

  /// What the plan shows.
  num? get shownWeight => freyaServerRound(weight, weightRounding);
  num? get shownReps => freyaServerRound(reps, repsRounding);
}

/// The plan's entries [log] belongs to: its own first, then the other entries of the same slot with the same exercise,
/// type and target (e.g. two grips), which change with it. Empty: the set isn't the plan's (swapped or added today).
///
/// A swapped set keeps the original's slot entry id, so the exercise is compared too. An added set borrows an entry id
/// and may even have its exercise: [added] says so (its page key starts with `added:`).
List<PlanEntry> freyaPlanEntriesFor(
  Routine routine,
  Log log, {
  bool added = false,
}) {
  if (added || log.slotEntryId == null || routine.id == null) {
    return const [];
  }
  for (final day in routine.days) {
    for (final slot in day.slots) {
      final entries = [
        for (final e in slot.entries)
          if (e.id != null) PlanEntry.of(e, routine.id!),
      ];
      final own = entries.where((e) => e.id == log.slotEntryId).firstOrNull;
      if (own == null) {
        continue;
      }
      if (own.exerciseId != log.exerciseId) {
        return const [];
      }
      return [
        own,
        for (final e in entries)
          if (e.id != own.id &&
              e.exerciseId == own.exerciseId &&
              e.type == own.type &&
              e.weightUnitId == own.weightUnitId &&
              e.repsRange == own.repsRange &&
              e.weightRange == own.weightRange &&
              freyaSameNumber(e.weightRounding, own.weightRounding) &&
              freyaSameNumber(e.repsRounding, own.repsRounding) &&
              freyaSameNumber(e.weight, own.weight) &&
              freyaSameNumber(e.reps, own.reps))
            e,
      ];
    }
  }
  return const [];
}

/// "Daqui pra frente": the target the card offers. A null number stays as planned.
@immutable
class ProgressionOffer {
  const ProgressionOffer({
    required this.entries,
    required this.startReps,
    required this.setNr,
    required this.doneWeight,
    required this.doneReps,
    this.weight,
    this.reps,
  });

  /// Every slot entry that changes (never empty).
  final List<PlanEntry> entries;
  final num? startReps;

  /// Which of today's sets of the exercise brought the offer, from 1.
  final int setNr;
  final num? doneWeight;
  final num doneReps;
  final num? weight;
  final num? reps;

  /// A heavier load writes the reps first, a lighter one the load (the target is never harder than either version).
  bool get heavier => weight != null && weight! > (entries.first.shownWeight ?? 0);
}

/// What to offer after the last of [sets], today's sets of [entries]' exercise in the order they were done. Null: no
/// offer. [startReps] is the block's; null when Freya has stored nothing yet (then the plan's reps count).
/// On a [freePress] a heavier load is offered only once the start reps are reached at it.
ProgressionOffer? freyaProgressionOffer({
  required List<PlanEntry> entries,
  required List<Log> sets,
  num? startReps,
  bool freePress = true,
}) {
  if (entries.isEmpty || sets.isEmpty) {
    return null;
  }
  final plan = entries.first;
  final last = sets.last;
  final reps = last.repetitions;
  // The server shows a planned 0 as no load
  final loaded = (plan.shownWeight ?? 0) != 0;
  if (reps == null ||
      entries.any(
        (e) => !e.plain || e.weightRange || e.repUnitId != REP_UNIT_REPETITIONS_ID,
      ) ||
      last.repetitionsUnitId != REP_UNIT_REPETITIONS_ID ||
      (loaded && last.weightUnitId != plan.weightUnitId)) {
    return null;
  }

  final planReps = plan.shownReps;
  final start = startReps ?? planReps;
  final planned = entries.fold(0, (n, e) => n + e.sets);

  ProgressionOffer offer({num? weight, num? newReps}) => ProgressionOffer(
    entries: entries,
    startReps: start,
    setNr: sets.length,
    doneWeight: last.weight,
    doneReps: reps,
    weight: weight,
    reps: newReps == null || freyaSameNumber(newReps, planReps) ? null : newReps,
  );

  num? moreReps(num lowest) {
    final r = freyaServerRound(lowest, plan.repsRounding)!;
    return planReps != null && !plan.repsRange && r > planReps && r <= BaseConfig.MAX_VALUE
        ? r
        : null;
  }

  if (!loaded) {
    // Bodyweight: only the reps have a target
    final r = moreReps(_lowestReps(sets, planned: planned, done: sets.length));
    return r == null ? null : offer(newReps: r);
  }

  final weight = freyaServerRound(last.weight, plan.weightRounding);
  if (weight == null || weight <= 0 || weight > BaseConfig.MAX_VALUE) {
    return null;
  }
  final atWeight = [
    for (final s in sets)
      if (s.weightUnitId == plan.weightUnitId &&
          freyaSameNumber(
            freyaServerRound(s.weight, plan.weightRounding),
            weight,
          ))
        s,
  ];
  final lowest = _lowestReps(atWeight, planned: planned, done: sets.length);
  final planWeight = plan.shownWeight!;

  if (freyaSameNumber(weight, planWeight)) {
    final r = moreReps(lowest);
    return r == null ? null : offer(newReps: r);
  }
  if (weight < planWeight) {
    return offer(weight: weight);
  }
  if (start != null && lowest < start - (freePress ? 0 : freyaMaxRepsUnderStart)) {
    return null;
  }
  if (planReps == null || plan.repsRange) {
    return offer(weight: weight);
  }
  final newReps = math.max(
    freyaServerRound(lowest, plan.repsRounding)!,
    start!,
  );
  return newReps > BaseConfig.MAX_VALUE ? null : offer(weight: weight, newReps: newReps);
}

/// The lowest reps of [sets]. Once more sets were done than planned, only the best [planned] of them count.
num _lowestReps(List<Log> sets, {required int planned, required int done}) {
  final reps = [for (final s in sets) s.repetitions ?? 0]..sort((a, b) => b.compareTo(a));
  final counted = done > planned && planned > 0 ? math.min(planned, reps.length) : reps.length;
  return reps[counted - 1];
}
