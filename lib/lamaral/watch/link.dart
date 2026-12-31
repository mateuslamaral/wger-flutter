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

// Freya (lamaral fork) — tool/lamaral/watch/PROTOCOL.md §8 (protocol v2, the live link); health
// runbooks/freya-phone-watch-interaction-REVIEW.md §4.2 (Together) and §4.7 (Watch-led).

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:wger/lamaral/watch/protocol.dart' show WatchParseError, watchIso;

// Pure: no Flutter widgets, no I/O. The watch's copy is tool/lamaral/watch/FreyaWatchCore/Link.swift; both are tested
// against test/lamaral/watch/fixtures/link_*.json. Every key is always sent, null when empty (W-F2).

const int watchLinkVersion = 2;

/// One link message is small; anything bigger is refused before it is decoded.
const int watchLinkMaxBytes = 16 * 1024;

enum WatchLinkPhase { active, endPrompt, ended }

/// Together: `log`, `skipRest`, `addRest`, `select`, `draft`, `pause`, `end` (watch → phone; its `end` carries `at`).
/// Watch-led: `log`, `skipRest`, `addRest`, `pause`, `end` (phone → watch, step 5; its `end` carries `at` too).
enum WatchLinkOp { log, skipRest, addRest, select, draft, pause, end }

/// A set's values: the draft in `live`, the logged values in a `log` command and in `doneValues`, a watch edit in a
/// `draft` command.
@immutable
class WatchLinkValues {
  const WatchLinkValues({
    required this.reps,
    required this.weight,
    required this.rir,
    this.weightUnit,
  });

  final num? reps;
  final num? weight;
  final num? rir;

  /// The weight's unit (the copy's `weightUnitId`); null when unknown. A set is saved in it, never converted.
  final int? weightUnit;

  Map<String, Object?> toJson() => {
    'reps': reps,
    'weight': weight,
    'rir': rir,
    'weightUnit': weightUnit,
  };

  @override
  bool operator ==(Object other) =>
      other is WatchLinkValues &&
      other.reps == reps &&
      other.weight == weight &&
      other.rir == rir &&
      other.weightUnit == weightUnit;

  @override
  int get hashCode => Object.hash(reps, weight, rir, weightUnit);
}

/// What a watch edit (`cmd draft`) was based on: the phone's [epoch] and [rev] for the set, and the watch's own
/// counter [edit] for it.
@immutable
class WatchLinkDraftBase {
  const WatchLinkDraftBase({required this.epoch, required this.rev, required this.edit});

  final String epoch;
  final int rev;
  final int edit;

  Map<String, Object?> toJson() => {'epoch': epoch, 'rev': rev, 'edit': edit};

  @override
  bool operator ==(Object other) =>
      other is WatchLinkDraftBase && other.epoch == epoch && other.rev == rev && other.edit == edit;

  @override
  int get hashCode => Object.hash(epoch, rev, edit);
}

/// A rest, named by its end in whole milliseconds on the sender's clock.
@immutable
class WatchLinkRest {
  const WatchLinkRest({required this.endsAt, required this.total});

  final int endsAt;
  final int total;

  Map<String, Object?> toJson() => {'endsAt': endsAt, 'total': total};

  @override
  bool operator ==(Object other) =>
      other is WatchLinkRest && other.endsAt == endsAt && other.total == total;

  @override
  int get hashCode => Object.hash(endsAt, total);
}

sealed class WatchLinkMessage {
  const WatchLinkMessage();

  Map<String, Object?> toJson();
}

@immutable
final class WatchLinkLive extends WatchLinkMessage {
  const WatchLinkLive({
    required this.owner,
    required this.sessionId,
    required this.routineId,
    required this.dayId,
    required this.iteration,
    required this.setKey,
    required this.draft,
    required this.canLog,
    required this.rest,
    required this.paused,
    required this.phase,
    required this.done,
    required this.lastSeq,
    required this.unsent,
    required this.workoutStart,
    required this.sentAt,
    required this.exercise,
    this.draftEpoch,
    this.draftRev = 0,
    this.watchEdit = 0,
    this.doneValues = const {},
  });

