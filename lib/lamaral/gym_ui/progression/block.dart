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

// Freya (lamaral fork) — health runbooks/freya-progression-storage.md (version 6)

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

/// The key in a slot entry's `config` JSON that belongs to Freya.
const freyaConfigKey = 'freya';
const _version = 1;

/// The lists that are cut, and how many of the newest stay.
const _keep = {'changes': 5, 'pushes': 6};

/// ISO 8601 with the local offset ("2026-12-29T18:05:00.000-03:00"): an instant that still tells the day it was there.
String freyaIsoWithOffset(DateTime t) {
  final local = t.toLocal();
  final o = local.timeZoneOffset;
  String two(int n) => n.abs().toString().padLeft(2, '0');
  return '${local.toIso8601String()}${o.isNegative ? '-' : '+'}${two(o.inHours)}:${two(o.inMinutes % 60)}';
}

/// How late a stored time counts. More than a day ahead of this phone's clock, it was written with a wrong clock and
/// counts as the oldest; two of those keep their own order. No time at all is older still.
@immutable
class _Rank implements Comparable<_Rank> {
  factory _Rank(Object? time) {
    final t = time is String ? DateTime.tryParse(time) : null;
    return _Rank._(
      t != null && !t.isAfter(clock.now().add(const Duration(days: 1))),
      t?.microsecondsSinceEpoch ?? 0,
    );
  }
  const _Rank._(this.credible, this.moment);

  final bool credible;
  final int moment;

  @override
  int compareTo(_Rank o) =>
      credible == o.credible ? moment.compareTo(o.moment) : (credible ? 1 : -1);
}

/// The stamp of an edit made now: always later than the [old] one it replaces, even if the clock was set back a little.
String _later(Object? old) {
  final now = clock.now();
  final rank = _Rank(old);
  return freyaIsoWithOffset(
    !rank.credible || now.microsecondsSinceEpoch > rank.moment
        ? now
        : DateTime.fromMicrosecondsSinceEpoch(rank.moment).add(const Duration(seconds: 1)),
  );
}

/// A change of a target. Wraps its JSON, so keys a later version adds survive.
@immutable
class ProgressionChange {
  const ProgressionChange(this.json);

  /// Null when a field this version reads is missing or of another type.
  static ProgressionChange? parse(Object? j) {
    bool numbers(Object? side) =>
        side is Map<String, dynamic> && side['weight'] is num? && side['reps'] is num?;
    return j is Map<String, dynamic> &&
            j['id'] is String &&
            j['at'] is String &&
            DateTime.tryParse(j['at'] as String) != null &&
            j['session'] is String? &&
            j['routine'] is int? &&
            numbers(j['before']) &&
            numbers(j['after'])
        ? ProgressionChange(j)
        : null;
  }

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

  ProgressionChange _edit(Map<String, dynamic> values) => ProgressionChange({
    ...json,
    ...values,
    'edited': _later(json['edited'] ?? json['at']),
  });

  ProgressionChange undo() => _edit({'undone': true});

  /// The number found on the server becomes what an undo goes back to.
  ProgressionChange withBefore(Map<String, num?> numbers) => _edit({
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
    'weight_unit': _weightUnit(plan),
    'rep_unit': _repUnit(plan),
    'edited': const <String, dynamic>{},
    'changes': const <Object?>[],
  });

  static Object _weightUnit(PlanEntry plan) => switch (plan.weightUnitId) {
    WEIGHT_UNIT_KG => 'kg',
    WEIGHT_UNIT_LB => 'lb',
    final id => id,
  };

  static Object _repUnit(PlanEntry plan) =>
      plan.repUnitId == REP_UNIT_REPETITIONS_ID ? 'reps' : plan.repUnitId;

  /// The block in a slot entry's [config]; null when there is none or it belongs to [exercise]'s predecessor. Check
  /// [tooNew] first.
  static ProgressionBlock? read(Object? config, int exercise) {
    final j = config is Map ? config[freyaConfigKey] : null;
    return j is Map<String, dynamic> && j['exercise'] == exercise ? ProgressionBlock(j) : null;
  }

  /// Whether [config] holds a block of a later app version: no offer and no writing for that exercise, until the app is
  /// updated.
  static bool tooNew(Object? config) {
    final j = config is Map ? config[freyaConfigKey] : null;
    return j is Map<String, dynamic> && ProgressionBlock(j).newer;
  }

  final Map<String, dynamic> json;

