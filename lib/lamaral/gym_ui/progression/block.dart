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

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

/// The key in a slot entry's `config` JSON that belongs to Freya.
const freyaConfigKey = 'freya';
const _version = 1;
const _maxChanges = 5;

/// ISO 8601 with the local offset ("2026-12-29T18:05:00.000-03:00"): an instant that still tells the day it was there.
String freyaIsoWithOffset(DateTime t) {
  final local = t.toLocal();
  final o = local.timeZoneOffset;
  String two(int n) => n.abs().toString().padLeft(2, '0');
  return '${local.toIso8601String()}${o.isNegative ? '-' : '+'}${two(o.inHours)}:${two(o.inMinutes % 60)}';
}

/// A change of a target. Wraps its JSON, so keys a later version adds survive.
@immutable
class ProgressionChange {
  const ProgressionChange(this.json);

  static ProgressionChange? parse(Object? j) =>
      j is Map<String, dynamic> &&
          j['id'] is String &&
          DateTime.tryParse('${j['at']}') != null &&
          j['before'] is Map<String, dynamic> &&
          j['after'] is Map<String, dynamic>
      ? ProgressionChange(j)
      : null;

  final Map<String, dynamic> json;

  String get id => json['id'] as String;
  DateTime get at => DateTime.parse(json['at'] as String);
  String? get session => json['session'] as String?;
  int? get routine => json['routine'] as int?;
  bool get undone => json['undone'] == true;

  num? _number(String side, String field) => (json[side] as Map<String, dynamic>)[field] as num?;

  /// The plan's numbers once this change (or its undo) has arrived, and the ones it replaced.
  ({num? weight, num? reps}) get now => _numbers(undone ? 'before' : 'after');
  ({num? weight, num? reps}) get replaced => _numbers(undone ? 'after' : 'before');
  ({num? weight, num? reps}) _numbers(String side) =>
      (weight: _number(side, 'weight'), reps: _number(side, 'reps'));

  ProgressionChange undo() => ProgressionChange({...json, 'undone': true});

  /// The number found on the server becomes what an undo goes back to.
  ProgressionChange withBefore(Map<String, num?> numbers) => ProgressionChange({
    ...json,
    'before': {...json['before'] as Map<String, dynamic>, ...numbers},
  });
}

/// `config.freya` of one slot entry. Wraps its JSON, so reserved and unknown keys survive.
@immutable
class ProgressionBlock {
  const ProgressionBlock(this.json);

  factory ProgressionBlock.fresh(PlanEntry plan, num? startReps) => ProgressionBlock({
    'v': _version,
    'exercise': plan.exerciseId,
    'start_reps': startReps,
    'weight_unit': plan.weightUnitId,
    'rep_unit': plan.repUnitId,
    'changes': const <Object?>[],
  });

  /// The block in a slot entry's [config]; null when there is none or it belongs to [exercise]'s predecessor.
  static ProgressionBlock? read(Object? config, int exercise) {
    final j = config is Map ? config[freyaConfigKey] : null;
    return j is Map<String, dynamic> && j['v'] is int && j['exercise'] == exercise
        ? ProgressionBlock(j)
        : null;
  }

  final Map<String, dynamic> json;

  /// Written by a later app version: read nothing from it and never write it.
  bool get newer => (json['v'] as int) > _version;
  num? get startReps => json['start_reps'] is num ? json['start_reps'] as num : null;

  /// Oldest first.
  List<ProgressionChange> get changes => [
    if (json['changes'] case final List<dynamic> l) ...l.map(ProgressionChange.parse).nonNulls,
  ];

