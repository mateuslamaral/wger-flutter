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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §3: a running workout and the plan's targets.
// Hook U10 (90_gym_ui.py) in gym_mode.dart and gym_state_notifier.dart.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

/// Keeps the running workout's targets those of the loaded plan, for as long as gym mode is open. Call it in its build.
void freyaFollowPlan(WidgetRef ref) {
  ref.listen(routinesRiverpodProvider, (_, _) => freyaTakePlan(ref));
  // Notes the added sets from the first one on, also without a card
  ref.listen(freyaAddedLogsProvider, (_, _) {});
}

/// The loaded plan's targets, now.
void freyaTakePlan(WidgetRef ref) {
  final gym = ref.read(gymStateProvider);
  // Without pages there is no workout yet, nor its routine
  if (gym.pages.isEmpty) {
    return;
  }
  final id = gym.routine.id;
  final plan = id == null ? null : ref.read(routinesRiverpodProvider).value?.findByIdOrNull(id);
  if (plan != null) {
    ref.read(gymStateProvider.notifier).freyaTakeTargets(plan);
  }
}

/// Whether the set page was added during the workout: it borrows a slot entry's id and has no target.
bool freyaIsAdded(String pageKey) => pageKey.startsWith('added:');

/// Copies [plan]'s targets into [gym]'s sets. The sets themselves stay as they are, also when the plan has others now;
/// so do swapped and added exercises. Only this iteration's: [gym]'s routine can be the app's loaded plan itself, and the
/// other iterations can have other targets.
void freyaCopyTargets(Routine plan, GymModeState gym) {
  void copy(List<DayData> from, Iterable<SetConfigData> to) {
    final targets = {
      for (final day in from)
        if (day.iteration == gym.iteration)
          for (final slot in day.slots)
            for (final set in slot.setConfigs) (set.slotEntryId, set.exerciseId): set,
    };
    for (final set in to) {
      final t = targets[(set.slotEntryId, set.exerciseId)];
      if (t == null || identical(t, set)) {
        continue;
      }
      set
        ..weight = t.weight
        ..maxWeight = t.maxWeight
        ..weightUnitId = t.weightUnitId
        ..weightUnit = t.weightUnit
        ..weightRounding = t.weightRounding
        ..repetitions = t.repetitions
        ..maxRepetitions = t.maxRepetitions
        ..repetitionsUnitId = t.repetitionsUnitId
        ..repetitionsUnit = t.repetitionsUnit
        ..repetitionsRounding = t.repetitionsRounding
        ..textRepr = t.textRepr
        ..textReprShort = t.textReprShort;
    }
  }

  Iterable<SetConfigData> setsOf(List<DayData> days) => days
      .where((d) => d.iteration == gym.iteration)
      .expand((d) => d.slots)
      .expand((s) => s.setConfigs);

  copy(plan.dayData, setsOf(gym.routine.dayData));
  // The pages can still hold the sets of the routine they were made from
  copy(plan.dayDataGym, [
    ...setsOf(gym.routine.dayDataGym),
    for (final page in gym.pages.expand((p) => p.slotPages))
      if (!freyaIsAdded(page.key)) ?page.setConfigData,
  ]);
}

/// The open form [draft] of the set on [page] with the page's target. A number he changed stays; one still at the old
/// target (in [oldUnitId]) follows. Null: nothing to change.
Log? freyaDraftWithTarget(SlotPageEntry? page, Log? draft, {int? oldUnitId}) {
  final set = page?.setConfigData;
  if (set == null ||
      draft == null ||
      page!.type != SlotPageType.log ||
      freyaIsAdded(page.key) ||
      draft.id != null ||
      draft.slotEntryId != set.slotEntryId ||
      draft.exerciseId != set.exerciseId) {
    return null;
  }
  final unitId = set.weightUnitId ?? set.weightUnit?.id;
  final oldWeight =
      freyaSameNumber(draft.weight, draft.weightTarget) &&
      (oldUnitId == null || draft.weightUnitId == oldUnitId);
  final oldReps = freyaSameNumber(draft.repetitions, draft.repetitionsTarget);
  final sameUnit = unitId == null || unitId == draft.weightUnitId;
  if (freyaSameNumber(draft.weightTarget, set.weight) &&
      freyaSameNumber(draft.repetitionsTarget, set.repetitions) &&
      (sameUnit || !oldWeight)) {
    return null;
  }
  final next = draft.copyWith()
    ..weightTarget = set.weight
    ..repetitionsTarget = set.repetitions;
  if (oldWeight) {
    next.weight = set.weight;
    if (!sameUnit) {
      next
        ..weightUnitId = unitId
        ..weightUnitObj = set.weightUnit;
    }
  }
  if (oldReps) {
    next.repetitions = set.repetitions;
  }
  return next;
}