  final String owner;
  final String sessionId;
  final int routineId;
  final int dayId;
  final int iteration;

  /// The current set (`<slotEntryId>:<n>`); null when there is none.
  final String? setKey;
  final WatchLinkValues? draft;

  /// Watch-led: whether the watch would apply a `log` for [setKey] now. Together sends true.
  final bool canLog;
  final WatchLinkRest? rest;
  final bool paused;
  final WatchLinkPhase phase;
  final List<String> done;

  /// The last command applied (0 before the first).
  final int lastSeq;

  /// Sets waiting on the watch for its own road to the server (health review §4.9.4), plus its follow-mode commands
  /// not yet covered by the phone.
  final int unsent;

  /// When the workout started, in whole ms on the sender's clock: the watch's Health workout starts there.
  final int workoutStart;

  /// When this `live` was built, in whole ms on the sender's clock. Its age is judged by this, never by arrival.
  final int sentAt;

  /// The current set's exercise as the sender shows it (1–120 characters, no control characters); null when none.
  final String? exercise;

  /// Part 2: names the phone's version of [setKey]'s values. [draftEpoch] (8–32 lowercase hex) is made when the
  /// phone's link opens (null in the watch's own `live`s); [draftRev] is raised only by the phone's own changes to
  /// that set; [watchEdit] is the last watch edit (`cmd draft`) the phone applied to it.
  final String? draftEpoch;
  final int draftRev;
  final int watchEdit;

  /// The logged values of at most 100 done sets, oldest first; every key is in [done]. The encoder drops the oldest
  /// when the whole `live` would pass [watchLinkMaxBytes].
  final Map<String, WatchLinkValues> doneValues;

  @override
  Map<String, Object?> toJson() => {
    'v': watchLinkVersion,
    'kind': 'live',
    'owner': owner,
    'sessionId': sessionId,
    'routineId': routineId,
    'dayId': dayId,
    'iteration': iteration,
    'setKey': setKey,
    'draft': draft?.toJson(),
    'canLog': canLog,
    'rest': rest?.toJson(),
    'paused': paused,
    'phase': phase.name,
    'done': done,
    'lastSeq': lastSeq,
    'unsent': unsent,
    'workoutStart': workoutStart,
    'sentAt': sentAt,
    'exercise': exercise,
    'draftEpoch': draftEpoch,
    'draftRev': draftRev,
    'watchEdit': watchEdit,
    'doneValues': {for (final e in doneValues.entries) e.key: e.value.toJson()},
  };
}

@immutable
final class WatchLinkCommand extends WatchLinkMessage {
  const WatchLinkCommand._({
    required this.op,
    required this.owner,
    required this.sessionId,
    required this.seq,
    this.setKey,
    this.values,
    this.rest,
    this.paused,
    this.saveToHealth,
    this.at,
    this.base,
  });

  /// [at]: when the set was logged on the sending device, in whole ms.
  const WatchLinkCommand.log({
    required String owner,
    required String sessionId,
    required int seq,
    required String setKey,
    required WatchLinkValues values,
    required int at,
  }) : this._(
         op: WatchLinkOp.log,
         owner: owner,
         sessionId: sessionId,
         seq: seq,
         setKey: setKey,
         values: values,
         at: at,
       );

  /// [rest]: the `endsAt` of the rest the sender saw.
  const WatchLinkCommand.skipRest({
    required String owner,
    required String sessionId,
    required int seq,
    required int rest,
  }) : this._(op: WatchLinkOp.skipRest, owner: owner, sessionId: sessionId, seq: seq, rest: rest);

