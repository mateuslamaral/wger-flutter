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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:powersync/powersync.dart' as ps;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:wger/core/exceptions/http_exception.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/gym_ui/progression/block.dart';
import 'package:wger/lamaral/gym_ui/progression/link.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/repository.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';
import 'package:wger/lamaral/watch/protocol.dart' show watchOwnerTag;

final _logger = Logger('Freya.progression');

final freyaProgressionStoreProvider = Provider<ProgressionStore>(
  (_) => ProgressionStore(SharedPreferencesAsync()),
);

/// Started by GymUiModule and kept alive by it.
final freyaProgressionProvider = Provider<FreyaProgression>((ref) {
  final p = FreyaProgression(ref);
  ref.onDispose(p._dispose);
  p._start();
  return p;
});

/// The account, the entry or the change went away while a request was running.
class _Stopped implements Exception {
  const _Stopped();
}

/// A later app version wrote this entry's block: nothing of it is read or written, a queued number included.
class _TooNew implements Exception {
  const _TooNew();
}

/// Where a change of his is: [sending] is the first try, [offline] and [waiting] (the server didn't answer) are kept on
/// the phone, [refused] is a no from the server.
enum ProgressionDelivery { sent, sending, offline, waiting, refused }

/// "Daqui pra frente": offers, accepts and undoes a new target, and sends it to the server when it can.
///
/// The queue in memory is the truth once it is loaded; every change of it is saved and laid over the loaded routines.
/// Nothing here logs a number.
class FreyaProgression {
  FreyaProgression(this._ref);

  final Ref _ref;

  static const _retryAfter = Duration(minutes: 2);

  String? _owner;
  String? _signingOut;
  ProgressionData _data = const ProgressionData();
  final _reverts = <ProgressionJob>[];
  Future<void> _loaded = Future.value();
  Future<void> _saving = Future.value();
  Future<void>? _sending;
  bool _sendAgain = false;
  Timer? _retry;
  bool _disposed = false;
  bool _watchingNetwork = false;

  /// False until the stored queue was read: nothing may be saved over it.
  bool _readable = false;

  /// Entries whose block was written back and hasn't been seen on the server since. Without this, a server that doesn't
  /// keep it would be written to after every load.
  final _repaired = <int>{};

  /// Jobs the server said no to. He is told; no timer tries them again, only what sends anyway (a load, a restart).
  final _refused = <ProgressionJob>[];

  /// The set last asked about per entry, and the one after which he chose the plan's number over his: that one offers
  /// it no more.
  final _asked = <int, String?>{};
  final _answered = <int, String?>{};

  /// The last try left something unsent.
  bool _failing = false;

  bool get _active => _owner != null && _readable && !_disposed;

  FreyaProgressionLink get _link => _ref.read(freyaProgressionLinkProvider.notifier);
  ProgressionStore get _store => _ref.read(freyaProgressionStoreProvider);

  void _start() {
    _ref.listen(
      authProvider,
      (_, next) => _onAuth(next),
      fireImmediately: true,
    );
    // Not during a provider's build
    scheduleMicrotask(() {
      if (!_disposed) {
        _link.onLoaded = (id, plan) => unawaited(_onLoaded(id, plan));
      }
    });
  }

  void _dispose() {
    _disposed = true;
    _retry?.cancel();
  }

  // --- account ---------------------------------------------------------------------------------------------------

  void _onAuth(AsyncValue<AuthState> value) {
    if (value.isLoading || !value.hasValue) {
      return;
    }
    final auth = value.requireValue;
    final owner = watchOwnerTag(auth.serverUrl, auth.credential?.userId);
    if (owner == _owner) {
      return;
    }
    final before = _owner;
    _owner = owner;
    _link.owner = owner;
    _readable = false;
    _repaired.clear();
    _refused.clear();
    _answered.clear();
    _asked.clear();
    _failing = false;
    _data = const ProgressionData();
    _reverts.clear();
    _retry?.cancel();
    // A confirmed logout deletes. An expired or refused session keeps the queue for the same account.
    final delete =
        before != null &&
        before == _signingOut &&
        auth.status == AuthStatus.loggedOut &&
        !auth.sessionExpired;
    _signingOut = null;
    _loaded = _switchTo(owner, delete ? before : null);
    unawaited(_loaded.then((_) => send()));
  }

