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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §3

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/core/network/base_provider.dart';
import 'package:wger/core/network/wger_base.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

/// The server side of a target change. Every write is a PATCH of one existing row with only the field that changes.
class ProgressionRepository {
  ProgressionRepository(this._base);

  final WgerBaseProvider _base;

  /// The base provider's writes have no timeout of their own.
  static const _timeout = Duration(seconds: 20);

  /// The routine's stored numbers, one full structure read.
  Future<Map<int, PlanEntry>> loadPlan(int routineId) async {
    final json = await _base.fetch(
      _base.makeUrl('routine', id: routineId, objectMethod: 'structure'),
    );
    return freyaPlanOf(Routine.fromJson(json as Map<String, dynamic>));
  }

  Future<void> writeConfig(int entryId, Map<String, dynamic> config) =>
      _base.patch({'config': config}, _base.makeUrl('slot-entry', id: entryId)).timeout(_timeout);

  Future<void> writeNumber(ProgressionField field, int configId, num value) => _base
      .patch(
        {'value': value},
        _base.makeUrl(switch (field) {
          ProgressionField.weight => 'weight-config',
          ProgressionField.reps => 'repetitions-config',
        }, id: configId),
      )
      .timeout(_timeout);
}

/// Every slot entry of [routine] by id.
Map<int, PlanEntry> freyaPlanOf(Routine routine) => {
  for (final day in routine.days)
    for (final slot in day.slots)
      for (final e in slot.entries)
        if (e.id != null) e.id!: PlanEntry.of(e, routine.id!),
};

/// Read per operation, like routinesRepositoryProvider: always the current session's client.
final freyaProgressionRepositoryProvider = Provider.autoDispose<ProgressionRepository>(
  (ref) => ProgressionRepository(ref.read(wgerBaseProvider)),
);