  const WatchLinkCommand.addRest({
    required String owner,
    required String sessionId,
    required int seq,
    required int rest,
  }) : this._(op: WatchLinkOp.addRest, owner: owner, sessionId: sessionId, seq: seq, rest: rest);

  /// A swipe: never sequenced (no seq), sent by message only.
  const WatchLinkCommand.select({
    required String owner,
    required String sessionId,
    required String setKey,
  }) : this._(
         op: WatchLinkOp.select,
         owner: owner,
         sessionId: sessionId,
         seq: null,
         setKey: setKey,
       );

  /// A watch edit of the set on screen (Together): never sequenced, sent by message only.
  const WatchLinkCommand.draft({
    required String owner,
    required String sessionId,
    required String setKey,
    required WatchLinkValues values,
    required WatchLinkDraftBase base,
  }) : this._(
         op: WatchLinkOp.draft,
         owner: owner,
         sessionId: sessionId,
         seq: null,
         setKey: setKey,
         values: values,
         base: base,
       );

  /// [paused]: the target state (the watch's pause is a toggle).
  const WatchLinkCommand.pause({
    required String owner,
    required String sessionId,
    required int seq,
    required bool paused,
  }) : this._(op: WatchLinkOp.pause, owner: owner, sessionId: sessionId, seq: seq, paused: paused);

  /// Watch-led end, with the phone's Salvar no Saúde choice.
  const WatchLinkCommand.end({
    required String owner,
    required String sessionId,
    required int seq,
    required bool saveToHealth,
  }) : this._(
         op: WatchLinkOp.end,
         owner: owner,
         sessionId: sessionId,
         seq: seq,
         saveToHealth: saveToHealth,
       );

  /// Together: the watch ended the workout it follows. [at]: the tap, in whole ms.
  const WatchLinkCommand.watchEnd({
    required String owner,
    required String sessionId,
    required int seq,
    required int at,
  }) : this._(op: WatchLinkOp.end, owner: owner, sessionId: sessionId, seq: seq, at: at);

  final WatchLinkOp op;

  /// The account of the copy the watch followed: a command is applied only to a session of that owner, and a late
  /// one is held for Revisar only under it.
  final String owner;
  final String sessionId;

  /// 1…1000000; null only for [WatchLinkOp.select] and [WatchLinkOp.draft], which are never sequenced.
  final int? seq;
  final String? setKey;
  final WatchLinkValues? values;
  final int? rest;
  final bool? paused;
  final bool? saveToHealth;

  /// `log`: when the set was logged, in whole ms (the row's date, not when the phone applied it). Together `end`:
  /// when the watch's end was tapped.
  final int? at;

  /// `draft` only: what the watch's edit was based on.
  final WatchLinkDraftBase? base;

  /// [at] as a UTC instant.
  DateTime? get loggedAt =>
      at == null ? null : DateTime.fromMillisecondsSinceEpoch(at!, isUtc: true);

  @override
  Map<String, Object?> toJson() => {
    'v': watchLinkVersion,
    'kind': 'cmd',
    'op': op.name,
    'owner': owner,
    'sessionId': sessionId,
    'seq': seq,
    'setKey': setKey,
    'values': values?.toJson(),
    'rest': rest,
    'paused': paused,
    'saveToHealth': saveToHealth,
    'at': at,
    'base': base?.toJson(),
  };
}

/// Together: the phone finished the session the watch follows.
@immutable
final class WatchLinkEnd extends WatchLinkMessage {
  const WatchLinkEnd({required this.sessionId, required this.save, required this.endedAt});

  final String sessionId;
  final bool save;
  final DateTime endedAt;

  @override
  Map<String, Object?> toJson() => {
    'v': watchLinkVersion,
    'kind': 'end',
    'sessionId': sessionId,
    'save': save,
    'endedAt': watchIso(endedAt),
  };
}

@immutable
final class WatchLinkStatus extends WatchLinkMessage {
  const WatchLinkStatus();