  Future<void> _switchTo(String? owner, String? delete) async {
    try {
      await _saving;
      if (delete != null) {
        await _store.clear(delete);
      }
      final data = owner == null ? const ProgressionData() : await _store.read(owner);
      if (_owner == owner && !_disposed) {
        _data = data;
        _readable = true;
      }
    } catch (e) {
      _logger.warning('stored targets not switched (${e.runtimeType})');
    }
    await Future<void>.value();
    _publish();
  }

  /// The network matters only while something waits.
  void _watchNetwork() {
    if (_watchingNetwork || _disposed || _data.jobs.isEmpty) {
      return;
    }
    _watchingNetwork = true;
    _ref.listen(networkStatusProvider, (_, online) {
      if (online) {
        unawaited(send());
      }
    });
  }

  void _publish() {
    _watchNetwork();
    if (!_disposed) {
      _link.publish(
        ProgressionOverlay(jobs: _data.jobs, reverts: List.of(_reverts)),
      );
    }
  }

  /// Replaces the data, shows it and saves it. Saves run one after the other, and a logout deletes after the last one.
  Future<void> _set(ProgressionData data) {
    final owner = _owner!;
    _data = data;
    _publish();
    return _saving = _saving.then((_) async {
      try {
        await _store.write(owner, data);
      } catch (e) {
        _logger.warning('targets not saved (${e.runtimeType})');
      }
    });
  }

  /// The logout was confirmed: when this account's session ends, its queue and saved copies go too.
  void signingOut() => _signingOut = _owner;

  /// Changes that a logout would delete unsent. Null: the stored queue can't be read.
  Future<int?> unsentCount() async {
    await _loaded;
    if (_owner != null && !_readable) {
      await (_loaded = _switchTo(_owner, null));
    }
    return _owner != null && !_readable ? null : _data.unsent;
  }

  /// Changes of [routineId] that need him: one that met a newer number on the server, or one the server refused. One per
  /// change, also when it is in two entries.
  Future<List<ProgressionJob>> problemsOf(int routineId) async {
    await _loaded;
    final seen = <String?>{};
    return [
      if (_active)
        for (final j in _data.jobs)
          if (j.routineId == routineId &&
              j.rows.isNotEmpty &&
              (j.inConflict || _isRefused(j)) &&
              seen.add(j.changeId))
            j,
    ];
  }

  bool _isRefused(ProgressionJob job) => _refused.any((r) => r.sameWork(job));

  /// The change of [job] as the phone has it.
  ProgressionChange? changeOf(ProgressionJob job) => _data
      .blockOf(job.entryId, job.exerciseId)
      ?.changes
      .firstWhereOrNull((c) => c.id == job.changeId);

  ProgressionDelivery deliveryOf(String changeId) {
    final jobs = _data.jobs.where((j) => j.changeId == changeId && j.rows.isNotEmpty);
    if (jobs.isEmpty) {
      return ProgressionDelivery.sent;
    }
    if (jobs.any(_isRefused)) {
      return ProgressionDelivery.refused;
    }
    // Behind one the server refused: it isn't sent before that one is settled
    if (jobs.any(
      (j) => _data.jobsOf(j.entryId).takeWhile((e) => !identical(e, j)).any(_isRefused),
    )) {
      return ProgressionDelivery.waiting;
    }
    if (!_ref.read(networkStatusProvider)) {
      return ProgressionDelivery.offline;
    }
    return _failing ? ProgressionDelivery.waiting : ProgressionDelivery.sending;
  }

  /// "Tentar de novo", after the server refused.
  Future<void> retry() => send();

  // --- the offer -------------------------------------------------------------------------------------------------

  /// The offer after the last of [sets] (today's sets of its exercise, oldest first). [routine] is the loaded
  /// plan. Null: nothing to offer, or he already took one for this exercise today.
  Future<ProgressionOffer?> offerFor({
    required Routine routine,
    required List<Log> sets,
    bool added = false,
  }) async {
    await _loaded;
    if (!_active || sets.isEmpty) {
      return null;
    }
    final done = sets.last;
    final entries = freyaPlanEntriesFor(routine, done, added: added);
    if (entries.isEmpty) {
      return null;
    }
    for (final e in entries) {
      _asked[e.id] = done.id;
    }
    num? startReps;
    var freePress = false;
    for (final e in entries) {
      final block = _blockFor(e);
      if (_tooNew(e) ||
          _data.jobsOf(e.id).any((j) => j.inConflict || j.rows.isNotEmpty && _isRefused(j)) ||
          done.id != null && _answered[e.id] == done.id) {
        return null;
      }
      final history = block?.historyFor(e, settled: _settled(e.id));
      if (history != null && history.changes.any((c) => _takenToday(c, done))) {
        return null;
      }
      startReps ??= history?.startReps;
      freePress |= block?.freePress ?? true;
    }
    final ids = {for (final e in entries) e.id};
    return freyaProgressionOffer(
      entries: entries,
      sets: [
        for (final s in sets)
          if (ids.contains(s.slotEntryId) && s.exerciseId == done.exerciseId) s,
      ],
      startReps: startReps,
      freePress: freePress,
    );
  }

