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
// W-F3 are not involved. Gym mode drives it from lib/lamaral/watch/gym_link.dart (step 3b).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' as ps;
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
    this.dayId,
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
    dayId: j['dayId'] as int?,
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

  /// The routine day, for a session Revisar creates (a session without one stalls the routine's dates, wger#2460).
  final int? dayId;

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
    'dayId': dayId,
  };

  /// A new phone row for this set (Drift mints its id unless the caller sets one), in the unit [values] carry when
  /// they carry one (never converted), else the plan's.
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
    weightUnitId: values.weightUnit ?? weightUnitId,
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

/// Gym mode's side of the watch's commands (gym_link.dart, with the stored rest of rank 9).
abstract interface class WatchLinkGym {
  /// The current rest's end in whole ms, null when none runs.
  int? get restEndsAt;

  /// A watch `log` was written as [row] (new or updated): gym mode shows it as done, as after its own tap.
  void logged(String setKey, Log row);

  void skipRest();

  void addRest();

  void select(String setKey);

  void setPaused(bool paused);

  /// The date of the latest set logged in this workout (null: none).
  DateTime? lastLoggedAt();

  /// The watch ended the workout [sessionId]: gym mode closes as its end page's Salvar does, the workout session
  /// ending at [at].
  Future<void> endWorkout(String sessionId, DateTime at);
}

/// What [WatchCommandSequencer.admit] did with a command.
enum WatchSeqAdmit {
  /// At or below the last applied seq, or another session's: nothing to do.
  replay,

  /// Kept until it is the next one (or it is already kept).
  stored,

  /// Above the bound of kept commands: not kept.
  full,
}

/// `seq` order for one session: n only after n−1, later ones kept until the gap fills, anything at or below the last
/// applied ignored. The caller applies [next] and only then [commit]s it, so a failed apply loses nothing. Pure.
class WatchCommandSequencer {
  WatchCommandSequencer(this.sessionId, {int lastApplied = 0, Set<int> done = const {}})
    : _last = lastApplied,
      _done = {...done} {
    _passDone();
  }

  final String sessionId;
  int _last;
  final _held = <int, WatchLinkCommand>{};

  /// Seqs decided on in Revisar: never applied, and the sequence passes them as if they were.
  final Set<int> _done;

  void _passDone() {
    while (_done.contains(_last + 1)) {
      _last++;
    }
  }

  int get lastApplied => _last;

  /// Kept commands, the next one included until it is committed.
  int get held => _held.length;

  WatchSeqAdmit admit(WatchLinkCommand c) {
    final seq = c.seq;
    // A `select` has no seq: it is never part of the sequence.
    if (seq == null || c.sessionId != sessionId || seq <= _last || _done.contains(seq)) {
      return WatchSeqAdmit.replay;
    }
    if (_held.containsKey(seq)) {
      return WatchSeqAdmit.stored;
    }
    // The next one is always kept, so a full store can't block the sequence.
    if (_held.length >= watchHeldCommandsMax && seq != _last + 1) {
      return WatchSeqAdmit.full;
    }
    _held[seq] = c;
    return WatchSeqAdmit.stored;
  }

  /// The command to apply now, if it has arrived.
  WatchLinkCommand? get next => _held[_last + 1];

  /// [next] was applied.
  void commit() {
    final c = _held.remove(_last + 1);
    assert(c != null, 'commit without a next command');
    _last++;
    _passDone();
  }

  /// Everything still kept, in seq order, and forgotten (the session is closing).
  List<WatchLinkCommand> takeHeld() {
    final out = _held.values.toList()..sort((a, b) => a.seq!.compareTo(b.seq!));
    _held.clear();
    return out;
  }

  /// [admit] then apply everything that is ready, with nothing that can fail in between (tests, pure callers).
  List<WatchLinkCommand> accept(WatchLinkCommand c) {
    if (admit(c) != WatchSeqAdmit.stored) {
      return const [];
    }
    final ready = <WatchLinkCommand>[];
    for (var n = next; n != null; n = next) {
      ready.add(n);
      commit();
    }
    return ready;
  }
}

/// The same set key in one session is one phone row: the first log creates it, a later one (from either device)
/// updates its values, in apply order. No clocks are compared.
class WatchSetBook {
  WatchSetBook._(this._repo, this._ledger, this._session, this._serial, this._beforeNewRow);

  final WorkoutLogRepository _repo;
  final WatchLedger _ledger;

  /// Runs before the session's first new row (gym mode creates its workout session row only once a set exists).
  final Future<void> Function()? _beforeNewRow;

  /// Replaced by [WatchCommandHandler.updatePlan] (an exercise swapped in gym mode).
  WatchLinkSession _session;
  final _Serial _serial;