  @override
  Map<String, Object?> toJson() => {'v': watchLinkVersion, 'kind': 'status'};
}

@immutable
final class WatchLinkIdle extends WatchLinkMessage {
  const WatchLinkIdle({this.unsent = 0});

  /// As [WatchLinkLive.unsent].
  final int unsent;

  @override
  Map<String, Object?> toJson() => {'v': watchLinkVersion, 'kind': 'idle', 'unsent': unsent};
}

/// The JSON string the plugin sends under the `freya` key. A `live` that would pass [watchLinkMaxBytes] drops its
/// oldest `doneValues` first (never a `done` key).
/// The userInfo key of [WatchLinkAck]: its own, so an older watch ignores it.
const watchLinkAckKey = 'freya_ack';

/// The most seqs one [WatchLinkAck] names (the watch refuses more).
const watchLinkAckMaxSeqs = 500;

/// Phone → watch, by `transferUserInfo` under [watchLinkAckKey] (switch review M5): these queued commands of one
/// account's workout are handled here (applied, held in Revisar, or already had). WatchConnectivity calls a transfer
/// delivered even when the phone failed to store it, so the watch keeps a closed workout's commands until this
/// names them. Not a [WatchLinkMessage]: the phone never receives one.
@immutable
final class WatchLinkAck {
  const WatchLinkAck({required this.owner, required this.sessionId, required this.seqs});

  final String owner;
  final String sessionId;
  final List<int> seqs;

  Map<String, Object?> toJson() => {
    'v': watchLinkVersion,
    'kind': 'ack',
    'owner': owner,
    'sessionId': sessionId,
    'seqs': seqs,
  };
}

String encodeWatchLinkAck(WatchLinkAck a) => jsonEncode(a.toJson());

String encodeWatchLink(WatchLinkMessage m) {
  final json = m.toJson();
  var text = jsonEncode(json);
  if (m is! WatchLinkLive || utf8.encode(text).length <= watchLinkMaxBytes) {
    return text;
  }
  final values = {...(json['doneValues']! as Map<String, Object?>)};
  while (values.isNotEmpty && utf8.encode(text).length > watchLinkMaxBytes) {
    values.remove(values.keys.first);
    text = jsonEncode({...json, 'doneValues': values});
  }
  return text;
}

/// The result of [parseWatchLink]: exactly one of [message] / [error] is set.
@immutable
class WatchLinkParseResult {
  const WatchLinkParseResult.ok(WatchLinkMessage this.message) : error = null;

  const WatchLinkParseResult.fail(WatchParseError this.error) : message = null;

  final WatchLinkMessage? message;
  final WatchParseError? error;
}

/// What the phone receives (PROTOCOL §8): `live`, `idle`, `status`, and `cmd` with a Together op (the watch's `end`
/// with `at` included). Anything else fails, `end` and the Watch-led `cmd end` (with `saveToHealth`) included (only
/// the watch receives those). Never throws.
WatchLinkParseResult parseWatchLink(String text) {
  if (utf8.encode(text).length > watchLinkMaxBytes) {
    return const WatchLinkParseResult.fail(WatchParseError.value);
  }
  final Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException {
    return const WatchLinkParseResult.fail(WatchParseError.json);
  }
  if (raw is! Map<String, Object?>) {
    return const WatchLinkParseResult.fail(WatchParseError.shape);
  }
  if (raw['v'] is int && (raw['v']! as int) > watchLinkVersion) {
    return const WatchLinkParseResult.fail(WatchParseError.version);
  }
  try {
    final m = switch (raw['kind']) {
      'live' => _live(raw),
      'cmd' => _command(raw),
      'status' => _bare(raw, const WatchLinkStatus()),
      'idle' => _idle(raw),
      _ => throw const _Fail(WatchParseError.kind),
    };
    return WatchLinkParseResult.ok(m);
  } on _Fail catch (f) {
    return WatchLinkParseResult.fail(f.code);
  }
}