  /// What he took after the last of [sets] (as for [offerFor]) and still stands. Null once another set was done, or while
  /// it needs him ([problemsOf]).
  Future<ProgressionChange?> takenAfter({
    required Routine routine,
    required List<Log> sets,
    bool added = false,
  }) async {
    await _loaded;
    if (!_active || sets.isEmpty) {
      return null;
    }
    final done = sets.last;
    final entries = freyaPlanEntriesFor(routine, done, added: added);
    final ids = {for (final e in entries) e.id};
    // What waits behind a conflict isn't the target: that one is asked first
    if (_data.jobs.any((j) => ids.contains(j.entryId) && j.inConflict)) {
      return null;
    }
    final count = sets
        .where((s) => ids.contains(s.slotEntryId) && s.exerciseId == done.exerciseId)
        .length;
    for (final b in _data.blocks.where((b) => ids.contains(b.entryId))) {
      final change = _standing(b);
      if (b.exerciseId == done.exerciseId &&
          change != null &&
          change.json['set_nr'] == count &&
          _takenToday(change, done) &&
          !_data.jobs.any((j) => j.changeId == change.id && (j.inConflict || _isRefused(j)))) {
        return change;
      }
    }
    return null;
  }

  /// No number of the entry is waiting; its block alone may be.
  bool _settled(int entryId) => _data.jobsOf(entryId).every((j) => j.rows.isEmpty);

  /// A later app version wrote the server's block or the phone's copy: both are left alone.
  bool _tooNew(PlanEntry e) =>
      ProgressionBlock.tooNew(e.config) ||
      _data.blocks.any((b) => b.entryId == e.id && b.block.newer);

  bool _anyTooNew(Iterable<StoredBlock> blocks) => blocks.any((b) {
    final e = _planEntry(b.routineId, b.entryId);
    return b.block.newer || e != null && _tooNew(e);
  });

  /// The phone's copy, which already holds what the last full load had; else the server's block.
  ProgressionBlock? _blockFor(PlanEntry e) =>
      _data.blockOf(e.id, e.exerciseId) ?? ProgressionBlock.read(e.config, e.exerciseId);

  bool _takenToday(ProgressionChange c, Log done) {
    final at = c.at.toLocal();
    final now = clock.now();
    return !c.undone &&
        ((c.session != null && c.session == done.sessionId) ||
            (at.year == now.year && at.month == now.month && at.day == now.day));
  }

  /// "Subir meta para …". Returns the change's id for [undo]. Works offline: the new target shows at once and is
  /// sent later.
  Future<String?> accept(ProgressionOffer offer, {String? sessionId}) async {
    await _loaded;
    if (!_active || offer.weight == null && offer.reps == null) {
      return null;
    }
    // A second tap on the same card
    if (offer.entries.any((e) => _tooNew(e) || _alreadyTaken(e, offer))) {
      return null;
    }
    final id = ps.uuid.v4();
    final at = freyaIsoWithOffset(clock.now());
    var data = _data;
    for (final e in offer.entries) {
      var block = _blockFor(e) ?? ProgressionBlock.fresh(e, offer.startReps);
      final start = block.historyFor(e, settled: _settled(e.id)).startReps ?? offer.startReps;
      if (!freyaSameNumber(start, block.startReps)) {
        block = block.withValue('start_reps', start);
      }
      block = block.withUnitsOf(e);
      Map<String, num?> side(num? weight, num? reps) => {
        'weight': weight,
        'reps': reps,
        'sets': e.sets,
        'start_reps': start,
      };
      final change = ProgressionChange({
        'id': id,
        'at': at,
        'session': sessionId,
        'routine': e.routineId,
        'set_nr': offer.setNr,
        'before': side(e.weight, e.reps),
        'after': side(offer.weight ?? e.weight, offer.reps ?? e.reps),
        'done': {'weight': offer.doneWeight, 'reps': offer.doneReps},
        'source': 'hand',
        'suggestion_id': null,
        'undone': false,
      });
      final rows = [
        if (offer.reps != null)
          ProgressionRow(
            field: ProgressionField.reps,
            configId: e.repsConfigId!,
            oldValue: e.reps!,
            newValue: offer.reps!,
          ),
        if (offer.weight != null)
          ProgressionRow(
            field: ProgressionField.weight,
            configId: e.weightConfigId!,
            oldValue: e.weight!,
            newValue: offer.weight!,
          ),
      ];
      data = data.withBlock(e.id, e.routineId, block.add(change)).withJobs([
        ...data.jobs,
        ProgressionJob(
          entryId: e.id,
          exerciseId: e.exerciseId,
          routineId: e.routineId,
          changeId: id,
          rows: offer.heavier ? rows : rows.reversed.toList(),
        ),
      ]);
    }
    _reverts.removeWhere((j) => offer.entries.any((e) => e.id == j.entryId));
    await _set(data);
    unawaited(send());
    return id;
  }