  /// Gym mode's own tap goes through here too (step 3), on the same queue as the watch's commands. Null when the
  /// plan has no such set. [now] dates a new row; a row the set already has keeps its date.
  Future<Log?> log(String setKey, WatchLinkValues values, DateTime now) =>
      _serial.run(() => _log(setKey, values, now));

  Future<Log?> _log(String setKey, WatchLinkValues values, DateTime now) async {
    final plan = _session.sets[setKey];
    if (plan == null) {
      return null;
    }
    final known = await _ledger.linkRow(_session.sessionId, setKey);
    final existing = known == null ? null : (await _repo.getLogsByIds([known])).firstOrNull;
    if (existing != null) {
      existing
        ..repetitions = values.reps
        ..weight = values.weight
        ..rir = values.rir;
      // The unit the values were logged in, never converted (none sent: the row keeps its own).
      if (values.weightUnit case final unit? when unit != existing.weightUnitId) {
        existing
          ..weightUnitObj = null
          ..weightUnitId = unit;
      }
      await _repo.updateLocalDrift(existing);
      return existing;
    }
    // The id is recorded before the row is written (two databases, no shared transaction): after a crash between
    // the two, the replay writes the row under the same id instead of a second row.
    final id = known ?? ps.uuid.v7();
    await _beforeNewRow?.call();
    if (known == null) {
      await _ledger.setLinkRow(_session.sessionId, setKey, id, now);
    }
    final log = plan.toLog(sessionId: _session.sessionId, values: values, date: now)..id = id;
    await _repo.addLocalDrift(log);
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

  /// A `log` for a set key the plan doesn't have: held for Revisar (only Descartar, there is no plan to keep it by).
  unknownSet,

  /// A `log` of a set gym mode saved after the watch logged it: the phone's values stay, the watch's wait in Revisar.
  phoneNewer,

  /// More commands ahead of a gap than the phone keeps: not kept, the watch's queued copy brings it again.
  full,
}

/// The phone's side of one Together session. The last applied seq is saved in the ledger after each command.
class WatchCommandHandler {
  WatchCommandHandler._(
    this._gym,
    this._ledger,
    this._paths,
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
    Map<String, String> phoneRows = const {},
    Future<void> Function()? beforeNewRow,
  }) async {
    await writeWatchLinkPlan(paths, session);
    // Sets gym mode logged before the link opened (set key → its row): a watch log for one of them updates that row
    // instead of writing a second one. A row the link already knows stays.
    for (final MapEntry(:key, :value) in phoneRows.entries) {
      if (session.sets.containsKey(key) && await ledger.linkRow(session.sessionId, key) == null) {
        await ledger.setLinkRow(session.sessionId, key, value, (now ?? clock.now)());
      }
    }
    // Open before its kept and held commands are read, so the scan's sweep never moves one of them meanwhile.
    _openLinkSessions.add(session.sessionId);
    try {
      return await _open(session, gym, repo, ledger, paths, now, beforeNewRow);
    } catch (_) {
      _openLinkSessions.remove(session.sessionId);
      rethrow;
    }
  }

  static Future<WatchCommandHandler> _open(
    WatchLinkSession session,
    WatchLinkGym gym,
    WorkoutLogRepository repo,
    WatchLedger ledger,
    WatchPaths paths,
    DateTime Function()? now,
    Future<void> Function()? beforeNewRow,
  ) async {
    final last = await ledger.linkSeq(session.sessionId) ?? 0;
    final sequencer = WatchCommandSequencer(
      session.sessionId,
      lastApplied: last,
      done: await ledger.linkDone(session.sessionId),
    );
    // Commands kept ahead of a gap before the app stopped.
    for (final c in await _readAhead(paths, session.sessionId)) {
      if (sequencer.admit(c) == WatchSeqAdmit.replay) {
        await _aheadFile(paths, c).delete();
      }
    }
    // The watch's end of this session, kept while no handler ran (late): it joins the sequence after the kept and
    // held commands of its session (its seq is above theirs), on disk as a kept-ahead one before its file goes.
    final lateEnd = _lateEndFile(paths, session.sessionId);
    if (await _readLateEnd(paths, lateEnd) case final end?) {
      final admitted = end.owner == session.owner && end.sessionId == session.sessionId
          ? sequencer.admit(end)
          : WatchSeqAdmit.replay;
      if (admitted == WatchSeqAdmit.stored) {
        await _writeAhead(paths, end);
      }
      if (admitted != WatchSeqAdmit.full) {
        await lateEnd.delete();
      }
    }
    // Commands of this session that went to Revisar while no handler ran (an app restart mid-workout, the scan's
    // sweep) and nobody decided on yet: the workout runs again, so they apply here, in order, and leave Revisar.
    // Otherwise they would be applied by the watch's next copy and still be offered in Revisar, where keeping the
    // old copy could undo a newer edit.
    for (final h in await ledger.heldCommands(session.owner)) {
      if (h.sessionId != session.sessionId) {
        continue;
      }
      // Only a set taken back leaves Revisar. One the sequence already passed (a set the plan lacked, held while the
      // seq moved on) or one that doesn't fit the store stays there for him to decide on.
      if (await readHeldWatchCommand(paths, h) case WatchHeldOk(
        :final command,
      ) when sequencer.admit(command) == WatchSeqAdmit.stored) {
        // On disk before it leaves Revisar (even when it is next), so a stop in between loses nothing.
        await _writeAhead(paths, command);
        await dropHeldWatchCommand(ledger, paths, h);
      }
    }
    final serial = _Serial();
    final h = WatchCommandHandler._(
      gym,
      ledger,
      paths,
      sequencer,
      WatchSetBook._(repo, ledger, session, serial, beforeNewRow),
      serial,
      now ?? clock.now,
    );
    // A kept command that is already next (its gap filled before the app stopped) applies now.
    await serial.run(h._applyReady);
    return h;
  }

