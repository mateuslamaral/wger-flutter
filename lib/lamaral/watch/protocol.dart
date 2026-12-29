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

// Freya (lamaral fork) — tool/lamaral/watch/PROTOCOL.md v1; health runbooks/freya-watch-SECURITY-REVIEW.md W-F2

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

// Pure: no Flutter widgets, no I/O. Every object on the wire is strict (exact keys, finite numbers, bounded strings).

const int watchProtocolVersion = 1;

/// PROTOCOL §1: the encoded copy must stay ≤ 64 KiB, else only today's day is kept.
const int watchCopyMaxBytes = 64 * 1024;

/// PROTOCOL §5: `ownerName` ≤ 64 chars, names ≤ 120.
const int watchOwnerNameMax = 64;
const int watchNameMax = 120;

final RegExp _uuidV7 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final RegExp _iso = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$');
final RegExp _owner = RegExp(r'^\d{1,12}@[0-9a-f]{8}$');
final RegExp _pageKey = RegExp(r'^(\d{1,10}):(\d{1,4})$');

bool isWatchUuid(String s) => _uuidV7.hasMatch(s);

String _two(int n) => n.toString().padLeft(2, '0');

/// ISO 8601 UTC with milliseconds and `Z` (PROTOCOL common rules): `2026-12-17T14:02:05.123Z`.
String watchIso(DateTime d) {
  final u = d.toUtc();
  return '${u.year.toString().padLeft(4, '0')}-${_two(u.month)}-${_two(u.day)}T${_two(u.hour)}:'
      '${_two(u.minute)}:${_two(u.second)}.${u.millisecond.toString().padLeft(3, '0')}Z';
}

/// "YYYY-MM-DD".
String watchYmd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';

/// `"<wgerUserId>@<first 8 hex of sha256(serverUrl without trailing slash)>"` (PROTOCOL common rules).
/// Null when there is no user id.
String? watchOwnerTag(String? serverUrl, String? userId) {
  if (userId == null || userId.isEmpty || !RegExp(r'^\d{1,12}$').hasMatch(userId)) {
    return null;
  }
  var url = serverUrl ?? '';
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  return '$userId@${_sha256Hex(utf8.encode(url)).substring(0, 8)}';
}

/// Bounds a display string for the copy ("…" when cut).
String watchCap(String s, int max) =>
    s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}…';

// --- events (watch → phone, PROTOCOL §4) --------------------------------------------------------------------------

enum WatchEventKind {
  sessionOpen('session_open'),
  logUpsert('log_upsert'),
  sessionClose('session_close');

  const WatchEventKind(this.wire);

  final String wire;

  static WatchEventKind? fromWire(Object? s) =>
      WatchEventKind.values.where((k) => k.wire == s).firstOrNull;
}

@immutable
class WatchSessionRec {
  const WatchSessionRec({
    required this.id,
    required this.routineId,
    required this.dayId,
    required this.iteration,
    required this.start,
    required this.end,
    required this.impression,
    required this.rev,
  });

  final String id;
  final int routineId;
  final int dayId;
  final int iteration;
  final DateTime start;
  final DateTime? end;

  /// Upstream WorkoutImpression wire value ("1" | "2" | "3") or null.
  final String? impression;
  final int rev;
}

@immutable
class WatchLogRec {
  const WatchLogRec({
    required this.id,
    required this.sessionId,
    required this.pageKey,
    required this.slotEntryId,
    required this.exerciseId,
    required this.routineId,
    required this.iteration,
    required this.repetitions,
    required this.repetitionsTarget,
    required this.repetitionsUnitId,
    required this.weight,
    required this.weightTarget,
    required this.weightUnitId,
    required this.rir,
    required this.rirTarget,
    required this.date,
    required this.rev,
  });

  final String id;
  final String sessionId;
  final String pageKey;
  final int slotEntryId;
  final int exerciseId;
  final int routineId;
  final int iteration;
  final num? repetitions;
  final num? repetitionsTarget;
  final int repetitionsUnitId;
  final num? weight;
  final num? weightTarget;
  final int weightUnitId;
  final num? rir;
  final num? rirTarget;
  final DateTime date;
  final int rev;
}

