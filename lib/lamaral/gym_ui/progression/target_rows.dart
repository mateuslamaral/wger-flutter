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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §2: what the card "daqui pra frente" shows.

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_notifier.dart';
import 'package:wger/lamaral/gym_ui/progression/block.dart';
import 'package:wger/lamaral/gym_ui/progression/gym_targets.dart';
import 'package:wger/lamaral/gym_ui/progression/link.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

/// One exercise on the card. [set] is a planned set of it: its name, unit and target.
@immutable
sealed class FreyaTargetRow {
  const FreyaTargetRow(this.set);

  final SetConfigData set;
}

/// "Usar … daqui pra frente".
class FreyaOfferRow extends FreyaTargetRow {
  const FreyaOfferRow(super.set, this.offer, {this.sessionId, this.dropNr, this.others = const []});

  final ProgressionOffer offer;
  final String? sessionId;

  /// Which load of a drop-set, from 1, and the loads that stay.
  final int? dropNr;
  final List<num> others;
}

/// "Nova meta", with "Desfazer".
class FreyaTakenRow extends FreyaTargetRow {
  const FreyaTakenRow(super.set, this.change, {required this.left, required this.delivery});

  final ProgressionChange change;

  /// The sets of the exercise still to do today.
  final int left;
  final ProgressionDelivery delivery;
}

/// A change that needs him: the plan was changed elsewhere, or the server refused.
class FreyaProblemRow extends FreyaTargetRow {
  const FreyaProblemRow(super.set, this.job, this.change);

  final ProgressionJob job;
  final ProgressionChange change;
}

/// What the card shows on the gym page with this key (a rest, a set, the end page 'session'). Empty: no card.
///
/// It sits on the rest after the round. With the rest screens off it is on the next set, and on the end page.
final freyaTargetRowsProvider = FutureProvider.autoDispose.family<List<FreyaTargetRow>, String>((
  ref,
  pageKey,
) async {
  final gym = ref.watch(gymStateProvider);
  // What is waiting, and whether it can be sent
  ref.watch(freyaProgressionLinkProvider);
  ref.watch(networkStatusProvider);
  final routineId = gym.isInitialized ? gym.routine.id : null;
  final routine = routineId == null
      ? null
      : ref.watch(routinesRiverpodProvider).value?.findByIdOrNull(routineId);
  final page = gym.getSlotPageByKey(pageKey);
  final onRest = page?.type == SlotPageType.timer;
  if (routine == null || page?.type == SlotPageType.log && gym.showTimerPages) {
    return const [];
  }

  final List<SlotPageEntry> round;
  if (onRest) {
    final set = gym.getSlotPageByKey(pageKey.replaceFirst('timer:', 'log:'));
    round = set == null ? const [] : freyaRoundOf(gym, set);
  } else {
    round = gym.showTimerPages ? const [] : freyaLastRound(gym, page: page) ?? const [];
  }
  final done = [
    for (final p in round)
      if (gym.progressOf(p.key).done && !freyaIsAdded(p.key)) p.setConfigData!,
  ];
  // Everything is watched before the first await
  final logs = {
    for (final exercise in {for (final s in done) s.exerciseId})
      exercise:
          ref
              .watch(
                pastExerciseLogsProvider(
                  routineId: routineId!,
                  exerciseId: exercise,
                  distinct: false,
                ),
              )
              .value ??
          const <Log>[],
  };
  final progression = ref.watch(freyaProgressionProvider);
  final added = await ref.watch(freyaAddedLogsProvider.future);

  final rows = <FreyaTargetRow>[];
  for (final job in await progression.problemsOf(routineId!)) {
    final set = _plannedSet(routine, job.entryId, job.exerciseId);
    final change = progression.changeOf(job);
    if (set != null && change != null) {
      rows.add(FreyaProblemRow(set, job, change));
    }
  }

  final shown = <int>{};
  for (final set in done) {
    if (shown.contains(set.slotEntryId)) {
      continue;
    }
    final all = freyaSetsToday(gym, set.exerciseId, logs[set.exerciseId]!, added: added);
    final last = all.lastIndexWhere((l) => l.slotEntryId == set.slotEntryId);
    final sets = all.sublist(0, last + 1);
    // As the plan has it now, not as the page was made
    final planned = _plannedSet(routine, set.slotEntryId, set.exerciseId);
    if (sets.isEmpty || planned == null) {
      continue;
    }
    final taken = await progression.takenAfter(routine: routine, sets: sets);
    if (taken != null) {
      final ids = {for (final e in freyaPlanEntriesFor(routine, sets.last)) e.id};
      shown.addAll(ids);
      rows.add(
        FreyaTakenRow(
          planned,
          taken,
          left: _setsLeft(gym, ids, set.exerciseId),
          delivery: progression.deliveryOf(taken.id),
        ),
      );
      continue;
    }
    final offer = await progression.offerFor(routine: routine, sets: sets);
    if (offer != null) {
      shown.addAll(offer.entries.map((e) => e.id));
      rows.add(_offerRow(gym, planned, offer, sets.last));
    }
  }
  return rows;
});

SetConfigData? _plannedSet(Routine routine, int entryId, int exerciseId) {
  for (final day in routine.dayDataGym) {
    for (final slot in day.slots) {
      for (final set in slot.setConfigs) {
        if (set.slotEntryId == entryId && set.exerciseId == exerciseId) {
          return set;
        }
      }
    }
  }
  return null;
}

int _setsLeft(GymModeState gym, Set<int> entryIds, int exerciseId) => gym.pages
    .expand((p) => p.slotPages)
    .where(
      (p) =>
          p.type == SlotPageType.log &&
          !freyaIsAdded(p.key) &&
          !gym.progressOf(p.key).done &&
          entryIds.contains(p.setConfigData!.slotEntryId) &&
          p.setConfigData!.exerciseId == exerciseId,
    )
    .length;

FreyaOfferRow _offerRow(GymModeState gym, SetConfigData set, ProgressionOffer offer, Log last) {
  final drops = <int, SetConfigData>{};
  if (set.type == SlotEntryType.dropset) {
    for (final slot in gym.dayDataGym.slots) {
      if (slot.setConfigs.any((s) => s.slotEntryId == set.slotEntryId)) {
        for (final s in slot.setConfigs) {
          if (s.type == SlotEntryType.dropset && s.exerciseId == set.exerciseId) {
            drops.putIfAbsent(s.slotEntryId, () => s);
          }
        }
      }
    }
  }
  final changing = {for (final e in offer.entries) e.id};
  return FreyaOfferRow(
    set,
    offer,
    sessionId: last.sessionId,
    dropNr: drops.length < 2 ? null : drops.keys.toList().indexOf(set.slotEntryId) + 1,
    others: [
      for (final d in drops.values)
        if (!changing.contains(d.slotEntryId)) ?d.weight,
    ],
  );
}