  bool _closed = false;

  /// The plan the handler logs by (the latest from [updatePlan]).
  WatchLinkSession get session => book._session;
  final WatchLinkGym _gym;
  final WatchLedger _ledger;
  final WatchPaths _paths;
  final WatchCommandSequencer _sequencer;
  final WatchSetBook book;
  final _Serial _serial;
  final DateTime Function() _now;

  /// Gym mode swapped an exercise (or otherwise changed the plan): later logs, and late sets kept from Revisar, use
  /// the new plan, never the old exercise. Same session and account only.
  Future<void> updatePlan(WatchLinkSession plan) => _serial.run(() async {
    if (plan.sessionId != session.sessionId || plan.owner != session.owner) {
      throw ArgumentError('another session or account');
    }
    await writeWatchLinkPlan(_paths, plan);
    book._session = plan;
  });

  /// Sets gym mode logged that the link doesn't know yet (saved without it while it opened, restored meanwhile): a
  /// later watch log of one of them updates that row. A row the link already knows stays. Such a set counts as saved
  /// by the phone now (its save came at the latest now), so a watch log of it from before waits in Revisar
  /// ([WatchCommandOutcome.phoneNewer]) and never replaces the phone's numbers.
  Future<void> notePhoneRows(Map<String, String> rows) => _serial.run(() async {
    if (_closed) {
      return;
    }
    for (final MapEntry(:key, :value) in rows.entries) {
      if (session.sets.containsKey(key) && await _ledger.linkRow(session.sessionId, key) == null) {
        final now = _now();
        await _ledger.setLinkRow(session.sessionId, key, value, now);
        await _ledger.notePhoneSetSaved(session.sessionId, key, now);
      }
    }
  });

  /// `lastSeq` for the `live` reply.
  int get lastSeq => _sequencer.lastApplied;

  /// Gym mode's own write of the set [setKey] on the same queue as the watch's commands: [add] inserts [log] as a new
  /// row, [update] saves the row [log] names (both as upstream does). When the watch already logged that set, [log]
  /// takes its row, so the set stays one row; an [extra] set ("Adicionar série" on a set already done) is always a new
  /// row. A new row's id is minted and recorded as the set's row before the row is written (as for the watch's logs),
  /// so after a crash in between the next log of that set writes it under the same id. [log] gets the session's id.
  /// The link's own storage failing never stops the phone's write: the set is then saved as without the link. The
  /// time of the call is noted as the session's latest phone save (the watch's end then ends the workout at it, when
  /// it came after its tap),
  /// and as that set's (an older watch log of it never replaces it, [WatchCommandOutcome.phoneNewer]).
  Future<void> phoneWrite(
    String setKey,
    Log log, {
    required bool extra,
    required Future<void> Function() add,
    required Future<void> Function() update,
  }) {
    final savedAt = _now();
    return _serial.run(() async {
      if (_closed) {
        return log.id == null ? add() : update();
      }
      await _phoneWrite(setKey, log, extra: extra, add: add, update: update);
      try {
        await _ledger.notePhoneSaved(session.sessionId, savedAt);
        // The set's own row (a new one, or an edit of it), never another set added after it.
        if (session.sets.containsKey(setKey) &&
            log.id != null &&
            await _ledger.linkRow(session.sessionId, setKey) == log.id) {
          await _ledger.notePhoneSetSaved(session.sessionId, setKey, savedAt);
        }
      } catch (e) {
        _logger.warning('watch link: phone save not noted (${e.runtimeType})');
      }
    });
  }