  bool _alreadyTaken(PlanEntry e, ProgressionOffer offer) {
    final last = _data
        .blockOf(e.id, e.exerciseId)
        ?.changes
        .where((c) => c.routine == e.routineId)
        .lastOrNull;
    return last != null &&
        !last.undone &&
        freyaSameNumber(last.now.weight, offer.weight ?? e.weight) &&
        freyaSameNumber(last.now.reps, offer.reps ?? e.reps) &&
        last.json['set_nr'] == offer.setNr &&
        clock.now().difference(last.at) < const Duration(hours: 12);
  }

  /// "Desfazer", in every entry the change touched and where it still stands. Only an entry's newest change can be
  /// undone; false when a later one stands on it, or it is unknown or already undone.
  Future<bool> undo(String changeId) async {
    await _loaded;
    if (!_active) {
      return false;
    }
    final touched = [
      for (final b in _data.blocks)
        if (b.changes.any((c) => c.id == changeId && !c.undone)) b,
    ];
    if (touched.isEmpty ||
        _anyTooNew(touched) ||
        touched.any((b) => _standing(b)!.id != changeId)) {
      return false;
    }
    var data = _data;
    final reverts = <ProgressionJob>[];
    for (final b in touched) {
      final change = _standing(b)!;
      final apply = data.jobs.firstWhereOrNull(
        (j) => j.entryId == b.entryId && j.changeId == changeId,
      );
      if (apply != null && !apply.tried) {
        // Nothing of it ever left the phone: as if it never happened
        final block = b.block.without({changeId});
        data =
            (block.changes.isEmpty
                    ? data.withoutBlock(b.entryId)
                    : data.withBlock(b.entryId, b.routineId, block))
                .withJobs(data.jobs.where((j) => !identical(j, apply)));
        reverts.add(
          _undoJob(b, changeId, [for (final r in apply.rows.reversed) r.reversed()]),
        );
        continue;
      }
      data = data.withBlock(b.entryId, b.routineId, b.block.replace(change.undo()));
      if (apply == null) {
        // Sent: the rows are gone, the plan has the config rows' ids
        final plan = _planEntry(b.routineId, b.entryId);
        final rows = plan == null ? null : _rowsBack(change, plan);
        if (rows == null) {
          return false;
        }
        data = data.withJobs([...data.jobs, _undoJob(b, changeId, rows)]);
        continue;
      }
      var back = _undoJob(b, changeId, [for (final r in apply.rows.reversed) r.reversed()]);
      if (!apply.rows.any((r) => r.tried)) {
        // Only the history can be there, the plan's numbers were never touched
        reverts.add(back);
        back = back.copyWith(rows: const []);
      }
      data = data.withJobs([
        for (final j in data.jobs)
          if (identical(j, apply)) back else j,
      ]);
    }
    _reverts.addAll(reverts);
    await _set(data);
    unawaited(send());
    return true;
  }

  /// The newest change of the entry that isn't undone.
  static ProgressionChange? _standing(StoredBlock b) => b.changes.lastWhereOrNull((c) => !c.undone);

  ProgressionJob _undoJob(
    StoredBlock b,
    String changeId,
    List<ProgressionRow> rows,
  ) => ProgressionJob(
    entryId: b.entryId,
    exerciseId: b.exerciseId,
    routineId: b.routineId,
    changeId: changeId,
    undo: true,
    rows: rows,
  );