@immutable
class WatchEvent {
  const WatchEvent({
    required this.kind,
    required this.owner,
    required this.id,
    required this.sentAt,
    required this.session,
    required this.log,
  });

  final WatchEventKind kind;
  final String owner;

  /// The subject: the session id (open/close) or the log id (log_upsert).
  final String id;
  final DateTime sentAt;
  final WatchSessionRec session;
  final WatchLogRec? log;

  /// The rev of the event's subject.
  int get rev => log?.rev ?? session.rev;
}

/// Fixed parse failure codes (W-F9: never a payload fragment).
enum WatchParseError { json, shape, keys, type, value, kind, version }

/// The result of [parseWatchEvent]: exactly one of [event] / [error] is set.
@immutable
class WatchParseResult {
  const WatchParseResult.ok(WatchEvent this.event) : error = null;

  const WatchParseResult.fail(WatchParseError this.error) : event = null;

  final WatchEvent? event;
  final WatchParseError? error;
}

class _Fail implements Exception {
  const _Fail(this.code);

  final WatchParseError code;
}

const _eventKeys = {'v', 'kind', 'owner', 'id', 'sentAt', 'session', 'log'};
const _sessionKeys = {'id', 'routineId', 'dayId', 'iteration', 'start', 'end', 'impression', 'rev'};
const _logKeys = {
  'id',
  'sessionId',
  'pageKey',
  'slotEntryId',
  'exerciseId',
  'routineId',
  'iteration',
  'repetitions',
  'repetitionsTarget',
  'repetitionsUnitId',
  'weight',
  'weightTarget',
  'weightUnitId',
  'rir',
  'rirTarget',
  'date',
  'rev',
};

Map<String, Object?> _object(Object? o, Set<String> keys) {
  if (o is! Map<String, Object?>) {
    throw const _Fail(WatchParseError.shape);
  }
  // Exactly the listed keys: optional ones are present with null (PROTOCOL common rules + W-F2).
  if (o.length != keys.length || !o.keys.every(keys.contains)) {
    throw const _Fail(WatchParseError.keys);
  }
  return o;
}