/// The number of the set in a page key ("log:12:3" = 3), or null.
String? _setNr(SlotPageEntry page) => RegExp(r'^log:\d+:(\d+)$').firstMatch(page.key)?.group(1);

/// The set pages of one round, in order: the members of a superset or the loads of a drop-set, else the set alone. Up to
/// [page], or with [whole] also what comes after it.
List<SlotPageEntry> freyaRoundOf(GymModeState gym, SlotPageEntry page, {bool whole = false}) {
  final sets = [
    ...?gym.getPageByIndex(page.pageIndex)?.slotPages.where((p) => p.type == SlotPageType.log),
  ];
  final at = sets.indexWhere((p) => p.key == page.key);
  if (at < 0) {
    return const [];
  }
  final superset = gym.dayDataGym.slots.any(
    (s) =>
        s.isSuperset && s.setConfigs.any((c) => c.slotEntryId == page.setConfigData!.slotEntryId),
  );
  bool together(SlotPageEntry a, SlotPageEntry b) {
    final x = a.setConfigData!, y = b.setConfigData!;
    return _setNr(a) != null &&
        _setNr(a) == _setNr(b) &&
        x.slotEntryId != y.slotEntryId &&
        (superset ||
            x.exerciseId == y.exerciseId &&
                x.type == SlotEntryType.dropset &&
                y.type == SlotEntryType.dropset);
  }

  var from = at, to = at;
  while (from > 0 && together(sets[from - 1], sets[from])) {
    from--;
  }
  while (whole && to + 1 < sets.length && together(sets[to], sets[to + 1])) {
    to++;
  }
  return sets.sublist(from, to + 1);
}

/// The round he finished last, up to its last set done. Null: none, or [page] is still in it.
List<SlotPageEntry>? freyaLastRound(GymModeState gym, {SlotPageEntry? page}) {
  SlotPageEntry? last;
  DateTime? at;
  for (final p in gym.pages.expand((p) => p.slotPages)) {
    final done = p.type == SlotPageType.log ? gym.progressOf(p.key) : null;
    final date = done != null && done.done ? done.loggedEntry?.date : null;
    if (date != null && (at == null || !date.isBefore(at))) {
      last = p;
      at = date;
    }
  }
  if (last == null ||
      page != null && freyaRoundOf(gym, last, whole: true).any((p) => p.key == page.key)) {
    return null;
  }
  return freyaRoundOf(gym, last);
}

/// The ids of the sets logged on added pages: such a set borrows a slot entry's id, and after a restart nothing else
/// tells it from a planned one. The newest [_kept] stay on the phone.
class FreyaAddedLogs extends AsyncNotifier<Set<String>> {
  static const _key = 'freya_added_logs';
  static const _kept = 100;

  @override
  Future<Set<String>> build() async {
    ref.listen(gymStateProvider, (_, gym) => unawaited(_note(gym)));
    final stored = await SharedPreferencesAsync().getStringList(_key) ?? const [];
    return {...stored, ..._idsOf(ref.read(gymStateProvider))};
  }

  static Iterable<String> _idsOf(GymModeState gym) => [
    for (final MapEntry(:key, :value) in gym.progress.entries)
      if (freyaIsAdded(key)) ?value.loggedEntry?.id,
  ];

  Future<void> _note(GymModeState gym) async {
    if (_idsOf(gym).isEmpty) {
      return;
    }
    final known = await future;
    final ids = {...known, ..._idsOf(gym)};
    if (!ref.mounted || ids.length == known.length) {
      return;
    }
    state = AsyncData(ids);
    await SharedPreferencesAsync().setStringList(
      _key,
      ids.skip(math.max(0, ids.length - _kept)).toList(),
    );
  }
}

final freyaAddedLogsProvider = AsyncNotifierProvider<FreyaAddedLogs, Set<String>>(
  FreyaAddedLogs.new,
);

/// The planned sets of [exerciseId] done in this workout, oldest first: the stored [logs] and what gym mode has itself,
/// which is newer than the stored copy but only the last set of each page. Not those in [added].
List<Log> freyaSetsToday(
  GymModeState gym,
  int exerciseId,
  List<Log> logs, {
  Set<String> added = const {},
}) {
  final own = {
    for (final MapEntry(:key, value: p) in gym.progress.entries)
      if (p.done) key: ?p.loggedEntry,
  };
  final ids = own.values.map((l) => l.id).nonNulls.toSet();
  final sessions = own.values.map((l) => l.sessionId).nonNulls.toSet();
  return [
    for (final MapEntry(:key, value: l) in own.entries)
      if (l.exerciseId == exerciseId && !freyaIsAdded(key)) l,
    ...logs.where(
      (l) =>
          l.exerciseId == exerciseId &&
          !ids.contains(l.id) &&
          !added.contains(l.id) &&
          (sessions.contains(l.sessionId) || !l.date.isBefore(gym.workoutStart)),
    ),
  ]..sort((a, b) => a.date.compareTo(b.date));
}