  PlanEntry? _planEntry(int routineId, int entryId) {
    final routine = _ref.read(routinesRiverpodProvider).value?.findByIdOrNull(routineId);
    return routine == null ? null : freyaPlanOf(routine)[entryId];
  }

  /// From `after` back to `before`; heavier undone = load first, then reps. Null when a config row is gone.
  static List<ProgressionRow>? _rowsBack(ProgressionChange c, PlanEntry plan) {
    ProgressionRow? row(
      ProgressionField field,
      int? configId,
      num? from,
      num? to,
    ) => configId == null || from == null || to == null
        ? null
        : ProgressionRow(
            field: field,
            configId: configId,
            oldValue: from,
            newValue: to,
          );
    final from = c.now, to = c.replaced;
    final weight = freyaSameNumber(from.weight, to.weight)
        ? null
        : row(
            ProgressionField.weight,
            plan.weightConfigId,
            from.weight,
            to.weight,
          );
    final reps = freyaSameNumber(from.reps, to.reps)
        ? null
        : row(ProgressionField.reps, plan.repsConfigId, from.reps, to.reps);
    if ((weight == null) != freyaSameNumber(from.weight, to.weight) ||
        (reps == null) != freyaSameNumber(from.reps, to.reps)) {
      return null;
    }
    final heavier = (from.weight ?? 0) > (to.weight ?? 0);
    return heavier ? [?weight, ?reps] : [?reps, ?weight];
  }

  Iterable<StoredBlock> _blocksOf(String changeId) =>
      _data.blocks.where((b) => b.changes.any((c) => c.id == changeId));

  // --- conflicts -------------------------------------------------------------------------------------------------

  /// "Usar … mesmo assim": writes over the number found on the server, which becomes what an undo goes back to. False
  /// when there is nothing to write over ([ProgressionJob.canOverwrite]).
  Future<bool> overwriteConflict(String changeId) async {
    await _loaded;
    final jobs = [..._data.jobs.where((j) => j.changeId == changeId && j.inConflict)];
    if (!_active ||
        jobs.isEmpty ||
        jobs.any((j) => !j.canOverwrite) ||
        _anyTooNew(_blocksOf(changeId))) {
      return false;
    }
    // His number shows again, and those waiting behind it
    _reverts.removeWhere((r) => jobs.any((j) => j.entryId == r.entryId));
    var data = _data;
    for (final job in jobs) {
      final block = data.blockOf(job.entryId, job.exerciseId);
      final change = block?.changes.firstWhereOrNull((c) => c.id == changeId);
      final found = {
        for (final r in job.rows)
          if (r.state == RowState.conflict && r.found != null) r.field.name: r.found,
      };
      if (block != null && change != null && !job.undo) {
        data = data.withBlock(
          job.entryId,
          job.routineId,
          // Found reps that no change knows were edited outside Freya: the new start, before they become this one's,
          // but never above the plan's
          (block.knowsReps(found['reps'] ?? change.now.reps, job.routineId)
                  ? block
                  : block.withValue('start_reps', math.min(found['reps']!, change.now.reps!)))
              .replace(change.withBefore(found)),
        );
      }
      data = data.withJob(
        job.copyWith(
          rows: [
            for (final r in job.rows)
              if (r.state == RowState.conflict)
                r.copyWith(oldValue: r.found, state: RowState.waiting)
              else
                r,
          ],
        ),
      );
    }
    await _set(data);
    unawaited(send());
    return true;
  }

  /// Leaves the number found on the server. What this change had already written is put back, also in the other entry of
  /// an exercise the plan splits in two.
  Future<void> dismissConflict(String changeId) async {
    await _loaded;
    if (!_active || _anyTooNew(_blocksOf(changeId))) {
      return;
    }
    var data = _data;
    for (final job in _data.jobs.where(
      (j) => j.changeId == changeId && j.inConflict,
    )) {
      // The routine in memory is back already; what waited behind it shows again, and stays once it is sent
      _reverts.removeWhere((r) => r.entryId == job.entryId);
      final block = data.blockOf(job.entryId, job.exerciseId);
      final change = block?.changes.firstWhereOrNull((c) => c.id == changeId);
      if (block != null && change != null) {
        data = data.withBlock(
          job.entryId,
          job.routineId,
          block.replace(change.undo()),
        );
      }
      _answered[job.entryId] = _asked[job.entryId];
      final written = [
        for (final r in job.rows.reversed)
          if (r.tried && r.state != RowState.conflict) r.reversed(),
      ];
      data = data.withJobs([
        for (final j in data.jobs)
          if (!identical(j, job))
            j
          else if (!job.undo && (written.isNotEmpty || job.blockTried))
            ProgressionJob(
              entryId: job.entryId,
              exerciseId: job.exerciseId,
              routineId: job.routineId,
              changeId: changeId,
              undo: true,
              rows: written,
            ),
      ]);
    }
    await _set(data);
    await _undoOtherHalves();
    unawaited(send());
  }

