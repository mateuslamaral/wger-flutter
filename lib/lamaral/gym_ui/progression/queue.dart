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

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/lamaral/gym_ui/progression/block.dart';

final _logger = Logger('Freya.progression');

enum ProgressionField { reps, weight }

enum RowState { waiting, sent, conflict }

/// One number to write: only when the server still has [oldValue].
@immutable
class ProgressionRow {
  const ProgressionRow({
    required this.field,
    required this.configId,
    required this.oldValue,
    required this.newValue,
    this.state = RowState.waiting,
    this.tried = false,
    this.found,
  });

  factory ProgressionRow.fromJson(Map<String, dynamic> j) => ProgressionRow(
    field: ProgressionField.values.byName(j['field'] as String),
    configId: j['config_id'] as int,
    oldValue: j['old'] as num,
    newValue: j['new'] as num,
    state: RowState.values.byName(j['state'] as String),
    tried: j['tried'] as bool,
    found: j['found'] as num?,
  );

  final ProgressionField field;
  final int configId;
  final num oldValue;
  final num newValue;
  final RowState state;

  /// A write was started: the server may have it even without a reply.
  final bool tried;

  /// The server's number, when it was changed elsewhere. Null in a conflict: there is no single number to write over.
  final num? found;

  ProgressionRow copyWith({
    int? configId,
    num? oldValue,
    RowState? state,
    bool? tried,
    num? found,
  }) => ProgressionRow(
    field: field,
    configId: configId ?? this.configId,
    oldValue: oldValue ?? this.oldValue,
    newValue: newValue,
    state: state ?? this.state,
    tried: tried ?? this.tried,
    found: found,
  );

  ProgressionRow reversed() => ProgressionRow(
    field: field,
    configId: configId,
    oldValue: newValue,
    newValue: oldValue,
  );

  /// From the number that wasn't saved back to the plan's: the one found there, or the last one known.
  ProgressionRow toPlan() => ProgressionRow(
    field: field,
    configId: configId,
    oldValue: newValue,
    newValue: found ?? oldValue,
  );

  Map<String, dynamic> toJson() => {
    'field': field.name,
    'config_id': configId,
    'old': oldValue,
    'new': newValue,
    'state': state.name,
    'tried': tried,
    if (found != null) 'found': found,
  };
}

/// What one slot entry still has to send: the block first, then [rows] in order. No rows: only the block (a change the
/// server's copy lost, or one dismissed).
@immutable
class ProgressionJob {
  const ProgressionJob({
    required this.entryId,
    required this.exerciseId,
    required this.routineId,
    this.changeId,
    this.undo = false,
    this.blockTried = false,
    this.rows = const [],
  });

  factory ProgressionJob.fromJson(Map<String, dynamic> j) => ProgressionJob(
    entryId: j['entry'] as int,
    exerciseId: j['exercise'] as int,
    routineId: j['routine'] as int,
    changeId: j['change'] as String?,
    undo: j['undo'] as bool,
    blockTried: j['block_tried'] as bool,
    rows: [
      for (final r in j['rows'] as List<dynamic>)
        ProgressionRow.fromJson(r as Map<String, dynamic>),
    ],
  );

  final int entryId;
  final int exerciseId;
  final int routineId;

  /// Null: a repair of the block alone.
  final String? changeId;
  final bool undo;
  final bool blockTried;
  final List<ProgressionRow> rows;

  bool get tried => blockTried || rows.any((r) => r.tried);
  bool get inConflict => rows.any((r) => r.state == RowState.conflict);

  /// False: the plan's number is gone or has progression rules now, so the change can only be dismissed.
  bool get canOverwrite => rows.every((r) => r.state != RowState.conflict || r.found != null);

  bool sameWork(ProgressionJob o) =>
      entryId == o.entryId && changeId == o.changeId && undo == o.undo;

  ProgressionJob copyWith({bool? blockTried, List<ProgressionRow>? rows}) => ProgressionJob(
    entryId: entryId,
    exerciseId: exerciseId,
    routineId: routineId,
    changeId: changeId,
    undo: undo,
    blockTried: blockTried ?? this.blockTried,
    rows: rows ?? this.rows,
  );