  Future<void> _phoneWrite(
    String setKey,
    Log log, {
    required bool extra,
    required Future<void> Function() add,
    required Future<void> Function() update,
  }) async {
    log.sessionId ??= session.sessionId;
    final inPlan = session.sets.containsKey(setKey);
    String? known;
    if (inPlan) {
      try {
        known = await _ledger.linkRow(session.sessionId, setKey);
      } catch (e) {
        _logger.warning('watch link: set row not read (${e.runtimeType})');
      }
    }
    if (log.id != null) {
      await update();
      if (inPlan && known != log.id) {
        await _recordRow(setKey, log.id!);
      }
      return;
    }
    if (!extra && known != null && (await book._repo.getLogsByIds([known])).isNotEmpty) {
      log.id = known;
      return update();
    }
    // A recorded row that was never written (a stop in between) is written now, under its id.
    final id = !extra && known != null ? known : ps.uuid.v7();
    if (inPlan && id != known) {
      await _recordRow(setKey, id);
    }
    log.id = id;
    try {
      await book._beforeNewRow?.call();
      await add();
    } catch (_) {
      log.id = null; // a retry of the tap adds again, it never updates a row that isn't there
      rethrow;
    }
  }

  Future<void> _recordRow(String setKey, String id) async {
    try {
      await _ledger.setLinkRow(session.sessionId, setKey, id, _now());
    } catch (e) {
      _logger.warning('watch link: set row not recorded (${e.runtimeType})');
    }
  }

  /// What happened to each command this one released (empty for another session's command and for a `select`,
  /// which has no seq).
  Future<List<(int, WatchCommandOutcome)>> handle(WatchLinkCommand c) => _serial.run(() async {
    if (c.sessionId != session.sessionId) {
      return const <(int, WatchCommandOutcome)>[];
    }
    final seq = c.seq;
    if (seq == null) {
      // A swipe: outside the sequence, at once, and only while the workout runs on the phone for this account. A
      // watch edit (`draft`) is gym mode's (gym_link.dart), never a set: nothing here.
      if (!_closed && c.owner == session.owner && c.op == WatchLinkOp.select) {
        _gym.select(c.setKey!);
      }
      return const <(int, WatchCommandOutcome)>[];
    }
    if (_closed || c.owner != session.owner) {
      // The workout ended on the phone, or the command is another account's: never written by itself. A late `log`
      // waits in Revisar under its own account (another account's set of this session is not held: the plan is not
      // its account's).
      final held = await holdLateWatchCommand(
        ledger: _ledger,
        paths: _paths,
        command: c,
        now: _now(),
      );
      return [(seq, held ? WatchCommandOutcome.held : WatchCommandOutcome.replay)];
    }
    switch (_sequencer.admit(c)) {
      case WatchSeqAdmit.replay:
        return [(seq, WatchCommandOutcome.replay)];
      case WatchSeqAdmit.full:
        return [(seq, WatchCommandOutcome.full)];
      case WatchSeqAdmit.stored:
        break;
    }
    if (seq != _sequencer.lastApplied + 1) {
      // Not next: kept on disk too, so neither a restart nor the session's end loses it.
      await _writeAhead(_paths, c);
    }
    if (_sequencer.next == null) {
      return [(seq, WatchCommandOutcome.held)];
    }
    return _applyReady();
  });

  Future<List<(int, WatchCommandOutcome)>> _applyReady() async {
    final out = <(int, WatchCommandOutcome)>[];
    // One at a time: the seq moves only past a command that was applied. If an apply throws, it and the ones after
    // it stay kept, and the error reaches the caller.
    for (var n = _sequencer.next; n != null; n = _sequencer.next) {
      out.add((n.seq!, await _apply(n)));
      _sequencer.commit();
      await _ledger.setLinkSeq(session.sessionId, _sequencer.lastApplied, _now());
      final f = _aheadFile(_paths, n);
      if (f.existsSync()) {
        await f.delete();
      }
    }
    return out;
  }

  /// The session ended on the phone: every `log` still waiting for an earlier seq goes to Revisar (late commands),
  /// the rest means nothing any more. Returns how many were held. Without [hold] (the account signed out) nothing
  /// goes to Revisar: the waiting commands are deleted with the account's other link data.
  Future<int> close({bool hold = true}) => _serial.run(() async {
    _closed = true;
    _openLinkSessions.remove(session.sessionId);
    var n = 0;
    for (final c in _sequencer.takeHeld()) {
      if (hold && await _holdForReview(_ledger, _paths, c, _now())) {
        n++;
      }
      final f = _aheadFile(_paths, c);
      if (f.existsSync()) {
        await f.delete();
      }
    }
    return n;
  });