  /// The server refused to take a change back: what it has stays. The history says undone, but the plan's number counts.
  Future<void> leaveRefusedUndo(String changeId) async {
    await _loaded;
    if (!_active) {
      return;
    }
    final left = [
      for (final j in _data.jobs)
        if (j.changeId == changeId && j.undo && _isRefused(j)) j,
    ];
    for (final job in left) {
      _reverts.add(
        job.copyWith(
          rows: [
            for (final r in job.rows)
              if (r.state != RowState.sent) r.reversed(),
          ],
        ),
      );
    }
    _refused.removeWhere((r) => left.any((j) => r.sameWork(j)));
    await _set(
      _data.withJobs([
        for (final j in _data.jobs)
          if (!left.contains(j)) j,
      ]),
    );
    unawaited(send());
  }

  /// A change dismissed in one of its two entries goes from the other too, once no later one stands on it there.
  Future<void> _undoOtherHalves() async {
    bool more;
    do {
      final undone = {
        for (final b in _data.blocks)
          for (final c in b.changes)
            if (c.undone) c.id,
      };
      final half = _data.blocks.map((b) => _standing(b)?.id).firstWhereOrNull(undone.contains);
      more = half != null && await undo(half);
    } while (more);
  }

  // --- a full load of a routine ----------------------------------------------------------------------------------

  /// Joins the server's blocks with the phone's copies. Only a full, successful load gets here, so an entry that isn't
  /// in it is really gone.
  Future<void> _onLoaded(int routineId, Map<int, PlanEntry> plan) async {
    // Before the first await: these must not touch the fresh plan
    _reverts.removeWhere((j) => j.routineId == routineId);
    final owner = _owner;
    await _loaded;
    if (!_active || _owner != owner) {
      return;
    }
    var data = _data;
    for (final b in _data.blocks.where((b) => b.routineId == routineId)) {
      final e = plan[b.entryId];
      if (e == null || e.exerciseId != b.exerciseId && !_tooNew(e)) {
        data = data.withoutEntry(b.entryId);
      }
    }
    for (final e in plan.values) {
      try {
        final server = ProgressionBlock.read(e.config, e.exerciseId);
        final phone = data.blockOf(e.id, e.exerciseId);
        // An entry with something waiting is joined when it is sent
        if (_tooNew(e) || data.jobsOf(e.id).isNotEmpty || (server == null && phone == null)) {
          continue;
        }
        final joined = server == null || phone == null
            ? (server ?? phone!)
            : ProgressionBlock.merge(server, phone);
        if (!joined.sameAs(phone)) {
          data = data.withBlock(e.id, routineId, joined);
        }
        // Reps or units edited outside Freya are only stored after a fresh look: this load can be older than what was
        // just sent
        final planEdited = !identical(joined.following(e, settled: true), joined);
        if (joined.sameAs(server) && !planEdited) {
          _repaired.remove(e.id);
        } else if (_writable(e.config) && _repaired.add(e.id)) {
          data = data.withJobs([
            ...data.jobs,
            ProgressionJob(
              entryId: e.id,
              exerciseId: e.exerciseId,
              routineId: routineId,
            ),
          ]);
        }
      } catch (e) {
        // One broken block doesn't stop the others
        _logger.warning('stored block not joined (${e.runtimeType})');
      }
    }
    if (!identical(data, _data)) {
      await _set(data);
    }
    unawaited(send());
  }

  /// Something other than an object in `config` isn't ours to replace.
  static bool _writable(Object? config) => config == null || config is Map<String, dynamic>;

  // --- sending ---------------------------------------------------------------------------------------------------