/// The phone's gym-mode page key (`log:<slotEntryId>:<n>`) as the watch's set key (`<slotEntryId>:<n>`); an
/// exercise added during the workout (`added:<i>:log:<n>`, its i-th) as `x<i + addedBase>:<n>`; null for any other
/// page. Both count `n` over the day (an added exercise over its own sets). [addedBase]: the added exercises an
/// earlier workout of the same link session already named, so an id is never used twice in a session.
String? watchLinkSetKey(String phonePageKey, {int addedBase = 0}) {
  final m = RegExp(r'^log:(\d{1,10}:\d{1,4})$').firstMatch(phonePageKey);
  if (m != null) {
    return m.group(1);
  }
  final a = RegExp(r'^added:(\d{1,9}):log:(\d{1,4})$').firstMatch(phonePageKey);
  if (a == null) {
    return null;
  }
  final id = int.parse(a.group(1)!) + addedBase;
  return id >= 1 && id <= 9999999999 ? 'x$id:${a.group(2)}' : null;
}

/// The phone's gym-mode page key of the watch's set key [setKey] ([watchLinkSetKey] backwards); null when it names
/// none (an added exercise of an earlier workout of the session).
String? watchLinkPageKey(String setKey, {int addedBase = 0}) {
  final a = RegExp(r'^x(\d{1,10}):(\d{1,4})$').firstMatch(setKey);
  if (a == null) {
    return _setKey.hasMatch(setKey) ? 'log:$setKey' : null;
  }
  final i = int.parse(a.group(1)!) - addedBase;
  return i >= 1 ? 'added:$i:log:${a.group(2)}' : null;
}

/// One rest rule for both apps and every mode (health review §4.2); the watch's copy is `RestRule` in
/// FreyaWatchCore/Session.swift, and both are tested against test/lamaral/watch/fixtures/rest_rule.json.
/// - [planned] > 0 → that rest; [planned] 0 → no rest (drop sets);
/// - nothing planned → [defaultSeconds] when the default countdown is on (non-null and > 0), else no rest;
/// - never between members of one superset round, only after the round's last member.
int? watchRestRule({
  required int? planned,
  required int? defaultSeconds,
  required bool insideSupersetRound,
}) {
  if (insideSupersetRound) {
    return null;
  }
  if (planned != null) {
    return planned > 0 ? planned : null;
  }
  if (defaultSeconds != null && defaultSeconds > 0) {
    return defaultSeconds;
  }
  return null;
}

// --- strict parse --------------------------------------------------------------------------------------------------

class _Fail implements Exception {
  const _Fail(this.code);

  final WatchParseError code;
}

final RegExp _anyUuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final RegExp _setKey = RegExp(r'^x?\d{1,10}:\d{1,4}$');
final RegExp _epoch = RegExp(r'^[0-9a-f]{8,32}$');
final RegExp _owner = RegExp(r'^\d{1,12}@[0-9a-f]{8}$');

/// 2020-09-13 … 2100-01-01 in ms.
const int _endsAtMin = 1600000000000;
const int _endsAtMax = 4102444800000;

const _liveKeys = {
  'v',
  'kind',
  'owner',
  'sessionId',
  'routineId',
  'dayId',
  'iteration',
  'setKey',
  'draft',
  'canLog',
  'rest',
  'paused',
  'phase',
  'done',
  'lastSeq',
  'unsent',
  'workoutStart',
  'sentAt',
  'exercise',
  'draftEpoch',
  'draftRev',
  'watchEdit',
  'doneValues',
};
const _cmdKeys = {
  'v',
  'kind',
  'op',
  'owner',
  'sessionId',
  'seq',
  'setKey',
  'values',
  'rest',
  'paused',
  'saveToHealth',
  'at',
  'base',
};