  /// A watch log of a set was applied: its older logs of that set waiting in Revisar (held because the phone saved the
  /// set after them) are done, so Manter can't bring their numbers back over the newer ones. Every held command of a
  /// running session is below the one applied (the rest leave Revisar when the handler opens). A failure here leaves
  /// them in Revisar and never undoes the log.
  Future<void> _dropOlderHeld(WatchLinkCommand c) async {
    try {
      for (final h in await _ledger.heldCommands(c.owner)) {
        if (h.sessionId != c.sessionId) {
          continue;
        }
        if (await readHeldWatchCommand(_paths, h) case WatchHeldOk(
          :final command,
        ) when command.setKey == c.setKey) {
          await _ledger.markLinkDone(h.sessionId, [h.seq], h.owner, _now());
          await dropHeldWatchCommand(_ledger, _paths, h);
        }
      }
    } catch (e) {
      _logger.warning('watch link: older held sets not dropped (${e.runtimeType})');
    }
  }

  Future<WatchCommandOutcome> _apply(WatchLinkCommand c) async {
    switch (c.op) {
      case WatchLinkOp.log:
        // Dated when the watch logged it, not when the phone got to it. Gym mode saved that set since: the newer
        // values stay, the watch's wait in Revisar (Manter takes them).
        final at = c.loggedAt ?? _now();
        if (await watchPhoneSavedSetAfter(_ledger, session.sessionId, c.setKey!, at)) {
          await _holdForReview(_ledger, _paths, c, _now());
          return WatchCommandOutcome.phoneNewer;
        }
        final log = await book._log(c.setKey!, c.values!, at);
        if (log != null) {
          _gym.logged(c.setKey!, log);
          await _dropOlderHeld(c);
          return WatchCommandOutcome.applied;
        }
        // The watch counts it as saved once lastSeq passes it: never dropped silently.
        await _holdForReview(_ledger, _paths, c, _now());
        return WatchCommandOutcome.unknownSet;
      case WatchLinkOp.skipRest || WatchLinkOp.addRest:
        if (_gym.restEndsAt != c.rest) {
          return WatchCommandOutcome.staleRest;
        }
        c.op == WatchLinkOp.skipRest ? _gym.skipRest() : _gym.addRest();
        return WatchCommandOutcome.applied;
      case WatchLinkOp.select:
        _gym.select(c.setKey!);
        return WatchCommandOutcome.applied;
      case WatchLinkOp.draft:
        return WatchCommandOutcome.replay; // never sequenced: not reached
      case WatchLinkOp.pause:
        _gym.setPaused(c.paused!);
        return WatchCommandOutcome.applied;
      case WatchLinkOp.end:
        // The watch's end (Together): every earlier command of the session applied first (seq order). The phone's
        // workout ends too, without a question, at the watch's tap; a set saved here after it stays in the workout,
        // which then ends at that save. Only this session and its account reach here, so it never ends another
        // workout. A set's date is when its form opened: the time it was saved counts too.
        final ends = await watchEndAt(
          _ledger,
          session.sessionId,
          c.loggedAt!,
          phoneLogged: _gym.lastLoggedAt(),
        );
        await _gym.endWorkout(session.sessionId, ends);
        return WatchCommandOutcome.applied;
    }
  }
}

/// A command for a session no handler runs (the phone finished it, or never knew it), or of another account. A
/// `log` above that session's last applied seq waits in Revisar under the command's own `owner` (its values in a file
/// under `commands/`, the ledger keeps ids only); the watch's `end` above it is kept (`commands/end-<sid>.json`, not
/// in Revisar) until that session's handler opens again, at most [watchLateEndRetention]; anything else means nothing
/// any more and is dropped. Returns whether it was held or kept.
Future<bool> holdLateWatchCommand({
  required WatchLedger ledger,
  required WatchPaths paths,
  required WatchLinkCommand command,
  required DateTime now,
}) async {
  final seq = command.seq;
  if ((command.op != WatchLinkOp.log && command.op != WatchLinkOp.end) || seq == null) {
    return false;
  }
  final last = await ledger.linkSeq(command.sessionId) ?? 0;
  if (seq <= last || (await ledger.linkDone(command.sessionId)).contains(seq)) {
    return false;
  }
  if (command.op == WatchLinkOp.end) {
    return _keepLateEnd(paths, command);
  }
  return _holdForReview(ledger, paths, command, now);
}

/// When the workout [sessionId] the watch ended at [tap] ends on the phone: the tap, or the phone's later set (saved
/// through the link, or [phoneLogged], dated when its form opened), so that set stays in it. Unknown saves (the
/// ledger can't be read) count as none.
Future<DateTime> watchEndAt(
  WatchLedger ledger,
  String sessionId,
  DateTime tap, {
  required DateTime? phoneLogged,
}) async {
  DateTime? saved;
  try {
    saved = await ledger.phoneSavedAt(sessionId);
  } catch (e) {
    _logger.warning('watch link: phone saves not read (${e.runtimeType})');
  }
  var at = tap;
  for (final t in [saved, phoneLogged].nonNulls) {
    if (t.isAfter(at)) {
      at = t;
    }
  }
  return at;
}