  Map<String, dynamic> toJson() => {
    'entry': entryId,
    'exercise': exerciseId,
    'routine': routineId,
    'change': changeId,
    'undo': undo,
    'block_tried': blockTried,
    'rows': [for (final r in rows) r.toJson()],
  };
}

/// The phone's last copy of one entry's block.
@immutable
class StoredBlock {
  const StoredBlock({
    required this.entryId,
    required this.routineId,
    required this.block,
  });

  final int entryId;
  final int routineId;
  final ProgressionBlock block;

  int get exerciseId => (block.json['exercise'] as num).toInt();

  /// This routine's own changes. A copied routine carries the original's too, with the same ids.
  List<ProgressionChange> get changes => [
    for (final c in block.changes)
      if (c.routine == routineId) c,
  ];
}

/// Everything the phone keeps for one account.
@immutable
class ProgressionData {
  const ProgressionData({this.jobs = const [], this.blocks = const []});

  factory ProgressionData.fromJson(Map<String, dynamic> j) => ProgressionData(
    jobs: [
      for (final x in j['jobs'] as List<dynamic>)
        ProgressionJob.fromJson(x as Map<String, dynamic>),
    ],
    blocks: [
      for (final x in (j['blocks'] as List<dynamic>).cast<Map<String, dynamic>>())
        StoredBlock(
          entryId: x['entry'] as int,
          routineId: x['routine'] as int,
          block: ProgressionBlock(x['block'] as Map<String, dynamic>),
        ),
    ],
  );

  /// In the order they are sent.
  final List<ProgressionJob> jobs;
  final List<StoredBlock> blocks;

  ProgressionBlock? blockOf(int entryId, int exerciseId) => blocks
      .firstWhereOrNull(
        (b) => b.entryId == entryId && b.exerciseId == exerciseId,
      )
      ?.block;

  Iterable<ProgressionJob> jobsOf(int entryId) => jobs.where((j) => j.entryId == entryId);

  /// Changes (or undos) the server doesn't have yet. A change over two entries counts once.
  int get unsent => {
    for (final j in jobs)
      if (j.rows.isNotEmpty) j.changeId,
  }.length;

  ProgressionData withBlock(
    int entryId,
    int routineId,
    ProgressionBlock block,
  ) => ProgressionData(
    jobs: jobs,
    blocks: [
      for (final b in blocks)
        if (b.entryId != entryId) b,
      StoredBlock(entryId: entryId, routineId: routineId, block: block),
    ],
  );

  ProgressionData withoutBlock(int entryId) =>
      ProgressionData(jobs: jobs, blocks: [...blocks.where((b) => b.entryId != entryId)]);

  ProgressionData withJobs(Iterable<ProgressionJob> jobs) =>
      ProgressionData(jobs: List.unmodifiable(jobs), blocks: blocks);

  ProgressionData withJob(ProgressionJob job) => withJobs([
    for (final j in jobs)
      if (j.sameWork(job)) job else j,
  ]);

  ProgressionData withoutEntry(int entryId) => ProgressionData(
    jobs: [...jobs.where((j) => j.entryId != entryId)],
    blocks: [...blocks.where((b) => b.entryId != entryId)],
  );

  Map<String, dynamic> toJson() => {
    'jobs': [for (final j in jobs) j.toJson()],
    'blocks': [
      for (final b in blocks) {'entry': b.entryId, 'routine': b.routineId, 'block': b.block.json},
    ],
  };
}

/// The queue and the saved blocks, one preference per account. Holds training numbers: never log its content.
class ProgressionStore {
  ProgressionStore(this._prefs);

  final SharedPreferencesAsync _prefs;

  static String keyOf(String owner) => 'freya_progression_$owner';

  /// Throws when the preferences can't be read: what is stored may still be fine and must not be written over.
  Future<ProgressionData> read(String owner) async {
    final s = await _prefs.getString(keyOf(owner));
    try {
      return s == null
          ? const ProgressionData()
          : ProgressionData.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (e) {
      // The type only: a format error quotes the text it failed on
      _logger.warning(
        'stored targets unreadable (${e.runtimeType}), starting empty',
      );
      return const ProgressionData();
    }
  }

  Future<void> write(String owner, ProgressionData data) =>
      _prefs.setString(keyOf(owner), jsonEncode(data.toJson()));

  Future<void> clear(String owner) => _prefs.remove(keyOf(owner));
}