  /// Sends what is waiting, one job after the other. Never throws; a failed job stays and is tried again when the
  /// network returns, a routine loads, or after two minutes.
  Future<void> send() {
    if (_sending case final running?) {
      _sendAgain = true;
      return running;
    }
    return _sending = _sendAll().whenComplete(() {
      _sending = null;
      if (_sendAgain && !_disposed) {
        _sendAgain = false;
        unawaited(send());
      } else if (_data.jobs.isNotEmpty) {
        // Whatever is left is no longer being sent
        _publish();
      }
    });
  }

  /// The server answered no: asking again soon changes nothing. An expired session, a timeout or too many requests isn't
  /// one.
  static bool _isRefusal(int? status) =>
      status != null && status >= 400 && status < 500 && !const {401, 408, 429}.contains(status);

  Future<void> _sendAll() async {
    await _loaded;
    final owner = _owner;
    if (!_active || owner == null || _data.jobs.isEmpty || !_ref.read(networkStatusProvider)) {
      return;
    }
    _retry?.cancel();
    final changed = <int>{};
    final before = _data.jobs;
    final blocked = <int>{};
    var failed = false;
    var held = false;
    for (final job in _data.jobs) {
      // A later change of the same entry stands on the earlier one
      if (job.inConflict || blocked.contains(job.entryId)) {
        blocked.add(job.entryId);
        continue;
      }
      try {
        await _sendJob(owner, job);
        changed.add(job.routineId);
        _refused.removeWhere((r) => r.sameWork(job));
        if (_data.jobsOf(job.entryId).any((j) => j.inConflict)) {
          blocked.add(job.entryId);
        }
      } on _Stopped {
        blocked.add(job.entryId);
        _sendAgain = _owner == owner;
      } on _TooNew {
        // Waits for the app's update; asked again with the next load
        held = true;
        blocked.add(job.entryId);
      } catch (e) {
        if (_disposed || _owner != owner) {
          return;
        }
        // Type and status only: the message can quote the request
        final status = e is WgerHttpException ? e.statusCode : null;
        _logger.info(
          'target not sent (${e.runtimeType}${status == null ? '' : ' $status'})',
        );
        blocked.add(job.entryId);
        if (status == 404 && _routineDeleted(job.routineId)) {
          await _set(_data.withoutEntry(job.entryId));
        } else if (_isRefusal(status)) {
          if (!_isRefused(job)) {
            _refused.add(job);
          }
        } else {
          failed = true;
        }
      }
      if (_disposed || _owner != owner) {
        return;
      }
    }
    _failing = failed || held;
    if (failed) {
      _retry = Timer(_retryAfter, () => unawaited(send()));
    }
    for (final id in changed) {
      try {
        // The first can be a load that started before the write and still shows the old number
        final routines = _ref.read(routinesRiverpodProvider.notifier);
        if (_showsOld(await routines.fetchAndSetRoutineFull(id), before) &&
            !_disposed &&
            _owner == owner) {
          await routines.fetchAndSetRoutineFull(id);
        }
      } catch (e) {
        _logger.fine('routine not reloaded (${e.runtimeType})');
      }
      if (_disposed || _owner != owner) {
        return;
      }
    }
  }

  /// Whether [routine] still has a number that a finished one of [jobs] replaced. The structure and the days are separate
  /// requests, so one can be older than the other.
  bool _showsOld(Routine routine, List<ProgressionJob> jobs) {
    final plan = freyaPlanOf(routine);
    final sets = [
      for (final day in [...routine.dayData, ...routine.dayDataGym])
        for (final slot in day.slots) ...slot.setConfigs,
    ];
    return jobs.any((j) {
      final entry = plan[j.entryId];
      return entry != null &&
          _data.jobsOf(j.entryId).isEmpty &&
          j.rows.any((r) {
            final weight = r.field == ProgressionField.weight;
            final rounding = weight ? entry.weightRounding : entry.repsRounding;
            final old = freyaServerRound(r.oldValue, rounding);
            return freyaSameNumber(weight ? entry.weight : entry.reps, r.oldValue) ||
                !freyaSameNumber(old, freyaServerRound(r.newValue, rounding)) &&
                    sets.any(
                      (s) =>
                          s.slotEntryId == j.entryId &&
                          freyaSameNumber(weight ? s.weight : s.repetitions, old),
                    );
          });
    });
  }

  /// The synced list has no such routine either, so the server's 404 isn't a hiccup.
  bool _routineDeleted(int id) {
    final routines = _ref.read(routinesRiverpodProvider).value;
    return routines != null && routines.findByIdOrNull(id) == null;
  }

