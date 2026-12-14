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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.2

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';

// The widget snapshot, schema v1: the one contract between Dart and the Swift widget (FreyaWidgetSnapshot in
// tool/lamaral/swift/widget/freya_widget_shared.swift). Dates are "YYYY-MM-DD" cut in `zone`; instants epoch s.

const int kFreyaWidgetSnapshotVersion = 1;

/// = Swift FreyaWidgetShared.maxBytes.
const int kFreyaWidgetMaxBytes = 16384;

/// Window: Monday of this week … today + 13 ⇒ at most 20 dates.
const int kFreyaWidgetMaxDays = 20;
const int kFreyaWidgetMaxExercises = 6;
const int kFreyaWidgetMaxNameLength = 40;

enum FreyaRoutineStatus { active, future, ended, none }

enum FreyaDaysState { hydrated, pending, none }

enum FreyaDayKind { train, rest, none }

T _enum<T extends Enum>(List<T> values, Object? name) =>
    values.firstWhere((v) => v.name == name, orElse: () => throw FormatException('bad enum $name'));

const _listEq = ListEquality<Object?>();

@immutable
class FreyaWidgetRoutine {
  const FreyaWidgetRoutine({
    required this.id,
    required this.name,
    required this.start,
    required this.end,
  });

  final int id;
  final String name;
  final String start;
  final String end;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'start': start, 'end': end};

  static FreyaWidgetRoutine fromJson(Map<String, Object?> j) => FreyaWidgetRoutine(
    id: j['id']! as int,
    name: j['name']! as String,
    start: j['start']! as String,
    end: j['end']! as String,
  );

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetRoutine &&
      other.id == id &&
      other.name == name &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(id, name, start, end);
}

@immutable
class FreyaWidgetDay {
  const FreyaWidgetDay({
    required this.date,
    required this.kind,
    this.dayId,
    this.name,
    this.exercises = const [],
    this.more = 0,
  });

  final String date;
  final FreyaDayKind kind;
  final int? dayId;
  final String? name;
  final List<String> exercises;

  /// Distinct exercises of that day that are not listed.
  final int more;

  FreyaWidgetDay copyWith({List<String>? exercises, int? more}) => FreyaWidgetDay(
    date: date,
    kind: kind,
    dayId: dayId,
    name: name,
    exercises: exercises ?? this.exercises,
    more: more ?? this.more,
  );

  Map<String, Object?> toJson() => {
    'date': date,
    'kind': kind.name,
    'dayId': dayId,
    'name': name,
    'exercises': exercises,
    'more': more,
  };

  static FreyaWidgetDay fromJson(Map<String, Object?> j) => FreyaWidgetDay(
    date: j['date']! as String,
    kind: _enum(FreyaDayKind.values, j['kind']),
    dayId: j['dayId'] as int?,
    name: j['name'] as String?,
    exercises: [for (final e in j['exercises']! as List<Object?>) e! as String],
    more: j['more']! as int,
  );

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetDay &&
      other.date == date &&
      other.kind == kind &&
      other.dayId == dayId &&
      other.name == name &&
      _listEq.equals(other.exercises, exercises) &&
      other.more == more;

  @override
  int get hashCode => Object.hash(date, kind, dayId, name, Object.hashAll(exercises), more);
}

@immutable
class FreyaWidgetWeekTarget {
  const FreyaWidgetWeekTarget({required this.start, required this.m});

  /// The Monday ("YYYY-MM-DD").
  final String start;

  /// Expected training days that week; null = unknown (the widget then shows "N treinos").
  final int? m;

  Map<String, Object?> toJson() => {'start': start, 'm': m};

  static FreyaWidgetWeekTarget fromJson(Map<String, Object?> j) =>
      FreyaWidgetWeekTarget(start: j['start']! as String, m: j['m'] as int?);

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetWeekTarget && other.start == start && other.m == m;

  @override
  int get hashCode => Object.hash(start, m);
}

@immutable
class FreyaWidgetWeek {
  const FreyaWidgetWeek({required this.start, required this.sessionDates, required this.targets});

  /// This week's Monday.
  final String start;

  /// Distinct days with a session this week (≤ 7).
  final List<String> sessionDates;

  /// Exactly 2: this Monday and next Monday.
  final List<FreyaWidgetWeekTarget> targets;

  FreyaWidgetWeek copyWith({List<FreyaWidgetWeekTarget>? targets}) =>
      FreyaWidgetWeek(start: start, sessionDates: sessionDates, targets: targets ?? this.targets);

  Map<String, Object?> toJson() => {
    'start': start,
    'sessionDates': sessionDates,
    'targets': [for (final t in targets) t.toJson()],
  };

  static FreyaWidgetWeek fromJson(Map<String, Object?> j) => FreyaWidgetWeek(
    start: j['start']! as String,
    sessionDates: [for (final d in j['sessionDates']! as List<Object?>) d! as String],
    targets: [
      for (final t in j['targets']! as List<Object?>)
        FreyaWidgetWeekTarget.fromJson((t! as Map).cast<String, Object?>()),
    ],
  );

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetWeek &&
      other.start == start &&
      _listEq.equals(other.sessionDates, sessionDates) &&
      _listEq.equals(other.targets, targets);

  @override
  int get hashCode => Object.hash(start, Object.hashAll(sessionDates), Object.hashAll(targets));
}