int _int(Object? v, {int min = 0, int max = 0x7fffffff}) {
  if (v is! int) {
    throw const _Fail(WatchParseError.type);
  }
  if (v < min || v > max) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

num? _numOrNull(Object? v) {
  if (v == null) {
    return null;
  }
  if (v is! num) {
    throw const _Fail(WatchParseError.type);
  }
  if (!v.isFinite) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

String _uuid(Object? v) {
  if (v is! String || !_uuidV7.hasMatch(v)) {
    throw const _Fail(WatchParseError.value);
  }
  return v;
}

DateTime _date(Object? v) {
  if (v is! String || !_iso.hasMatch(v)) {
    throw const _Fail(WatchParseError.value);
  }
  final d = DateTime.tryParse(v);
  if (d == null || !d.isUtc) {
    throw const _Fail(WatchParseError.value);
  }
  return d;
}

DateTime? _dateOrNull(Object? v) => v == null ? null : _date(v);

WatchSessionRec _session(Object? o) {
  final m = _object(o, _sessionKeys);
  final impression = m['impression'];
  if (impression != null && impression != '1' && impression != '2' && impression != '3') {
    throw const _Fail(WatchParseError.value);
  }
  return WatchSessionRec(
    id: _uuid(m['id']),
    routineId: _int(m['routineId'], min: 1),
    dayId: _int(m['dayId'], min: 1),
    iteration: _int(m['iteration'], min: 1, max: 10000),
    start: _date(m['start']),
    end: _dateOrNull(m['end']),
    impression: impression as String?,
    rev: _int(m['rev'], min: 1, max: 1000000),
  );
}

WatchLogRec _log(Object? o) {
  final m = _object(o, _logKeys);
  final key = m['pageKey'];
  if (key is! String || !_pageKey.hasMatch(key)) {
    throw const _Fail(WatchParseError.value);
  }
  final log = WatchLogRec(
    id: _uuid(m['id']),
    sessionId: _uuid(m['sessionId']),
    pageKey: key,
    slotEntryId: _int(m['slotEntryId'], min: 1),
    exerciseId: _int(m['exerciseId'], min: 1),
    routineId: _int(m['routineId'], min: 1),
    iteration: _int(m['iteration'], min: 1, max: 10000),
    repetitions: _numOrNull(m['repetitions']),
    repetitionsTarget: _numOrNull(m['repetitionsTarget']),
    repetitionsUnitId: _int(m['repetitionsUnitId'], min: 1),
    weight: _numOrNull(m['weight']),
    weightTarget: _numOrNull(m['weightTarget']),
    weightUnitId: _int(m['weightUnitId'], min: 1),
    rir: _numOrNull(m['rir']),
    rirTarget: _numOrNull(m['rirTarget']),
    date: _date(m['date']),
    rev: _int(m['rev'], min: 1, max: 1000000),
  );
  // The page key names the log's slot entry (`<slotEntryId>:<setNr>`).
  if (_pageKey.firstMatch(key)!.group(1) != '${log.slotEntryId}') {
    throw const _Fail(WatchParseError.value);
  }
  return log;
}

/// Strict parse of one inbox file (PROTOCOL §4 + §5, W-F2): exact keys at every level, UUID v7 ids, integers where
/// wger has integers, finite numbers, ISO UTC dates, the kind's own invariants. Never throws.
WatchParseResult parseWatchEvent(String text) {
  final Object? raw;
  try {
    raw = jsonDecode(text);
  } on FormatException {
    return const WatchParseResult.fail(WatchParseError.json);
  }
  // A newer watch app (higher `v`) may also change the keys: report it as `version` before the key check, so
  // the file waits for a Freya update instead of counting toward quarantine.
  if (raw is Map && raw['v'] is int && (raw['v'] as int) > watchProtocolVersion) {
    return const WatchParseResult.fail(WatchParseError.version);
  }
  try {
    final m = _object(raw, _eventKeys);
    if (m['v'] != watchProtocolVersion) {
      throw const _Fail(WatchParseError.version);
    }
    final kind = WatchEventKind.fromWire(m['kind']);
    if (kind == null) {
      throw const _Fail(WatchParseError.kind);
    }
    final owner = m['owner'];
    if (owner is! String || !_owner.hasMatch(owner)) {
      throw const _Fail(WatchParseError.value);
    }
    final id = _uuid(m['id']);
    final sentAt = _date(m['sentAt']);
    final session = _session(m['session']);
    final log = m['log'] == null ? null : _log(m['log']);
    switch (kind) {
      case WatchEventKind.sessionOpen:
        if (log != null || id != session.id || session.end != null) {
          throw const _Fail(WatchParseError.value);
        }
      case WatchEventKind.logUpsert:
        if (log == null ||
            id != log.id ||
            log.sessionId != session.id ||
            log.routineId != session.routineId) {
          throw const _Fail(WatchParseError.value);
        }
      case WatchEventKind.sessionClose:
        if (log != null || id != session.id || session.end == null) {
          throw const _Fail(WatchParseError.value);
        }
    }
    final end = session.end;
    if (end != null && end.isBefore(session.start)) {
      throw const _Fail(WatchParseError.value);
    }
    return WatchParseResult.ok(
      WatchEvent(kind: kind, owner: owner, id: id, sentAt: sentAt, session: session, log: log),
    );
  } on _Fail catch (f) {
    return WatchParseResult.fail(f.code);
  }
}

/// Only the owner of an event that passed [parseWatchEvent] (owner handling before the full checks).
String? watchEventOwner(String text) => parseWatchEvent(text).event?.owner;

/// The top-level `owner` of any JSON object file (also an unparseable or newer-version one), when it is a
/// well-formed owner tag; else null. Used only to scope deletions, never to import.
String? watchLooseOwner(String text) {
  try {
    final raw = jsonDecode(text);
    final o = raw is Map ? raw['owner'] : null;
    return o is String && _owner.hasMatch(o) ? o : null;
  } on FormatException {
    return null;
  }
}

// --- phone → watch (PROTOCOL §2, §3) ------------------------------------------------------------------------------

/// W-F4 scopes.
enum WatchWipeScope { routine, all }

/// [notOptedIn]: the phone is signed in but this account has not turned on `Usar o Apple Watch` (W-F5), so the
/// watch says how to turn it on instead of `Entre na Freya no iPhone` (device check, build 2026122802).
/// [unsent]: `Desligar relógio` only, and only to a watch that reported its queue ([parseWatchQueueReport]; an older
/// watch rejects the key): the unsent count the phone showed. The watch keeps a larger queue.
String encodeWatchWipe(WatchWipeScope scope, {bool notOptedIn = false, int? unsent}) => jsonEncode({
  'v': watchProtocolVersion,
  'kind': 'wipe',
  'scope': scope.name,
  if (notOptedIn) 'optIn': false,
  'unsent': ?unsent,
});

/// The watch's queue report (`{"v":1,"kind":"queue","count":n}`, its application context): how many events wait on
/// the watch for the server's confirmation, 0–100000. Null when absent or not exactly that shape.
int? parseWatchQueueReport(String? json) {
  if (json == null || json.length > 256) {
    return null;
  }
  try {
    final m = jsonDecode(json);
    if (m is! Map<String, Object?> ||
        m.length != 3 ||
        m['v'] is! int ||
        m['v'] != watchProtocolVersion ||
        m['kind'] != 'queue') {
      return null;
    }
    final c = m['count'];
    return c is int && c >= 0 && c <= 100000 ? c : null;
  } on FormatException {
    return null;
  }
}

@immutable
class WatchAck {
  const WatchAck(this.id, this.rev);

  final String id;
  final int rev;

  Map<String, Object?> toJson() => {'id': id, 'rev': rev};

  @override
  bool operator ==(Object other) => other is WatchAck && other.id == id && other.rev == rev;

  @override
  int get hashCode => Object.hash(id, rev);
}

String encodeWatchAck(List<WatchAck> acked, DateTime? lastAckAt, int review) => jsonEncode({
  'v': watchProtocolVersion,
  'kind': 'ack',
  'acked': [for (final a in acked) a.toJson()],
  'lastAckAt': lastAckAt == null ? null : watchIso(lastAckAt),
  'review': review,
});

// --- SHA-256 (owner tag only; `crypto` is not a direct dependency) -------------------------------------------------

const List<int> _k = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, //
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;

String _sha256Hex(List<int> message) {
  final h = [
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19, //
  ];
  final bitLen = message.length * 8;
  final padded = BytesBuilder()
    ..add(message)
    ..addByte(0x80);
  while ((padded.length % 64) != 56) {
    padded.addByte(0);
  }
  final len = ByteData(8)..setUint64(0, bitLen);
  padded.add(len.buffer.asUint8List());
  final bytes = ByteData.sublistView(padded.toBytes());
  final w = List<int>.filled(64, 0);
  for (var off = 0; off < bytes.lengthInBytes; off += 64) {
    for (var t = 0; t < 16; t++) {
      w[t] = bytes.getUint32(off + t * 4);
    }
    for (var t = 16; t < 64; t++) {
      final s0 = _rotr(w[t - 15], 7) ^ _rotr(w[t - 15], 18) ^ (w[t - 15] >> 3);
      final s1 = _rotr(w[t - 2], 17) ^ _rotr(w[t - 2], 19) ^ (w[t - 2] >> 10);
      w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & 0xffffffff;
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
    for (var t = 0; t < 64; t++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (hh + s1 + ch + _k[t] + w[t]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = (s0 + maj) & 0xffffffff;
      hh = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    h[0] = (h[0] + a) & 0xffffffff;
    h[1] = (h[1] + b) & 0xffffffff;
    h[2] = (h[2] + c) & 0xffffffff;
    h[3] = (h[3] + d) & 0xffffffff;
    h[4] = (h[4] + e) & 0xffffffff;
    h[5] = (h[5] + f) & 0xffffffff;
    h[6] = (h[6] + g) & 0xffffffff;
    h[7] = (h[7] + hh) & 0xffffffff;
  }
  return h.map((x) => x.toRadixString(16).padLeft(8, '0')).join();
}

@visibleForTesting
String debugSha256Hex(String s) => _sha256Hex(utf8.encode(s));
