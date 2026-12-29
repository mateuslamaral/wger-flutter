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

// Freya (lamaral fork) — health runbooks/freya-phone-watch-interaction-REVIEW.md §4.2 "No duplicate sets" (rank 6):
// in Together mode the phone is the only writer. A watch log is a command; gym mode applies the phone's own taps and
// the watch's commands through one queue, in `seq` order; the same set key twice stays one row. The importer and
// W-F3 are not involved. Gym mode wires this in step 3 (rank 9); nothing calls it yet.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';

final _logger = Logger('FreyaWatchLink');

/// Commands held while a gap before them is open; beyond this the oldest wait for the queued copy instead.
const int watchHeldCommandsMax = 200;

/// The plan of one set, as gym mode knew it when the Together session started.
@immutable
class WatchSetPlan {
  const WatchSetPlan({
    required this.slotEntryId,
    required this.exerciseId,
    required this.routineId,
    required this.iteration,
    required this.repetitionsUnitId,
    required this.weightUnitId,
    this.repetitionsTarget,
    this.weightTarget,
    this.rirTarget,
  });

  factory WatchSetPlan.fromJson(Map<String, Object?> j) => WatchSetPlan(
    slotEntryId: j['slotEntryId']! as int,
    exerciseId: j['exerciseId']! as int,
    routineId: j['routineId'] as int?,
    iteration: j['iteration'] as int?,
    repetitionsUnitId: j['repetitionsUnitId']! as int,
    weightUnitId: j['weightUnitId']! as int,
    repetitionsTarget: j['repetitionsTarget'] as num?,
    weightTarget: j['weightTarget'] as num?,
    rirTarget: j['rirTarget'] as num?,
  );

  final int slotEntryId;
  final int exerciseId;
  final int? routineId;
  final int? iteration;
  final int repetitionsUnitId;
  final int weightUnitId;
  final num? repetitionsTarget;
  final num? weightTarget;
  final num? rirTarget;

  Map<String, Object?> toJson() => {
    'slotEntryId': slotEntryId,
    'exerciseId': exerciseId,
    'routineId': routineId,
    'iteration': iteration,
    'repetitionsUnitId': repetitionsUnitId,
    'weightUnitId': weightUnitId,
    'repetitionsTarget': repetitionsTarget,
    'weightTarget': weightTarget,
    'rirTarget': rirTarget,
  };

  /// A new phone row for this set (Drift mints its id).
  Log toLog({
    required String? sessionId,
    required WatchLinkValues values,
    required DateTime date,
  }) => Log(
    exerciseId: exerciseId,
    slotEntryId: slotEntryId,
    routineId: routineId,
    iteration: iteration,
    sessionId: sessionId,
    repetitions: values.reps,
    repetitionsTarget: repetitionsTarget,
    repetitionsUnitId: repetitionsUnitId,
    weight: values.weight,
    weightTarget: weightTarget,
    weightUnitId: weightUnitId,
    rir: values.rir,
    rirTarget: rirTarget,
    date: date,
  );

  @override
  bool operator ==(Object other) =>
      other is WatchSetPlan && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// One Together session: its link id (the phone's `WorkoutSession` id), the account and the plan by set key.
@immutable
class WatchLinkSession {
  const WatchLinkSession({required this.sessionId, required this.owner, required this.sets});

  final String sessionId;
  final String owner;
  final Map<String, WatchSetPlan> sets;
}

/// Gym mode's side of the watch's commands (wired in step 3, with the stored rest of rank 9).
abstract interface class WatchLinkGym {
  /// The current rest's end in whole ms, null when none runs.
  int? get restEndsAt;

  void skipRest();

  void addRest();

  void select(String setKey);

  void setPaused(bool paused);
}

/// `seq` order for one session: n only after n−1, later ones held until the gap fills, anything at or below the last
/// applied ignored. Pure.
class WatchCommandSequencer {
  WatchCommandSequencer(this.sessionId, {int lastApplied = 0}) : _last = lastApplied;

  final String sessionId;
  int _last;
  final _held = <int, WatchLinkCommand>{};

  int get lastApplied => _last;