/// Whether gym mode saved the set [setKey] of [sessionId] after [at] (when the watch logged it). Unknown (the ledger
/// can't be read) counts as no.
Future<bool> watchPhoneSavedSetAfter(
  WatchLedger ledger,
  String sessionId,
  String setKey,
  DateTime at,
) async {
  try {
    return (await ledger.phoneSetSavedAt(sessionId, setKey))?.isAfter(at) ?? false;
  } catch (e) {
    _logger.warning('watch link: phone set saves not read (${e.runtimeType})');
    return false;
  }
}

/// A late watch `end` is kept this long; one whose session never opens again on the phone (it was closed here) ages
/// out.
const Duration watchLateEndRetention = Duration(days: 2);

File _lateEndFile(WatchPaths paths, String sessionId) =>
    File(p.join(paths.commands.path, 'end-$sessionId.json'));

/// One per session, the highest seq. Not under another account's plan of that session (as a late `log`).
Future<bool> _keepLateEnd(WatchPaths paths, WatchLinkCommand end) async {
  final plan = await readWatchLinkPlan(paths, end.sessionId);
  if (plan != null && plan.owner != end.owner) {
    _logger.warning('watch link: late end of another account not kept');
    return false;
  }
  final f = _lateEndFile(paths, end.sessionId);
  final kept = await _readLateEnd(paths, f);
  if (kept != null && kept.owner == end.owner && kept.seq! >= end.seq!) {
    return true;
  }
  await paths.commands.create(recursive: true);
  await _writeAtomic(f, encodeWatchLink(end));
  _logger.info('watch link: late end ${end.seq} kept for its session');
  return true;
}

/// The kept late end in [f]; null when there is none. One that can't be parsed goes to `quarantine/`.
Future<WatchLinkCommand?> _readLateEnd(WatchPaths paths, File f) async {
  if (!f.existsSync()) {
    return null;
  }
  final String text;
  try {
    text = await f.readAsString();
  } on FileSystemException {
    return null; // can't be read now: stays for the next time
  }
  final c = parseWatchLink(text).message;
  if (c is WatchLinkCommand && c.op == WatchLinkOp.end) {
    return c;
  }
  await _quarantine(paths, f);
  return null;
}

Future<List<File>> _lateEndFiles(WatchPaths paths) async {
  if (!paths.commands.existsSync()) {
    return const [];
  }
  return [
    await for (final e in paths.commands.list(followLinks: false))
      if (e is File && RegExp(r'^end-.+\.json$').hasMatch(p.basename(e.path))) e,
  ];
}

/// The late ends kept for sessions no handler runs (gym mode applies each to its stored workout session).
Future<List<WatchLinkCommand>> keptWatchLateEnds(WatchPaths paths) async => [
  for (final f in await _lateEndFiles(paths)) ?await _readLateEnd(paths, f),
];

/// The kept late [end] was applied: it goes, and its seq is done (a later copy of it is a replay, the
/// sequence passes it if that session's handler opens again; earlier seqs still apply).
Future<void> dropWatchLateEnd(
  WatchLedger ledger,
  WatchPaths paths,
  WatchLinkCommand end,
  DateTime now,
) async {
  await ledger.markLinkDone(end.sessionId, [end.seq!], end.owner, now);
  final f = _lateEndFile(paths, end.sessionId);
  if (await _readLateEnd(paths, f) case final kept? when kept.seq! <= end.seq!) {
    await f.delete(); // not a newer end kept meanwhile
  }
}

/// Late ends kept longer than [watchLateEndRetention] go: their session was closed on the phone for good.
Future<void> pruneWatchLateEnds(WatchPaths paths, DateTime now) async {
  for (final f in await _lateEndFiles(paths)) {
    if (now.difference(f.lastModifiedSync()) > watchLateEndRetention) {
      await f.delete();
    }
  }
}

/// A `log` waits in Revisar: the ledger row first (it says whether this seq is new), then its values in a file. A
/// row whose file is missing is dropped by Revisar; a file never exists without its row. It is held under the
/// command's own `owner`, never the signed-in account's, and not at all when the session's plan is another
/// account's: one account's sets never reach another's Revisar.
Future<bool> _holdForReview(
  WatchLedger ledger,
  WatchPaths paths,
  WatchLinkCommand command,
  DateTime now,
) async {
  final seq = command.seq;
  if (command.op != WatchLinkOp.log || seq == null) {
    return false;
  }
  final owner = command.owner;
  final session = await readWatchLinkPlan(paths, command.sessionId);
  if (session != null && session.owner != owner) {
    _logger.warning('watch link: late command of another account not held');
    return false;
  }
  final plan = session?.sets[command.setKey];
  final name = 'cmd-${command.sessionId}-$seq.json';
  final file = File(p.join(paths.commands.path, name));
  if (await ledger.isHeld(command.sessionId, seq) && file.existsSync()) {
    return false;
  }
  // The values first, then the row: a stop in between leaves a file without a row, which the next copy completes
  // (and the logout wipe deletes), never a row Revisar can't show. A row without its file (older data) is filled in
  // here too.
  await paths.commands.create(recursive: true);
  await _writeAtomic(
    file,
    jsonEncode({'command': command.toJson(), 'plan': plan?.toJson()}),
  );
  await ledger.holdCommand(
    WatchHeldCommand(
      sessionId: command.sessionId,
      seq: seq,
      owner: owner,
      payload: name,
      firstSeen: now,
    ),
  );
  _logger.info('watch link: late command $seq held for review');
  return true;
}