  ProgressionBlock _with(Iterable<ProgressionChange> changes, num? startReps) {
    final sorted = changes.toList()
      ..sort((a, b) {
        final byTime = a.at.compareTo(b.at);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
    return ProgressionBlock({
      ...json,
      'start_reps': startReps,
      'changes': [
        for (final c in sorted.skip(
          sorted.length > _maxChanges ? sorted.length - _maxChanges : 0,
        ))
          c.json,
      ],
    });
  }

  ProgressionBlock add(ProgressionChange change, {required num? startReps}) =>
      _with([...changes, change], startReps);

  /// Replaces the change with the same id; no-op when it has already been trimmed.
  ProgressionBlock replace(ProgressionChange change) => _with([
    for (final c in changes)
      if (c.id == change.id) change else c,
  ], startReps);

  ProgressionBlock without(Set<String> ids) =>
      _with(changes.where((c) => !ids.contains(c.id)), startReps);

  /// The block as the plan still shows it while changes wait: without the [applying] ones, and with the [undoing] ones
  /// still standing.
  ProgressionBlock beforeWaiting({required Set<String> applying, required Set<String> undoing}) =>
      _with([
        for (final c in changes)
          if (undoing.contains(c.id))
            ProgressionChange({...c.json, 'undone': false})
          else if (!applying.contains(c.id))
            c,
      ], startReps);

  bool sameAs(ProgressionBlock? other) =>
      other != null && const DeepCollectionEquality().equals(json, other.json);

  /// Joins the server's block and the phone's copy. Changes are joined by id: the phone's version wins, because the
  /// server can hold an older copy, and an undo on either side stays. For everything else the server wins, and what only
  /// one side has is kept at every level (keys of a later version too). [startReps] replaces the server's when the plan's
  /// reps were edited outside Freya.
  static ProgressionBlock merge(ProgressionBlock server, ProgressionBlock phone, {num? startReps}) {
    final byId = {for (final c in server.changes) c.id: c};
    for (final c in phone.changes) {
      final other = byId[c.id];
      final joined = other == null ? c : ProgressionChange(_join(c.json, other.json));
      byId[c.id] = other != null && other.undone ? joined.undo() : joined;
    }
    return ProgressionBlock(
      _join(server.json, phone.json),
    )._with(byId.values, startReps ?? server.startReps ?? phone.startReps);
  }

  /// The history that counts for [plan], and its start reps. Compares only the newest change of this routine with the
  /// plan's stored numbers:
  /// - the change's own numbers: it counts;
  /// - the ones it replaced: it never arrived, so it is left out;
  /// - neither: the plan was edited later. The history stands, and reps edited outside Freya are the new start.
  ///
  /// Changes of another routine (a copied one) are left out, the start reps stay. Not for an entry with a change still
  /// waiting to be sent: pass [settled] false.
  ({List<ProgressionChange> changes, num? startReps}) historyFor(
    PlanEntry plan, {
    bool settled = true,
  }) {
    final own = [
      for (final c in changes)
        if (c.routine == plan.routineId) c,
    ];
    final newest = own.lastOrNull;
    bool matches(({num? weight, num? reps}) n) =>
        freyaSameNumber(n.weight, plan.weight) && freyaSameNumber(n.reps, plan.reps);
    if (!settled || newest == null || matches(newest.now)) {
      return (changes: own, startReps: startReps);
    }
    if (matches(newest.replaced)) {
      return (changes: own.sublist(0, own.length - 1), startReps: startReps);
    }
    final repsEdited = !freyaSameNumber(plan.reps, newest.now.reps);
    return (changes: own, startReps: repsEdited ? plan.shownReps : startReps);
  }
}

/// Everything of both; where they differ, [first] wins. Lists of objects with an `id` are joined by it.
Map<String, dynamic> _join(Map<String, dynamic> first, Map<String, dynamic> second) => {
  ...second,
  for (final MapEntry(:key, :value) in first.entries) key: _joinValue(value, second[key]),
};

Object? _joinValue(Object? a, Object? b) {
  if (a is Map<String, dynamic> && b is Map<String, dynamic>) {
    return _join(a, b);
  }
  bool withIds(Object? l) =>
      l is List && l.every((x) => x is Map<String, dynamic> && x['id'] != null);
  if (!withIds(a) || !withIds(b)) {
    return a;
  }
  final mine = (a! as List<dynamic>).cast<Map<String, dynamic>>();
  final theirs = {for (final x in (b! as List<dynamic>).cast<Map<String, dynamic>>()) x['id']: x};
  final ids = {for (final x in mine) x['id']};
  return [
    for (final x in theirs.values)
      if (!ids.contains(x['id'])) x,
    for (final x in mine) _join(x, theirs[x['id']] ?? const {}),
  ];
}