  /// The job as it is now, or [_Stopped] when the account changed or the change was undone meanwhile.
  ProgressionJob _current(String owner, ProgressionJob job) {
    final now = _disposed || _owner != owner
        ? null
        : _data.jobs.firstWhereOrNull((j) => j.sameWork(job));
    return now ?? (throw const _Stopped());
  }

  Future<void> _sendJob(String owner, ProgressionJob sent) async {
    final repo = _ref.read(freyaProgressionRepositoryProvider);
    final plan = await repo.loadPlan(sent.routineId);
    var job = _current(owner, sent);
    final entry = plan[job.entryId];
    if (entry != null && _tooNew(entry)) {
      throw const _TooNew();
    }
    if (entry == null || entry.exerciseId != job.exerciseId) {
      await _set(_data.withoutEntry(job.entryId));
      return;
    }

    // Both numbers are read before either is written
    if (job.rows.isNotEmpty) {
      job = job.copyWith(rows: [for (final r in job.rows) _checked(r, entry)]);
      if (job.inConflict) {
        // The routine in memory still shows this target and those waiting behind it, and the reload can fail: back one
        // by one, the newest first
        final waiting = _data.jobsOf(job.entryId).skipWhile((j) => !j.sameWork(job)).skip(1);
        for (final j in [...waiting.toList().reversed, job]) {
          _reverts.add(
            j.copyWith(
              rows: [
                for (final r in j.rows)
                  if (r.state != RowState.sent) r.toPlan(),
              ],
            ),
          );
        }
      }
      await _set(_data.withJob(job));
      if (job.inConflict) {
        return;
      }
    }

    job = _current(owner, job);
    final phone = _data.blockOf(job.entryId, job.exerciseId);
    final server = ProgressionBlock.read(entry.config, entry.exerciseId);
    if (phone != null && _writable(entry.config)) {
      var block = server == null ? phone : ProgressionBlock.merge(server, phone);
      block = block.following(entry, settled: _settled(job.entryId));
      if (!block.sameAs(phone)) {
        await _set(_data.withBlock(job.entryId, job.routineId, block));
      }
      if (!block.sameAs(server)) {
        // The block carries every waiting change of the entry, not only this one
        job = _current(owner, job).copyWith(blockTried: true);
        await _set(
          _data.withJobs([
            for (final j in _data.jobs)
              if (j.entryId == job.entryId) j.copyWith(blockTried: true) else j,
          ]),
        );
        _current(owner, job);
        await repo.writeConfig(job.entryId, {
          ...?entry.config as Map<String, dynamic>?,
          freyaConfigKey: block.json,
        });
      }
    }

    for (var i = 0; i < job.rows.length; i++) {
      if (job.rows[i].state == RowState.sent) {
        continue;
      }
      job = await _setRow(owner, job, i, (r) => r.copyWith(tried: true));
      final row = job.rows[i];
      await repo.writeNumber(row.field, row.configId, row.newValue);
      job = await _setRow(
        owner,
        job,
        i,
        (r) => r.copyWith(state: RowState.sent),
      );
    }
    _current(owner, job);
    await _set(_data.withJobs(_data.jobs.where((j) => !j.sameWork(job))));
  }

  Future<ProgressionJob> _setRow(
    String owner,
    ProgressionJob job,
    int i,
    ProgressionRow Function(ProgressionRow) change,
  ) async {
    final now = _current(owner, job);
    final next = now.copyWith(
      rows: [
        for (final (k, r) in now.rows.indexed)
          if (k == i) change(r) else r,
      ],
    );
    await _set(_data.withJob(next));
    return _current(owner, next);
  }

  /// The server's number decides: already the new one (a lost reply), still the old one, or changed elsewhere.
  static ProgressionRow _checked(ProgressionRow r, PlanEntry e) {
    final weight = r.field == ProgressionField.weight;
    final now = weight ? e.weight : e.reps;
    final sameConfig = (weight ? e.weightConfigId : e.repsConfigId) == r.configId;
    if (e.plain && sameConfig && freyaSameNumber(now, r.newValue)) {
      return r.copyWith(state: RowState.sent);
    }
    return e.plain && sameConfig && freyaSameNumber(now, r.oldValue)
        ? r.copyWith(state: RowState.waiting)
        : r.copyWith(
            state: RowState.conflict,
            configId: weight ? e.weightConfigId : e.repsConfigId,
            found: e.plain ? now : null,
          );
  }
}