File _aheadFile(WatchPaths paths, WatchLinkCommand c) =>
    File(p.join(paths.commands.path, 'ahead-${c.sessionId}-${c.seq}.json'));

Future<void> _writeAhead(WatchPaths paths, WatchLinkCommand c) async {
  await paths.commands.create(recursive: true);
  await _writeAtomic(_aheadFile(paths, c), encodeWatchLink(c));
}

Future<List<WatchLinkCommand>> _readAhead(WatchPaths paths, String sessionId) async {
  if (!paths.commands.existsSync()) {
    return const [];
  }
  final out = <WatchLinkCommand>[];
  await for (final e in paths.commands.list(followLinks: false)) {
    if (e is! File || !p.basename(e.path).startsWith('ahead-$sessionId-')) {
      continue;
    }
    final String text;
    try {
      text = await e.readAsString();
    } on FileSystemException {
      continue; // can't be read now: stays for the next time
    }
    final c = parseWatchLink(text).message;
    if (c is WatchLinkCommand && c.sessionId == sessionId) {
      out.add(c);
    } else {
      await _quarantine(paths, e);
    }
  }
  return out;
}

Future<void> _quarantine(WatchPaths paths, File f) async {
  _logger.warning('watch link: unreadable command file quarantined');
  await paths.quarantine.create(recursive: true);
  await f.rename(p.join(paths.quarantine.path, p.basename(f.path)));
}

/// Sessions with a live handler in this process (their `ahead-` files are theirs).
final Set<String> _openLinkSessions = {};

/// Commands left ahead of a gap by a handler that is gone (the app stopped mid-session and that session was never
/// reopened or closed): the `log`s go to Revisar like late commands, then every such file goes. Runs with the import
/// scan, which never sees a session's files while its handler is open. Each `log` is held under its own `owner`.
/// Returns how many were held.
Future<int> sweepWatchLinkAhead(WatchLedger ledger, WatchPaths paths, DateTime now) async {
  var n = 0;
  final sessions = {
    for (final f in await _aheadFiles(paths)) _aheadSession(f),
  }..removeAll(_openLinkSessions);
  for (final sid in sessions) {
    for (final c in await _readAhead(paths, sid)) {
      if (await holdLateWatchCommand(ledger: ledger, paths: paths, command: c, now: now)) {
        n++;
      }
      await _aheadFile(paths, c).delete();
    }
  }
  return n;
}

/// Not-yet-applied watch logs of [owner] kept ahead of a gap (counted by the logout warning, deleted by its wipe).
Future<List<WatchLinkCommand>> aheadWatchLogs(WatchPaths paths, String owner) async => [
  for (final sid in {for (final f in await _aheadFiles(paths)) _aheadSession(f)})
    for (final c in await _readAhead(paths, sid))
      if (c.op == WatchLinkOp.log && c.owner == owner) c,
];

Future<List<File>> _aheadFiles(WatchPaths paths) async {
  if (!paths.commands.existsSync()) {
    return const [];
  }
  return [
    await for (final e in paths.commands.list(followLinks: false))
      if (e is File && p.basename(e.path).startsWith('ahead-')) e,
  ];
}

/// `ahead-<uuid>-<seq>.json` → the uuid (36 characters).
String _aheadSession(File f) => p.basename(f.path).substring(6, 42);

/// A held late command as Revisar reads it.
sealed class WatchHeldRead {
  const WatchHeldRead();
}

/// Its payload file is gone: nothing to show or keep.
final class WatchHeldMissing extends WatchHeldRead {
  const WatchHeldMissing();
}

/// The file is there but can't be read now (locked device, a newer app's format): shown, only Descartar.
final class WatchHeldUnreadable extends WatchHeldRead {
  const WatchHeldUnreadable();
}

final class WatchHeldOk extends WatchHeldRead {
  const WatchHeldOk(this.command, this.plan);

  final WatchLinkCommand command;
  final WatchSetPlan? plan;
}

