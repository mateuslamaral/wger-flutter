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

// Freya (lamaral fork) — protocol v2, the live link (tool/lamaral/watch/PROTOCOL.md §8). The phone parses exactly the
// kinds it receives and encodes the ones it sends; the watch's host test (test/lamaral/watch/swift/link_test.swift)
// reads the same fixtures the other way round.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/protocol.dart';

const _sid = '0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f';

String _fixture(String name) => File('test/lamaral/watch/fixtures/$name.json').readAsStringSync();

Object? _json(String name) => jsonDecode(_fixture(name));

/// Mutates a fixture's JSON and returns the parse result.
WatchLinkParseResult _mutated(String name, void Function(Map<String, dynamic> m) mutate) {
  final m = jsonDecode(_fixture(name)) as Map<String, dynamic>;
  mutate(m);
  return parseWatchLink(jsonEncode(m));
}

T _ok<T extends WatchLinkMessage>(String name) {
  final r = parseWatchLink(_fixture(name));
  expect(r.error, isNull, reason: name);
  return r.message! as T;
}

void main() {
  test(
    'number forms: ids, seq and times are whole JSON integers on both sides (fixtures/link_number_forms.json)',
    () {
      final cases = (_json('link_number_forms')! as List).cast<Map<String, Object?>>();
      expect(cases, hasLength(16));
      for (final c in cases) {
        final src = _fixture(c['fixture']! as String);
        final from = c['from']! as String;
        expect(src, contains(from));
        final r = parseWatchLink(src.replaceAll(from, c['to']! as String));
        expect(r.message != null, c['accept'], reason: c['to']! as String);
      }
    },
  );

  group('the phone parses the kinds it receives', () {
    test('live from the watch, with every field', () {
      final l = _ok<WatchLinkLive>('link_live_active');
      expect(l.owner, '7@3f2a9c1e');
      expect(l.sessionId, _sid);
      expect((l.routineId, l.dayId, l.iteration), (3, 11, 2));
      expect(l.setKey, '102:2');
      expect(l.draft, const WatchLinkValues(reps: 10, weight: 62.5, rir: 2));
      expect(l.canLog, isTrue);
      expect(l.rest, const WatchLinkRest(endsAt: 1797509250123, total: 90));
      expect(l.paused, isFalse);
      expect(l.phase, WatchLinkPhase.active);
      expect(l.done, ['101:1', '102:1']);
      expect(l.lastSeq, 4);
    });

    test('live of an ended workout', () {
      final l = _ok<WatchLinkLive>('link_live_ended');
      expect(l.phase, WatchLinkPhase.ended);
      expect(l.setKey, isNull);
      expect(l.draft, isNull);
      expect(l.rest, isNull);
      expect(l.canLog, isFalse);
    });

    test('idle and status', () {
      expect(_ok<WatchLinkMessage>('link_idle'), isA<WatchLinkIdle>());
      expect(_ok<WatchLinkMessage>('link_status'), isA<WatchLinkStatus>());
    });

    test('the Together commands', () {
      final log = _ok<WatchLinkCommand>('link_cmd_log');
      expect((log.op, log.sessionId, log.seq, log.setKey), (WatchLinkOp.log, _sid, 5, '102:2'));
      expect(log.values, const WatchLinkValues(reps: 10, weight: 62.5, rir: null));
      expect((log.rest, log.paused, log.saveToHealth), (null, null, null));
      expect(_ok<WatchLinkCommand>('link_cmd_skip_rest').rest, 1797509250123);
      expect(_ok<WatchLinkCommand>('link_cmd_add_rest').op, WatchLinkOp.addRest);
      expect(_ok<WatchLinkCommand>('link_cmd_select').setKey, '103:1');
      expect(_ok<WatchLinkCommand>('link_cmd_pause').paused, isTrue);
    });
  });

  test('the phone rejects the kinds it never receives: end, and the Watch-led end command', () {
    expect(parseWatchLink(_fixture('link_end')).error, WatchParseError.kind);
    expect(parseWatchLink(_fixture('link_cmd_end')).error, WatchParseError.value);
  });

  test("the watch's end (Together): parsed, and encoded equal to its fixture", () {
    final end = _ok<WatchLinkCommand>('link_cmd_end_watch');
    expect((end.op, end.owner, end.sessionId, end.seq), (WatchLinkOp.end, '7@3f2a9c1e', _sid, 11));
    expect(end.loggedAt, DateTime.fromMillisecondsSinceEpoch(1797510000000, isUtc: true));
    expect(
      (end.setKey, end.values, end.rest, end.paused, end.saveToHealth),
      (null, null, null, null, null),
    );
    const built = WatchLinkCommand.watchEnd(
      owner: '7@3f2a9c1e',
      sessionId: _sid,
      seq: 11,
      at: 1797510000000,
    );
    expect(jsonDecode(encodeWatchLink(built)), _json('link_cmd_end_watch'));
    expect(jsonDecode(encodeWatchLink(end)), _json('link_cmd_end_watch'), reason: 'round trip');
  });

  test('the phone encodes what it sends equal to the shared fixtures', () {
    const live = WatchLinkLive(
      owner: '7@3f2a9c1e',
      sessionId: _sid,
      routineId: 3,
      dayId: 11,
      iteration: 2,
      setKey: '102:2',
      draft: WatchLinkValues(reps: 10, weight: 62.5, rir: 2),
      canLog: true,
      rest: WatchLinkRest(endsAt: 1797509250123, total: 90),
      paused: false,
      phase: WatchLinkPhase.active,
      done: ['101:1', '102:1'],
      lastSeq: 4,
      unsent: 0,
      workoutStart: 1797508800000,
      sentAt: 1797509160000,
      exercise: 'Supino reto',
    );
    const ended = WatchLinkLive(
      owner: '7@3f2a9c1e',
      sessionId: _sid,
      routineId: 3,
      dayId: 11,
      iteration: 2,
      setKey: null,
      draft: null,
      canLog: false,
      rest: null,
      paused: false,
      phase: WatchLinkPhase.ended,
      done: ['101:1', '102:1', '102:2'],
      lastSeq: 5,
      unsent: 0,
      workoutStart: 1797508800000,
      sentAt: 1797509160000,
      exercise: null,
    );
    final sent = <String, WatchLinkMessage>{
      'link_live_active': live,
      'link_live_ended': ended,
      'link_status': const WatchLinkStatus(),
      'link_cmd_log': const WatchLinkCommand.log(
        owner: '7@3f2a9c1e',
        at: 1797509190000,
        sessionId: _sid,
        seq: 5,
        setKey: '102:2',
        values: WatchLinkValues(reps: 10, weight: 62.5, rir: null),
      ),
      'link_cmd_skip_rest': const WatchLinkCommand.skipRest(
        owner: '7@3f2a9c1e',
        sessionId: _sid,
        seq: 6,
        rest: 1797509250123,
      ),
      'link_cmd_add_rest': const WatchLinkCommand.addRest(
        owner: '7@3f2a9c1e',
        sessionId: _sid,
        seq: 7,
        rest: 1797509250123,
      ),
      'link_cmd_pause': const WatchLinkCommand.pause(
        owner: '7@3f2a9c1e',
        sessionId: _sid,
        seq: 9,
        paused: true,
      ),
      'link_cmd_end': const WatchLinkCommand.end(
        owner: '7@3f2a9c1e',
        sessionId: _sid,
        seq: 10,
        saveToHealth: true,
      ),
      'link_end': WatchLinkEnd(
        sessionId: _sid,
        save: true,
        endedAt: DateTime.utc(2026, 12, 17, 12, 48),
      ),
    };
    for (final MapEntry(key: name, value: m) in sent.entries) {
      expect(jsonDecode(encodeWatchLink(m)), _json(name), reason: name);
    }
  });

  group('strict parse (W-F2: exact keys and types at every level)', () {
    final rejected = <String, (String, void Function(Map<String, dynamic>))>{
      'extra key': ('link_live_active', (m) => m['extra'] = 1),
      'missing key': ('link_live_active', (m) => m.remove('lastSeq')),
      'missing optional key (null must be sent)': ('link_live_active', (m) => m.remove('draft')),
      'extra nested key': ('link_live_active', (m) => (m['draft'] as Map)['sets'] = 1),
      'endsAt not whole ms': ('link_live_active', (m) => (m['rest'] as Map)['endsAt'] = 1.5),
      'endsAt string': ('link_live_active', (m) => (m['rest'] as Map)['endsAt'] = '1797509250123'),
      'rest over 1 h': ('link_live_active', (m) => (m['rest'] as Map)['total'] = 4000),
      'v1': ('link_live_active', (m) => m['v'] = 1),
      'a v1 kind': ('link_live_active', (m) => m['kind'] = 'copy'),
      'unknown phase': ('link_live_active', (m) => m['phase'] = 'paused'),
      'phone page key': ('link_live_active', (m) => m['setKey'] = 'log:102:2'),
      'duplicate done': ('link_live_active', (m) => m['done'] = ['101:1', '101:1']),
      'negative lastSeq': ('link_live_active', (m) => m['lastSeq'] = -1),
      'canLog not a bool': ('link_live_active', (m) => m['canLog'] = 1),
      'bad owner': ('link_live_active', (m) => m['owner'] = 'ana'),
      'bad sessionId': ('link_live_active', (m) => m['sessionId'] = 'not-a-uuid'),
      'negative reps': ('link_live_active', (m) => (m['draft'] as Map)['reps'] = -1),
      'seq 0': ('link_cmd_log', (m) => m['seq'] = 0),
      'unknown op': ('link_cmd_log', (m) => m['op'] = 'delete'),
      'log without values': ('link_cmd_log', (m) => m['values'] = null),
      'log without setKey': ('link_cmd_log', (m) => m['setKey'] = null),
      'log with a rest': ('link_cmd_log', (m) => m['rest'] = 1797509250123),
      'skipRest without its rest': ('link_cmd_skip_rest', (m) => m['rest'] = null),
      'skipRest with a setKey': ('link_cmd_skip_rest', (m) => m['setKey'] = '102:2'),
      'pause without its target': ('link_cmd_pause', (m) => m['paused'] = null),
      'select with values': (
        'link_cmd_select',
        (m) => m['values'] = {'reps': 1, 'weight': null, 'rir': null},
      ),
      'status with a key': ('link_status', (m) => m['sessionId'] = _sid),
      'idle with a key': ('link_idle', (m) => m['owner'] = '7@3f2a9c1e'),
      'log without its time': ('link_cmd_log', (m) => m['at'] = null),
      'log with a time out of range': ('link_cmd_log', (m) => m['at'] = 1000),
      'pause with a time': ('link_cmd_pause', (m) => m['at'] = 1797509190000),
      'cmd without the at key': ('link_cmd_pause', (m) => m.remove('at')),
      'live without unsent': ('link_live_active', (m) => m.remove('unsent')),
      'live with a negative unsent': ('link_live_active', (m) => m['unsent'] = -1),
      'idle without unsent': ('link_idle', (m) => m.remove('unsent')),
      'watch end without its time': ('link_cmd_end_watch', (m) => m['at'] = null),
      'watch end without a seq': ('link_cmd_end_watch', (m) => m['seq'] = null),
      'watch end with the Health choice': ('link_cmd_end_watch', (m) => m['saveToHealth'] = true),
      'watch end with a setKey': ('link_cmd_end_watch', (m) => m['setKey'] = '102:2'),
    };
    for (final MapEntry(key: name, value: (fixture, mutate)) in rejected.entries) {
      test(name, () => expect(_mutated(fixture, mutate).error, isNotNull));
    }

    test('a newer version is reported as such, so it can wait for an update', () {
      expect(_mutated('link_live_active', (m) => m['v'] = 3).error, WatchParseError.version);
      // also when the newer version changed the keys
      expect(
        _mutated('link_live_active', (m) {
          m['v'] = 3;
          m['newField'] = 1;
        }).error,
        WatchParseError.version,
      );
    });

    test('not JSON, not an object, and the 16 KiB cap', () {
      expect(parseWatchLink('not json').error, WatchParseError.json);
      expect(parseWatchLink('[1]').error, WatchParseError.shape);
      final s = _fixture('link_status').trim();
      final atCap = s + ' ' * (watchLinkMaxBytes - utf8.encode(s).length);
      expect(parseWatchLink(atCap).error, isNull);
      expect(parseWatchLink('$atCap ').error, WatchParseError.value);
    });
  });

  test("the phone's gym-mode page key becomes the watch's set key", () {
    expect(watchLinkSetKey('log:102:2'), '102:2');
    expect(watchLinkSetKey('102:2'), isNull);
    expect(watchLinkSetKey('timer:102:2'), isNull);
    expect(watchLinkSetKey('log:abc:2'), isNull);
  });

  test('rest rule: the shared cases (fixtures/rest_rule.json)', () {
    final cases = ((_json('rest_rule')! as Map)['cases'] as List).cast<Map<String, dynamic>>();
    expect(cases, hasLength(8));
    for (final c in cases) {
      expect(
        watchRestRule(
          planned: c['planned'] as int?,
          defaultSeconds: c['defaultSeconds'] as int?,
          insideSupersetRound: c['insideSupersetRound'] as bool,
        ),
        c['rest'],
        reason: c['name'] as String,
      );
    }
  });
}
