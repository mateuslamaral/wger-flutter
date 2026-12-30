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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §3; hook H14

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/repository.dart' show freyaPlanOf;
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

final _logger = Logger('Freya.progression');

/// The targets the server doesn't have yet, laid over every routine the app loads (hook H14 in routines_notifier.dart),
/// so gym mode, a refetch, a restart and the watch's copy all see the same target. Empty while gym_ui is off: only
/// FreyaProgression fills it.
@immutable
class ProgressionOverlay {
  const ProgressionOverlay({this.jobs = const [], this.reverts = const []});

  final List<ProgressionJob> jobs;

  /// Undone before anything was sent, or met another number on the server: puts the plan's number back into routines
  /// already in memory.
  final List<ProgressionJob> reverts;
}

class FreyaProgressionLink extends Notifier<ProgressionOverlay> {
  /// FreyaProgression's listener for a full, successful load, before anything is laid over it.
  void Function(int routineId, Map<int, PlanEntry> plan)? onLoaded;

  /// The signed-in account's tag; a load that began under another one is not reported.
  String? owner;

  @override
  ProgressionOverlay build() => const ProgressionOverlay();

  void publish(ProgressionOverlay overlay) => state = overlay;

  /// Hook H14: the server's answer, untouched. [startedBy] is [owner] from before the request.
  void routineLoaded(Routine routine, String? startedBy) => _guarded(() {
    final id = routine.id;
    final listener = onLoaded;
    if (id == null || listener == null || startedBy != owner) {
      return;
    }
    if (state.reverts.any((j) => j.routineId == id)) {
      state = ProgressionOverlay(
        jobs: state.jobs,
        reverts: [...state.reverts.where((j) => j.routineId != id)],
      );
    }
    listener(id, freyaPlanOf(routine));
  });

  /// Hook H14: lays the waiting targets over [routine]. Safe to repeat: a number is only replaced where the plan still
  /// has the old one. A change that met another number on the server waits for his answer, and so do those behind it: the
  /// server's plan shows.
  void layOver(Routine routine) => _guarded(() {
    for (final job in state.reverts.where((j) => j.routineId == routine.id)) {
      _layOver(routine, job);
    }
    final held = <int>{};
    for (final job in state.jobs.where((j) => j.routineId == routine.id)) {
      if (job.inConflict) {
        held.add(job.entryId);
      } else if (!held.contains(job.entryId)) {
        _layOver(routine, job);
      }
    }
  });

  /// A fault here must never keep the app from loading a routine.
  void _guarded(void Function() run) {
    try {
      run();
    } catch (e) {
      _logger.warning('targets not laid over the routine (${e.runtimeType})');
    }
  }
}

final freyaProgressionLinkProvider = NotifierProvider<FreyaProgressionLink, ProgressionOverlay>(
  FreyaProgressionLink.new,
);

void _layOver(Routine routine, ProgressionJob job) {
  for (final day in routine.days) {
    for (final slot in day.slots) {
      for (final entry in slot.entries) {
        if (entry.id != job.entryId || entry.exerciseId != job.exerciseId) {
          continue;
        }
        for (final row in job.rows) {
          final weight = row.field == ProgressionField.weight;
          final config = entry
              .getConfigsByType(
                weight ? ConfigType.weight : ConfigType.repetitions,
              )
              .firstOrNull;
          if (config == null || !freyaSameNumber(config.value, row.oldValue)) {
            continue;
          }
          config.value = row.newValue;
          for (final data in [...routine.dayData, ...routine.dayDataGym]) {
            _showIn(data, entry.id!, weight, row.newValue);
          }
        }
      }
    }
  }
}

final _number = RegExp(r'\d+(?:\.\d+)?');

void _showIn(DayData data, int entryId, bool weight, num value) {
  for (final slot in data.slots) {
    for (final set in slot.setConfigs) {
      if (set.slotEntryId != entryId) {
        continue;
      }
      if (weight) {
        set.weight = freyaServerRound(value, set.weightRounding);
      } else {
        set.repetitions = freyaServerRound(value, set.repetitionsRounding);
      }
      final shown = weight ? set.weight! : set.repetitions!;
      set.textRepr = _reword(set.textRepr, weight, shown);
      set.textReprShort = set.textReprShort == null
          ? null
          : _reword(set.textReprShort!, weight, shown);
    }
  }
}

/// The server's words for a set with another number: "3 Sets, 8 × 60 kg @ 2 RiR 120s rest". The app shows them where it
/// has no numbers of its own.
String _reword(String text, bool weight, num value) {
  final start = RegExp(r'^\d[\d-]* [^,×]+, ').firstMatch(text)?.end ?? 0;
  final times = text.indexOf(' × ', start);
  final from = weight && times >= 0 ? times + 3 : start;
  return text.substring(0, from) + text.substring(from).replaceFirst(_number, '$value');
}