Future<WatchHeldRead> readHeldWatchCommand(WatchPaths paths, WatchHeldCommand h) async {
  final f = File(p.join(paths.commands.path, h.payload));
  if (!f.existsSync()) {
    return const WatchHeldMissing();
  }
  try {
    final j = jsonDecode(await f.readAsString()) as Map<String, Object?>;
    final c = parseWatchLink(jsonEncode(j['command'])).message;
    final plan = j['plan'];
    if (c is! WatchLinkCommand || c.setKey == null || c.values == null) {
      return const WatchHeldUnreadable();
    }
    return WatchHeldOk(
      c,
      plan == null ? null : WatchSetPlan.fromJson(plan as Map<String, Object?>),
    );
  } on Object catch (e) {
    _logger.warning('watch link: unreadable held command (${e.runtimeType})');
    return const WatchHeldUnreadable();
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
/// mode's handler, or [holdLateWatchCommand]) and is deleted when [route] says it is done (false keeps it, e.g. the
/// handler's `full`); one that doesn't parse goes to `quarantine/`
/// (Revisar); one that can't be read now stays. Returns how many were routed. Gym mode drains it (gym_link.dart).
/// [onDone] gets each command [route] finished, once its file is gone: the ones to confirm to the watch (M5).
Future<int> drainQueuedWatchCommands(
  WatchPaths paths,
  Future<bool> Function(WatchLinkCommand c) route, {
  void Function(WatchLinkCommand c)? onDone,
}) async {
  var n = 0;
  for (final f in await watchEventFiles(paths.cmdInbox)) {
    final String text;
    try {
      text = await f.readAsString();
    } on FileSystemException {
      continue; // can't be read now (data protection): the next drain tries again
    }
    final c = parseWatchLink(text).message;
    if (c is WatchLinkCommand) {
      final done = await route(c);
      n++;
      if (done) {
        if (f.existsSync()) {
          await f.delete();
        }
        onDone?.call(c);
      }
    } else {
      // Never dropped unseen: Revisar lists it as an unreadable watch file, with Descartar.
      await _quarantine(paths, f);
    }
  }
  return n;
}

/// The acks (M5) for [handled] commands: one per account and workout, in the order first seen, each seq once and in
/// order, at most [watchLinkAckMaxSeqs] each. A command without a seq is never queued by the watch: none.
List<WatchLinkAck> watchLinkAcksFor(Iterable<WatchLinkCommand> handled) {
  final bySession = <(String, String), Set<int>>{};
  for (final c in handled) {
    final seq = c.seq;
    if (seq != null) {
      bySession.putIfAbsent((c.owner, c.sessionId), () => <int>{}).add(seq);
    }
  }
  return [
    for (final MapEntry(key: (owner, sessionId), :value) in bySession.entries)
      for (final seqs
          in value.toList().sorted((a, b) => a.compareTo(b)).slices(watchLinkAckMaxSeqs))
        WatchLinkAck(owner: owner, sessionId: sessionId, seqs: seqs),
  ];
}

/// The confirmed logout of [owner] (W-D11): its held commands, its link plans, and its queued, kept-ahead and late-end
/// commands not yet handled go (each command carries its `owner`; one that can't be read says nobody's, so it goes
/// too). Another account's commands stay. Returns how many held sets.
Future<int> wipeWatchLinkFor(WatchLedger ledger, WatchPaths paths, String owner) async {
  final held = await ledger.heldCommands(owner);
  for (final h in held) {
    await dropHeldWatchCommand(ledger, paths, h);
  }
  await ledger.dropLinkDoneFor(owner);
  // Values of a set whose row was never written (the app stopped in between): no row says whose they are, so they
  // go too.
  if (paths.commands.existsSync()) {
    for (final f in paths.commands.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      final m = RegExp(r'^cmd-(.+)-(\d+)\.json$').firstMatch(name);
      if (m != null && !await ledger.isHeld(m.group(1)!, int.parse(m.group(2)!))) {
        await f.delete();
      }
    }
  }
  for (final f in [
    ...await watchEventFiles(paths.cmdInbox),
    ...await _aheadFiles(paths),
    ...await _lateEndFiles(paths),
  ]) {
    if (await _commandOwner(f) case final o when o == null || o == owner) {
      await f.delete();
    }
  }
  for (final f in await _planFiles(paths)) {
    final sid = p.basename(f.path).replaceAll('.plan.json', '');
    final s = await readWatchLinkPlan(paths, sid);
    if (s == null || s.owner == owner) {
      await f.delete();
    }
  }
  return held.length;
}

/// The `owner` of a command file; null when it can't be read or parsed.
Future<String?> _commandOwner(File f) async {
  try {
    final c = parseWatchLink(await f.readAsString()).message;
    return c is WatchLinkCommand ? c.owner : null;
  } on FileSystemException {
    return null;
  }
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