  int get held => _held.length;

  /// The commands now ready to apply, in order (empty for a replay, a held one or another session's).
  List<WatchLinkCommand> accept(WatchLinkCommand c) {
    if (c.sessionId != sessionId || c.seq <= _last) {
      return const [];
    }
    if (c.seq != _last + 1) {
      if (_held.length < watchHeldCommandsMax || _held.containsKey(c.seq)) {
        _held.putIfAbsent(c.seq, () => c);
      }
      return const [];
    }
    final ready = [c];
    _last = c.seq;
    for (var next = _held.remove(_last + 1); next != null; next = _held.remove(_last + 1)) {
      ready.add(next);
      _last = next.seq;
    }
    return ready;
  }
}

/// The same set key in one session is one phone row: the first log creates it, a later one (from either device)
/// updates its values, in apply order. No clocks are compared.
class WatchSetBook {
  WatchSetBook._(this._repo, this._ledger, this._session, this._serial);

  final WorkoutLogRepository _repo;
  final WatchLedger _ledger;
  final WatchLinkSession _session;
  final _Serial _serial;

  /// Gym mode's own tap goes through here too (step 3), on the same queue as the watch's commands. Null when the
  /// plan has no such set.
  Future<Log?> log(String setKey, WatchLinkValues values, DateTime now) =>
      _serial.run(() => _log(setKey, values, now));

  Future<Log?> _log(String setKey, WatchLinkValues values, DateTime now) async {
    final plan = _session.sets[setKey];
    if (plan == null) {
      return null;
    }
    final id = await _ledger.linkRow(_session.sessionId, setKey);
    final existing = id == null ? null : (await _repo.getLogsByIds([id])).firstOrNull;
    if (existing != null) {
      existing
        ..repetitions = values.reps
        ..weight = values.weight
        ..rir = values.rir;
      await _repo.updateLocalDrift(existing);
      return existing;
    }
    final log = plan.toLog(sessionId: _session.sessionId, values: values, date: now);
    await _repo.addLocalDrift(log);
    await _ledger.setLinkRow(_session.sessionId, setKey, log.id!, now);
    return log;
  }
}

enum WatchCommandOutcome {
  applied,

  /// At or below the last applied seq (the queued copy, or a retry): nothing done.
  replay,

  /// Waiting for an earlier seq.
  held,

  /// `skipRest`/`addRest` for a rest that is no longer the current one: dropped.
  staleRest,

  /// A `log` for a set key the plan doesn't have: dropped.
  unknownSet,
}

/// The phone's side of one Together session. The last applied seq is saved in the ledger after each command.
class WatchCommandHandler {
  WatchCommandHandler._(
    this.session,
    this._gym,
    this._ledger,
    this._sequencer,
    this.book,
    this._serial,
    this._now,
  );

  static Future<WatchCommandHandler> open({
    required WatchLinkSession session,
    required WatchLinkGym gym,
    required WorkoutLogRepository repo,
    required WatchLedger ledger,
    required WatchPaths paths,
    DateTime Function()? now,
  }) async {
    await writeWatchLinkPlan(paths, session);
    final last = await ledger.linkSeq(session.sessionId) ?? 0;
    final serial = _Serial();
    return WatchCommandHandler._(
      session,
      gym,
      ledger,
      WatchCommandSequencer(session.sessionId, lastApplied: last),
      WatchSetBook._(repo, ledger, session, serial),
      serial,
      now ?? DateTime.now,
    );
  }

  final WatchLinkSession session;
  final WatchLinkGym _gym;
  final WatchLedger _ledger;
  final WatchCommandSequencer _sequencer;
  final WatchSetBook book;
  final _Serial _serial;
  final DateTime Function() _now;

  /// `lastSeq` for the `live` reply.
  int get lastSeq => _sequencer.lastApplied;