  /// Written by a later app version (or with a `v` that can't be read).
  bool get newer {
    final v = json['v'] ?? 1;
    return v is! num || v > _version;
  }

  num? get startReps => json['start_reps'] is num ? json['start_reps'] as num : null;

  /// A press with free weights, where a missed rep is risky. Not asked yet counts as one.
  bool get freePress => json['free_press'] != false;

  /// Oldest first.
  List<ProgressionChange> get changes => [
    if (json['changes'] case final List<dynamic> l) ...l.map(ProgressionChange.parse).nonNulls,
  ];

  ProgressionBlock _withChanges(Iterable<Map<String, dynamic>> changes) =>
      ProgressionBlock({...json, 'changes': _newest('changes', changes)});

  ProgressionBlock add(ProgressionChange change) =>
      _withChanges([..._records(json['changes']), change.json]);

  /// Replaces the change with the same id; no-op when it has already been trimmed.
  ProgressionBlock replace(ProgressionChange change) => _withChanges([
    for (final c in _records(json['changes']))
      if (c['id'] == change.id) change.json else c,
  ]);

  ProgressionBlock without(Set<String> ids) =>
      _withChanges(_records(json['changes']).where((c) => !ids.contains(c['id'])));

  /// Sets a plain value and stamps it. Clear one with null; a missing key means "this version doesn't know it".
  ProgressionBlock withValue(String key, Object? value) {
    final edited = _map(json['edited']);
    return ProgressionBlock({
      ...json,
      key: value,
      'edited': {...edited, key: _later(edited[key])},
    });
  }

  bool sameAs(ProgressionBlock? other) =>
      other != null && const DeepCollectionEquality().equals(json, other.json);

  /// Joins the server's block and the phone's copy, both of this exercise and neither [newer]. For each value the later
  /// edit wins, so an old copy written back by an editor undoes nothing; nothing that only one copy has is lost.
  static ProgressionBlock merge(ProgressionBlock server, ProgressionBlock phone) {
    final s = server.json, p = phone.json;
    final stampS = _map(s['edited']), stampP = _map(p['edited']);
    return ProgressionBlock({
      for (final key in {...s.keys, ...p.keys})
        key: switch ((key, s[key], p[key])) {
          ('v', final a, final b) => (b as num? ?? 1) > (a as num? ?? 1) ? b : a ?? b,
          ('changes' || 'pushes', final a, final b) => _newest(key, _joinRecords(a, b)),
          ('saved', final a, final b) => _joinSaved(a, b),
          ('turn', final a, final b) => _laterOf(a, b, (x) => _map(x)['at']),
          ('edited', _, _) => {
            for (final k in {...stampS.keys, ...stampP.keys})
              k: _laterOf(stampS[k], stampP[k], (x) => x),
          },
          (_, final a, _) when !p.containsKey(key) => a,
          (_, _, final b) when !s.containsKey(key) => b,
          (_, final a, final b) when _areRecords(a) && _areRecords(b) => _joinRecords(a, b),
          (_, final a, final b) => _join(a, b, _age(stampS[key], stampP[key])),
        },
    });
  }

  /// Whether a change in [routine] went to or from [reps].
  bool knowsReps(num? reps, int routine) => changes.any(
    (c) =>
        c.routine == routine &&
        (freyaSameNumber(c.now.reps, reps) || freyaSameNumber(c.replaced.reps, reps)),
  );