@immutable
class FreyaWidgetWeight {
  const FreyaWidgetWeight({required this.value, required this.unit, required this.date});

  /// One decimal, in the profile's unit.
  final double value;

  /// "kg" or "lb".
  final String unit;
  final String date;

  Map<String, Object?> toJson() => {'value': value, 'unit': unit, 'date': date};

  static FreyaWidgetWeight fromJson(Map<String, Object?> j) => FreyaWidgetWeight(
    value: (j['value']! as num).toDouble(),
    unit: j['unit']! as String,
    date: j['date']! as String,
  );

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetWeight &&
      other.value == value &&
      other.unit == unit &&
      other.date == date;

  @override
  int get hashCode => Object.hash(value, unit, date);
}

/// Sentinel for copyWith: "leave this nullable field as it is".
const Object _keep = Object();

@immutable
class FreyaWidgetSnapshot {
  const FreyaWidgetSnapshot({
    this.v = kFreyaWidgetSnapshotVersion,
    required this.writtenAt,
    required this.owner,
    required this.zone,
    required this.locale,
    required this.routineStatus,
    required this.routine,
    required this.daysState,
    required this.daysFetchedAt,
    required this.days,
    required this.week,
    required this.weight,
  });

  final int v;

  /// Epoch seconds (UTC) of this write.
  final int writtenAt;

  /// freyaOwnerTag(serverUrl, userId): refuses merges across accounts. Not a secret.
  final String owner;

  /// IANA zone every date here is cut in (the owner's profile zone, else the device's). Empty = the device zone.
  final String zone;

  /// "pt" or "en".
  final String locale;
  final FreyaRoutineStatus routineStatus;
  final FreyaWidgetRoutine? routine;
  final FreyaDaysState daysState;

  /// Epoch s of the full fetch that produced `days`; null unless hydrated.
  final int? daysFetchedAt;
  final List<FreyaWidgetDay> days;
  final FreyaWidgetWeek week;

  /// Non-null only if some placed widget has "Mostrar peso" on.
  final FreyaWidgetWeight? weight;

  FreyaWidgetSnapshot copyWith({
    FreyaDaysState? daysState,
    Object? daysFetchedAt = _keep,
    List<FreyaWidgetDay>? days,
    FreyaWidgetWeek? week,
    Object? weight = _keep,
  }) => FreyaWidgetSnapshot(
    v: v,
    writtenAt: writtenAt,
    owner: owner,
    zone: zone,
    locale: locale,
    routineStatus: routineStatus,
    routine: routine,
    daysState: daysState ?? this.daysState,
    daysFetchedAt: identical(daysFetchedAt, _keep) ? this.daysFetchedAt : daysFetchedAt as int?,
    days: days ?? this.days,
    week: week ?? this.week,
    weight: identical(weight, _keep) ? this.weight : weight as FreyaWidgetWeight?,
  );

  Map<String, Object?> toJson() => {
    'v': v,
    'writtenAt': writtenAt,
    'owner': owner,
    'zone': zone,
    'locale': locale,
    'routineStatus': routineStatus.name,
    'routine': routine?.toJson(),
    'daysState': daysState.name,
    'daysFetchedAt': daysFetchedAt,
    'days': [for (final d in days) d.toJson()],
    'week': week.toJson(),
    'weight': weight?.toJson(),
  };

  String encode() => jsonEncode(toJson());

  /// Null for anything that is not a well-formed v1 snapshot.
  static FreyaWidgetSnapshot? tryParse(String? json) {
    if (json == null || json.isEmpty) {
      return null;
    }
    try {
      final j = (jsonDecode(json) as Map).cast<String, Object?>();
      if (j['v'] != kFreyaWidgetSnapshotVersion) {
        return null;
      }
      final routine = j['routine'];
      final weight = j['weight'];
      return FreyaWidgetSnapshot(
        writtenAt: j['writtenAt']! as int,
        owner: j['owner']! as String,
        zone: j['zone']! as String,
        locale: j['locale']! as String,
        routineStatus: _enum(FreyaRoutineStatus.values, j['routineStatus']),
        routine: routine == null
            ? null
            : FreyaWidgetRoutine.fromJson((routine as Map).cast<String, Object?>()),
        daysState: _enum(FreyaDaysState.values, j['daysState']),
        daysFetchedAt: j['daysFetchedAt'] as int?,
        days: [
          for (final d in j['days']! as List<Object?>)
            FreyaWidgetDay.fromJson((d! as Map).cast<String, Object?>()),
        ],
        week: FreyaWidgetWeek.fromJson((j['week']! as Map).cast<String, Object?>()),
        weight: weight == null
            ? null
            : FreyaWidgetWeight.fromJson((weight as Map).cast<String, Object?>()),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is FreyaWidgetSnapshot &&
      other.v == v &&
      other.writtenAt == writtenAt &&
      other.owner == owner &&
      other.zone == zone &&
      other.locale == locale &&
      other.routineStatus == routineStatus &&
      other.routine == routine &&
      other.daysState == daysState &&
      other.daysFetchedAt == daysFetchedAt &&
      _listEq.equals(other.days, days) &&
      other.week == week &&
      other.weight == weight;

  @override
  int get hashCode => Object.hash(
    v,
    writtenAt,
    owner,
    zone,
    locale,
    routineStatus,
    routine,
    daysState,
    daysFetchedAt,
    Object.hashAll(days),
    week,
    weight,
  );
}