Map<String, Object?> _object(Object? o, Set<String> keys) {
  if (o is! Map<String, Object?>) {
    throw const _Fail(WatchParseError.shape);
  }
  if (o.length != keys.length || !o.keys.every(keys.contains)) {
    throw const _Fail(WatchParseError.keys);
  }
  return o;
}

void _version(Map<String, Object?> m) {
  if (m['v'] is! int || m['v'] != watchLinkVersion) {
    throw const _Fail(WatchParseError.version);
  }
}

int _int(Object? v, int min, int max) {
  if (v is! int) {
    throw const _Fail(WatchParseError.type);
  }
  if (v < min || v > max) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

bool _bool(Object? v) {
  if (v is! bool) {
    throw const _Fail(WatchParseError.type);
  }
  return v;
}

bool? _boolOrNull(Object? v) => v == null ? null : _bool(v);

String _match(Object? v, RegExp re) {
  if (v is! String || !re.hasMatch(v)) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

String? _matchOrNull(Object? v, RegExp re) => v == null ? null : _match(v, re);

num? _value(Object? v) {
  if (v == null) {
    return null;
  }
  if (v is! num) {
    throw const _Fail(WatchParseError.type);
  }
  if (!v.isFinite || v < 0 || v > 100000) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

WatchLinkValues? _values(Object? o) {
  if (o == null) {
    return null;
  }
  final m = _object(o, const {'reps', 'weight', 'rir', 'weightUnit'});
  return WatchLinkValues(
    reps: _value(m['reps']),
    weight: _value(m['weight']),
    rir: _value(m['rir']),
    weightUnit: m['weightUnit'] == null ? null : _int(m['weightUnit'], 1, 0x7fffffff),
  );
}

WatchLinkDraftBase? _base(Object? o) {
  if (o == null) {
    return null;
  }
  final m = _object(o, const {'epoch', 'rev', 'edit'});
  return WatchLinkDraftBase(
    epoch: _match(m['epoch'], _epoch),
    rev: _int(m['rev'], 0, 1000000),
    edit: _int(m['edit'], 1, 1000000),
  );
}

/// At most 100 sets, each one in [done], in the order sent (oldest first).
Map<String, WatchLinkValues> _doneValues(Object? o, List<String> done) {
  if (o is! Map<String, Object?>) {
    throw const _Fail(WatchParseError.type);
  }
  if (o.length > 100 || !o.keys.every(done.contains)) {
    throw const _Fail(WatchParseError.value);
  }
  return Map.unmodifiable({
    for (final e in o.entries) e.key: _values(e.value) ?? (throw const _Fail(WatchParseError.type)),
  });
}

WatchLinkRest? _rest(Object? o) {
  if (o == null) {
    return null;
  }
  final m = _object(o, const {'endsAt', 'total'});
  return WatchLinkRest(
    endsAt: _int(m['endsAt'], _endsAtMin, _endsAtMax),
    total: _int(m['total'], 0, 3600),
  );
}

WatchLinkLive _live(Map<String, Object?> raw) {
  final m = _object(raw, _liveKeys);
  _version(m);
  final phase = WatchLinkPhase.values.where((p) => p.name == m['phase']).firstOrNull;
  if (phase == null) {
    throw const _Fail(WatchParseError.value);
  }
  final done = m['done'];
  if (done is! List || done.length > 500) {
    throw const _Fail(WatchParseError.value);
  }
  final keys = [for (final k in done) _match(k, _setKey)];
  if (keys.toSet().length != keys.length) {
    throw const _Fail(WatchParseError.value);
  }
  return WatchLinkLive(
    owner: _match(m['owner'], _owner),
    sessionId: _match(m['sessionId'], _anyUuid),
    routineId: _int(m['routineId'], 1, 0x7fffffff),
    dayId: _int(m['dayId'], 1, 0x7fffffff),
    iteration: _int(m['iteration'], 1, 10000),
    setKey: _matchOrNull(m['setKey'], _setKey),
    draft: _values(m['draft']),
    canLog: _bool(m['canLog']),
    rest: _rest(m['rest']),
    paused: _bool(m['paused']),
    phase: phase,
    done: List.unmodifiable(keys),
    lastSeq: _int(m['lastSeq'], 0, 1000000),
    unsent: _int(m['unsent'], 0, 100000),
    workoutStart: _int(m['workoutStart'], _endsAtMin, _endsAtMax),
    sentAt: _int(m['sentAt'], _endsAtMin, _endsAtMax),
    exercise: _exercise(m['exercise']),
    draftEpoch: _matchOrNull(m['draftEpoch'], _epoch),
    draftRev: _int(m['draftRev'], 0, 1000000),
    watchEdit: _int(m['watchEdit'], 0, 1000000),
    doneValues: _doneValues(m['doneValues'], keys),
  );
}

final RegExp _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

/// 1–120 runes (the watch counts Unicode scalars, the same), no control characters (Cc).
String? _exercise(Object? v) {
  if (v == null) {
    return null;
  }
  if (v is! String) {
    throw const _Fail(WatchParseError.type);
  }
  if (v.isEmpty || v.runes.length > 120 || _control.hasMatch(v)) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

WatchLinkCommand _command(Map<String, Object?> raw) {
  final m = _object(raw, _cmdKeys);
  _version(m);
  final op = WatchLinkOp.values.where((o) => o.name == m['op']).firstOrNull;
  if (op == null) {
    throw const _Fail(WatchParseError.value);
  }
  final c = WatchLinkCommand._(
    op: op,
    owner: _match(m['owner'], _owner),
    sessionId: _match(m['sessionId'], _anyUuid),
    seq: m['seq'] == null ? null : _int(m['seq'], 1, 1000000),
    setKey: _matchOrNull(m['setKey'], _setKey),
    values: _values(m['values']),
    rest: m['rest'] == null ? null : _int(m['rest'], _endsAtMin, _endsAtMax),
    paused: _boolOrNull(m['paused']),
    saveToHealth: _boolOrNull(m['saveToHealth']),
    at: m['at'] == null ? null : _int(m['at'], _endsAtMin, _endsAtMax),
    base: _base(m['base']),
  );
  // Each op carries exactly its own fields; the others are null. Only `select` and `draft` have no seq.
  if ((c.seq == null) != (op == WatchLinkOp.select || op == WatchLinkOp.draft)) {
    throw const _Fail(WatchParseError.value);
  }
  final has = (
    c.setKey != null,
    c.values != null,
    c.rest != null,
    c.paused != null,
    c.saveToHealth != null,
    c.at != null,
    c.base != null,
  );
  final ok = switch (op) {
    WatchLinkOp.log => has == (true, true, false, false, false, true, false),
    WatchLinkOp.skipRest ||
    WatchLinkOp.addRest => has == (false, false, true, false, false, false, false),
    WatchLinkOp.select => has == (true, false, false, false, false, false, false),
    WatchLinkOp.draft => has == (true, true, false, false, false, false, true),
    WatchLinkOp.pause => has == (false, false, false, true, false, false, false),
    // Together's end carries the tap's time; the Watch-led one (`saveToHealth`) only the watch receives.
    WatchLinkOp.end => has == (false, false, false, false, false, true, false),
  };
  if (!ok) {
    throw const _Fail(WatchParseError.value);
  }
  return c;
}

WatchLinkIdle _idle(Map<String, Object?> raw) {
  final m = _object(raw, const {'v', 'kind', 'unsent'});
  _version(m);
  return WatchLinkIdle(unsent: _int(m['unsent'], 0, 100000));
}

WatchLinkMessage _bare(Map<String, Object?> raw, WatchLinkMessage m) {
  _version(_object(raw, const {'v', 'kind'}));
  return m;
}