  /// What happened to each command this one released (empty for another session's command).
  Future<List<(int, WatchCommandOutcome)>> handle(WatchLinkCommand c) => _serial.run(() async {
    if (c.sessionId != session.sessionId) {
      return const <(int, WatchCommandOutcome)>[];
    }
    final before = _sequencer.lastApplied;
    final ready = _sequencer.accept(c);
    if (ready.isEmpty) {
      return [(c.seq, c.seq <= before ? WatchCommandOutcome.replay : WatchCommandOutcome.held)];
    }
    final out = <(int, WatchCommandOutcome)>[];
    for (final r in ready) {
      out.add((r.seq, await _apply(r)));
    }
    await _ledger.setLinkSeq(session.sessionId, _sequencer.lastApplied, _now());
    return out;
  });

  Future<WatchCommandOutcome> _apply(WatchLinkCommand c) async {
    switch (c.op) {
      case WatchLinkOp.log:
        final log = await book._log(c.setKey!, c.values!, _now());
        return log == null ? WatchCommandOutcome.unknownSet : WatchCommandOutcome.applied;
      case WatchLinkOp.skipRest || WatchLinkOp.addRest:
        if (_gym.restEndsAt != c.rest) {
          return WatchCommandOutcome.staleRest;
        }
        c.op == WatchLinkOp.skipRest ? _gym.skipRest() : _gym.addRest();
        return WatchCommandOutcome.applied;
      case WatchLinkOp.select:
        _gym.select(c.setKey!);
        return WatchCommandOutcome.applied;
      case WatchLinkOp.pause:
        _gym.setPaused(c.paused!);
        return WatchCommandOutcome.applied;
      case WatchLinkOp.end:
        // The phone's parser never yields a Watch-led end.
        return WatchCommandOutcome.unknownSet;
    }
  }
}

/// A command for a session no handler runs (the phone finished it, or never knew it). A `log` above that session's
/// last applied seq waits in Revisar (its values in a file under `commands/`, the ledger keeps ids only); anything
/// else means nothing any more and is dropped. Returns whether it was held.
Future<bool> holdLateWatchCommand({
  required WatchLedger ledger,
  required WatchPaths paths,
  required String owner,
  required WatchLinkCommand command,
  required DateTime now,
}) async {
  if (command.op != WatchLinkOp.log) {
    return false;
  }
  final last = await ledger.linkSeq(command.sessionId) ?? 0;
  if (command.seq <= last || await ledger.isHeld(command.sessionId, command.seq)) {
    return false;
  }
  final plan = (await readWatchLinkPlan(paths, command.sessionId))?.sets[command.setKey];
  final name = 'cmd-${command.sessionId}-${command.seq}.json';
  await _writeAtomic(
    File(p.join(paths.commands.path, name)),
    jsonEncode({'command': command.toJson(), 'plan': plan?.toJson()}),
  );
  final held = await ledger.holdCommand(
    WatchHeldCommand(
      sessionId: command.sessionId,
      seq: command.seq,
      owner: owner,
      payload: name,
      firstSeen: now,
    ),
  );
  _logger.info('watch link: late command ${command.seq} held for review');
  return held;
}

/// A held late command as Revisar shows it; null when its payload is gone or unreadable.
Future<({WatchLinkCommand command, WatchSetPlan? plan})?> readHeldWatchCommand(
  WatchPaths paths,
  WatchHeldCommand h,
) async {
  final f = File(p.join(paths.commands.path, h.payload));
  if (!f.existsSync()) {
    return null;
  }
  try {
    final j = jsonDecode(await f.readAsString()) as Map<String, Object?>;
    final c = parseWatchLink(jsonEncode(j['command'])).message;
    final plan = j['plan'];
    if (c is! WatchLinkCommand) {
      return null;
    }
    return (
      command: c,
      plan: plan == null ? null : WatchSetPlan.fromJson(plan as Map<String, Object?>),
    );
  } on Object catch (e) {
    _logger.warning('watch link: unreadable held command (${e.runtimeType})');
    return null;
  }
}

/// Revisar `Manter` / `Descartar` done (or the logout): the held row and its payload go.
Future<void> dropHeldWatchCommand(WatchLedger ledger, WatchPaths paths, WatchHeldCommand h) async {
  final f = File(p.join(paths.commands.path, h.payload));
  if (f.existsSync()) {
    await f.delete();
  }
  await ledger.dropHeldCommand(h.sessionId, h.seq);
}

/// The watch's queued Together commands (`cmd_inbox/`), oldest first: each one that parses goes to [route] (gym
/// mode's handler, or [holdLateWatchCommand]); every file is deleted once handled or unreadable. Returns how many
/// were routed. Wired in step 3.
Future<int> drainQueuedWatchCommands(
  WatchPaths paths,
  Future<void> Function(WatchLinkCommand c) route,
) async {
  var n = 0;
  for (final f in await watchEventFiles(paths.cmdInbox)) {
    String? text;
    try {
      text = await f.readAsString();
    } on FileSystemException {
      text = null;
    }
    final c = text == null ? null : parseWatchLink(text).message;
    if (c is WatchLinkCommand) {
      await route(c);
      n++;
    } else {
      _logger.warning('watch link: unreadable queued command dropped');
    }
    if (f.existsSync()) {
      await f.delete();
    }
  }
  return n;
}

/// The confirmed logout of [owner] (W-D11): its held commands and its link plans go, and every queued command not
/// yet handled (commands carry no owner; only the signed-in account's watch sends them). Returns how many held sets.
Future<int> wipeWatchLinkFor(WatchLedger ledger, WatchPaths paths, String owner) async {
  final held = await ledger.heldCommands(owner);
  for (final h in held) {
    await dropHeldWatchCommand(ledger, paths, h);
  }
  for (final f in await watchEventFiles(paths.cmdInbox)) {
    await f.delete();
  }
  for (final f in await _planFiles(paths)) {
    final s = await readWatchLinkPlan(paths, p.basename(f.path).replaceAll('.plan.json', ''));
    if (s == null || s.owner == owner) {
      await f.delete();
    }
  }
  return held.length;
}

/// Plans are only needed for late commands; after this they go (a late log then waits in Revisar without a plan).
const Duration watchLinkPlanRetention = Duration(days: 30);

Future<void> pruneWatchLinkPlans(WatchPaths paths, DateTime now) async {
  for (final f in await _planFiles(paths)) {
    if (now.difference(f.lastModifiedSync()) > watchLinkPlanRetention) {
      await f.delete();
    }
  }
}

Future<List<File>> _planFiles(WatchPaths paths) async {
  if (!paths.commands.existsSync()) {
    return const [];
  }
  return [
    await for (final e in paths.commands.list(followLinks: false))
      if (e is File && e.path.endsWith('.plan.json')) e,
  ];
}

File _planFile(WatchPaths paths, String sessionId) =>
    File(p.join(paths.commands.path, '$sessionId.plan.json'));

/// Saved when a Together session starts, so a late command can still be kept after gym mode closed.
Future<void> writeWatchLinkPlan(WatchPaths paths, WatchLinkSession s) async {
  await paths.commands.create(recursive: true);
  await _writeAtomic(
    _planFile(paths, s.sessionId),
    jsonEncode({
      'sessionId': s.sessionId,
      'owner': s.owner,
      'sets': {for (final e in s.sets.entries) e.key: e.value.toJson()},
    }),
  );
}

Future<WatchLinkSession?> readWatchLinkPlan(WatchPaths paths, String sessionId) async {
  final f = _planFile(paths, sessionId);
  if (!f.existsSync()) {
    return null;
  }
  try {
    final j = jsonDecode(await f.readAsString()) as Map<String, Object?>;
    return WatchLinkSession(
      sessionId: j['sessionId']! as String,
      owner: j['owner']! as String,
      sets: {
        for (final e in (j['sets']! as Map<String, Object?>).entries)
          e.key: WatchSetPlan.fromJson(e.value! as Map<String, Object?>),
      },
    );
  } on Object catch (e) {
    _logger.warning('watch link: unreadable plan (${e.runtimeType})');
    return null;
  }
}

Future<void> _writeAtomic(File f, String content) async {
  final tmp = File(p.join(f.parent.path, '.${p.basename(f.path)}.tmp'));
  await tmp.writeAsString(content, flush: true);
  await tmp.rename(f.path);
}

/// Runs one task at a time, in call order: the phone's taps and the watch's commands share one queue.
class _Serial {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}