  /// The history that counts for [plan], and its start reps. Compares only the newest change of this routine with the
  /// plan's stored numbers:
  /// - the change's own numbers: it counts;
  /// - the ones it replaced: it never arrived, so it is left out;
  /// - neither: the plan was edited later. The history stands. Reps that no change of the history knows were edited
  ///   outside Freya and are the new start; an edit back to one of its numbers can't be told apart.
  ///
  /// The start reps are never above the plan's.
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
    if (!settled) {
      return (changes: own, startReps: startReps);
    }
    bool matches(({num? weight, num? reps}) n) =>
        freyaSameNumber(n.weight, plan.weight) && freyaSameNumber(n.reps, plan.reps);
    final arrived = newest == null || !matches(newest.replaced);
    return (
      changes: arrived ? own : own.sublist(0, own.length - 1),
      startReps: _startFor(plan, settled: true),
    );
  }

  /// This block with what follows the plan: the start reps and the units. A copied routine's stays as it is until its
  /// first own change.
  ProgressionBlock following(PlanEntry plan, {required bool settled}) {
    if (changes.isNotEmpty && changes.every((c) => c.routine != plan.routineId)) {
      return this;
    }
    final start = _startFor(plan, settled: settled);
    final block = freyaSameNumber(start, startReps) ? this : withValue('start_reps', start);
    return block.withUnitsOf(plan);
  }

  /// The units are the plan's, also when they were changed there later. The numbers are never converted.
  ProgressionBlock withUnitsOf(PlanEntry plan) {
    var block = this;
    for (final (key, unit) in [
      if (plan.unitKnown) ('weight_unit', _weightUnit(plan)),
      ('rep_unit', _repUnit(plan)),
    ]) {
      if (block.json[key] != null && block.json[key] != unit) {
        block = block.withValue(key, unit);
      }
    }
    return block;
  }

  num? _startFor(PlanEntry plan, {required bool settled}) {
    final reps = plan.shownReps;
    if (reps == null) {
      return startReps;
    }
    // Any number of its history can be Freya's own: a change half sent, undone or of a second phone
    if (changes.any((c) => c.routine == plan.routineId) && !knowsReps(plan.reps, plan.routineId)) {
      return reps;
    }
    // Above the plan's reps it would make an offer he never did
    return settled && startReps != null && startReps! > reps ? reps : startReps;
  }
}

// --- joining two copies ------------------------------------------------------------------------------------------

Map<String, dynamic> _map(Object? x) => x is Map<String, dynamic> ? x : const {};

bool _areRecords(Object? x) => x is List && x.isNotEmpty && x.every((r) => _map(r)['id'] != null);

List<Map<String, dynamic>> _records(Object? x) => [
  if (x is List)
    for (final r in x)
      if (r is Map<String, dynamic> && r['id'] != null) r,
];

int _byTime(Map<String, dynamic> a, Map<String, dynamic> b) {
  final time = _Rank(a['at']).compareTo(_Rank(b['at']));
  return time != 0 ? time : '${a['id']}'.compareTo('${b['id']}');
}

/// In time order, cut to what the list [key] keeps.
List<Map<String, dynamic>> _newest(String key, Iterable<Map<String, dynamic>> records) {
  final sorted = records.sorted(_byTime);
  return sorted.sublist(math.max(0, sorted.length - _keep[key]!));
}

/// Above 0: the phone's is later; 0: the same age.
int _age(Object? server, Object? phone) => _Rank(phone).compareTo(_Rank(server));

/// The one with the later time; the server's when it is the same, and never a missing one.
Object? _laterOf(Object? server, Object? phone, Object? Function(Object?) time) =>
    server == null || phone != null && _age(time(server), time(phone)) > 0 ? phone : server;

/// Everything of both, at every level. Where they differ, the later one's; at the same age a filled value beats null,
/// then the server's.
Object? _join(Object? server, Object? phone, int age) {
  if (server is Map<String, dynamic> && phone is Map<String, dynamic>) {
    return <String, dynamic>{
      ...phone,
      for (final MapEntry(:key, :value) in server.entries)
        key: phone.containsKey(key) ? _join(value, phone[key], age) : value,
    };
  }
  return age > 0 || age == 0 && server == null ? phone : server;
}

/// The same record in both copies. `undone` and `gone` only go one way.
Map<String, dynamic> _joinRecord(Map<String, dynamic> server, Map<String, dynamic> phone) {
  final joined =
      _join(
            server,
            phone,
            _age(server['edited'] ?? server['at'], phone['edited'] ?? phone['at']),
          )!
          as Map<String, dynamic>;
  final gone = joined['gone'] ?? server['gone'] ?? phone['gone'];
  return {
    ...joined,
    if (server['undone'] == true || phone['undone'] == true) 'undone': true,
    'gone': ?gone,
  };
}

List<Map<String, dynamic>> _joinRecords(Object? server, Object? phone) {
  final byId = {for (final r in _records(server)) r['id']: r};
  for (final r in _records(phone)) {
    final other = byId[r['id']];
    byId[r['id']] = other == null ? r : _joinRecord(other, r);
  }
  return byId.values.sorted(_byTime);
}

/// One kept suggestion: the later one, never a mix of two.
Object? _joinSaved(Object? server, Object? phone) {
  if (server is! Map<String, dynamic> || phone is! Map<String, dynamic>) {
    return server is Map ? server : phone ?? server;
  }
  return server['id'] == phone['id']
      ? _joinRecord(server, phone)
      : (_byTime(phone, server) > 0 ? phone : server);
}
