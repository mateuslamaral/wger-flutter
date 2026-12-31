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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.3.5, §3.5 (Revisar)

import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:powersync/powersync.dart' as ps;
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/watch/strings.dart';

/// Duplicates: same exercise (and slot entry when both have one), same day, within ±10 min (plan §3.5).
const Duration watchDuplicateWindow = Duration(minutes: 10);

@immutable
class WatchLogLite {
  const WatchLogLite({
    required this.id,
    required this.exerciseId,
    required this.date,
    this.slotEntryId,
  });

  final String id;
  final int exerciseId;
  final int? slotEntryId;
  final DateTime date;
}

/// Pure: the (watch, phone) pairs that look like the same set. Never merges anything; pairs the user kept are left
/// out.
List<(WatchLogLite, WatchLogLite)> findWatchDuplicates(
  List<WatchLogLite> watchLogs,
  List<WatchLogLite> phoneLogs, {
  Set<(String, String)> kept = const {},
}) {
  final out = <(WatchLogLite, WatchLogLite)>[];
  for (final w in watchLogs) {
    for (final ph in phoneLogs) {
      if (ph.id == w.id || ph.exerciseId != w.exerciseId || kept.contains((w.id, ph.id))) {
        continue;
      }
      if (w.slotEntryId != null && ph.slotEntryId != null && w.slotEntryId != ph.slotEntryId) {
        continue;
      }
      final a = w.date.toLocal();
      final b = ph.date.toLocal();
      if (a.year != b.year || a.month != b.month || a.day != b.day) {
        continue;
      }
      if (a.difference(b).abs() <= watchDuplicateWindow) {
        out.add((w, ph));
      }
    }
  }
  return out;
}

sealed class WatchReviewItem {
  const WatchReviewItem();
}

/// Rejected by the server or held by a phone check.
final class WatchHeldItem extends WatchReviewItem {
  const WatchHeldItem(this.row, this.log, this.when, {this.rowExists = false});

  final WatchLedgerRow row;

  /// The held log (null for a session event or an unreadable payload).
  final WatchLogRec? log;
  final DateTime when;

  /// The watch's drift row still exists (e.g. a newer rev held by a check): copying would duplicate it.
  final bool rowExists;

  /// Only a set whose watch row is not in the diary can be copied to today's routine.
  bool get canCopy => log != null && !rowExists;
}

/// Files from a newer watch app, waiting in the inbox for a Freya update.
final class WatchNewerVersionItem extends WatchReviewItem {
  const WatchNewerVersionItem(this.count);

  final int count;
}

final class WatchQuarantineItem extends WatchReviewItem {
  const WatchQuarantineItem(this.fileName, this.receivedAt);

  final String fileName;
  final DateTime? receivedAt;
}

/// A set logged on the watch in a Together workout that reached the phone after the phone finished it (health review
/// §4.2, "Commands that arrive after the phone finished"). Nothing was written for it.
final class WatchLateCommandItem extends WatchReviewItem {
  const WatchLateCommandItem(
    this.held,
    this.setKey,
    this.values,
    this.plan, {
    this.older = const [],
    this.loggedAt,
  });

  /// The newest late edit of this set; [older] are earlier ones of the same set, which go with it.
  final WatchHeldCommand held;
  final List<WatchHeldCommand> older;

  /// Null when the payload can't be read now: shown, only Descartar.
  final String? setKey;
  final WatchLinkValues? values;

  /// The set as planned when the workout started; null when that plan is gone (then it can only be discarded).
  final WatchSetPlan? plan;

  /// When the watch logged it (the command's `at`).
  final DateTime? loggedAt;

  bool get canKeep => plan != null && values != null && setKey != null;
}

final class WatchDuplicateItem extends WatchReviewItem {
  const WatchDuplicateItem(this.watch, this.phone);

  final WatchLogLite watch;
  final WatchLogLite phone;
}

Future<WatchLogRec?> _payloadLog(WatchImporter imp, WatchLedgerRow row) async {
  final name = row.payload;
  if (name == null) {
    return null;
  }
  try {
    return parseWatchEvent(
      await File(p.join(imp.paths.imported.path, name)).readAsString(),
    ).event?.log;
  } on FileSystemException {
    return null;
  }
}

/// Watch logs of [owner] in drift vs phone logs of the same exercise (last 30 days).
Future<List<WatchDuplicateItem>> loadWatchDuplicates(WatchImporter imp, String owner) async {
  final db = imp.db;
  final cut = imp.now.subtract(watchMaxAge);
  final rows = await imp.ledger.rows(
    owner: owner,
    subject: WatchSubject.log,
    states: {WatchLedgerState.imported, WatchLedgerState.uploaded},
  );
  final ledgerIds = {for (final r in await imp.ledger.rows()) r.id};
  final kept = await imp.ledger.keptPairs();
  final out = <WatchDuplicateItem>[];
  for (final r in rows) {
    final w = await (db.select(
      db.workoutLogTable,
    )..where((t) => t.id.equals(r.id))).getSingleOrNull();
    if (w == null || w.date.isBefore(cut)) {
      continue;
    }
    final phones = await (db.select(
      db.workoutLogTable,
    )..where((t) => t.exerciseId.equals(w.exerciseId))).get();
    final watchLite = WatchLogLite(
      id: w.id!,
      exerciseId: w.exerciseId,
      slotEntryId: w.slotEntryId,
      date: w.date,
    );
    final phoneLite = [
      for (final ph in phones)
        if (ph.id != null && !ledgerIds.contains(ph.id))
          WatchLogLite(
            id: ph.id!,
            exerciseId: ph.exerciseId,
            slotEntryId: ph.slotEntryId,
            date: ph.date,
          ),
    ];
    for (final (a, b) in findWatchDuplicates([watchLite], phoneLite, kept: kept)) {
      out.add(WatchDuplicateItem(a, b));
    }
  }
  return out;
}

/// Everything `Revisar` lists for [owner].
Future<List<WatchReviewItem>> loadWatchReview(WatchImporter imp, String owner) async {
  final items = <WatchReviewItem>[];
  for (final r in await imp.ledger.rows(
    owner: owner,
    states: {WatchLedgerState.rejected, WatchLedgerState.review},
  )) {
    final isLog = r.subject == WatchSubject.log;
    final log = isLog ? await _payloadLog(imp, r) : null;
    items.add(
      WatchHeldItem(
        r,
        log,
        log?.date ?? r.firstSeen,
        rowExists: isLog && await imp.logExists(r.id),
      ),
    );
  }
  for (final f in await watchEventFiles(imp.paths.quarantine)) {
    final ms = watchFileMillis(p.basename(f.path));
    items.add(
      WatchQuarantineItem(
        p.basename(f.path),
        ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      ),
    );
  }
  items.addAll(await watchLateCommandItems(imp.ledger, imp.paths, owner));
  final newer = await imp.newerVersionCount(owner);
  if (newer > 0) {
    items.add(WatchNewerVersionItem(newer));
  }
  items.addAll(await loadWatchDuplicates(imp, owner));
  return items;
}

/// [owner]'s late watch sets waiting in Revisar: several late edits of one set are one item, its newest values (one
/// set → one row). A held row whose file is gone is dropped.
Future<List<WatchLateCommandItem>> watchLateCommandItems(
  WatchLedger ledger,
  WatchPaths paths,
  String owner,
) async {
  final out = <WatchLateCommandItem>[];
  final late = <String, (WatchHeldCommand, WatchHeldOk)>{};
  final older = <String, List<WatchHeldCommand>>{};
  for (final h in await ledger.heldCommands(owner)) {
    switch (await readHeldWatchCommand(paths, h)) {
      case WatchHeldMissing():
        // A row without its file (a crash before the file was written): nothing to show or keep.
        await dropHeldWatchCommand(ledger, paths, h);
      case WatchHeldUnreadable():
        out.add(WatchLateCommandItem(h, null, null, null));
      case final WatchHeldOk ok:
        final key = '${h.sessionId}|${ok.command.setKey}';
        final prev = late[key];
        if (prev == null || h.seq > prev.$1.seq) {
          if (prev != null) {
            (older[key] ??= []).add(prev.$1);
          }
          late[key] = (h, ok);
        } else {
          (older[key] ??= []).add(h);
        }
    }
  }
  for (final MapEntry(:key, value: (h, ok)) in late.entries) {
    out.add(
      WatchLateCommandItem(
        h,
        ok.command.setKey,
        ok.command.values,
        ok.plan,
        older: older[key] ?? const [],
        loggedAt: ok.command.loggedAt,
      ),
    );
  }
  return out;
}

// --- actions ----------------------------------------------------------------------------------------------------

/// `Copiar para a rotina de hoje`: the held set becomes a NEW phone log (new id) on today's session (created when
/// there is none), then the watch id is resolved and acked.
Future<void> watchActCopyToToday(WatchImporter imp, WatchHeldItem item) async {
  final l = item.log;
  // Re-checked at run time: never a second copy of a set already in the diary.
  if (l == null || await imp.logExists(item.row.id)) {
    return;
  }
  final db = imp.db;
  final now = clock.now();
  final routineKnown =
      await (db.select(
        db.routineTable,
      )..where((t) => t.id.equals(l.routineId))).getSingleOrNull() !=
      null;
  await db.transaction(() async {
    final local = now.toLocal();
    final dayStart = DateTime(local.year, local.month, local.day);
    final recent =
        await (db.select(db.workoutSessionTable)
              ..orderBy([(t) => OrderingTerm.desc(t.datetimeStart)])
              ..limit(20))
            .get();
    final today = recent.where((s) => !s.datetimeStart.toLocal().isBefore(dayStart)).firstOrNull;
    var sessionId = today?.id;
    if (sessionId == null) {
      final s = WorkoutSession(
        routineId: routineKnown ? l.routineId : null,
        datetimeStart: now,
      );
      final inserted = await db.into(db.workoutSessionTable).insertReturning(s.toCompanion());
      sessionId = inserted.id;
    }
    final log = Log(
      exerciseId: l.exerciseId,
      routineId: routineKnown ? l.routineId : null,
      sessionId: sessionId,
      repetitions: l.repetitions,
      repetitionsTarget: l.repetitionsTarget,
      repetitionsUnitId: l.repetitionsUnitId,
      weight: l.weight,
      weightTarget: l.weightTarget,
      weightUnitId: l.weightUnitId,
      rir: l.rir,
      rirTarget: l.rirTarget,
      date: now,
    );
    await db.into(db.workoutLogTable).insert(log.toCompanion());
  });
  await imp.resolve(item.row.id);
}

/// Late command `Manter`. When the phone already has a row for this set (the watch logged it live, this is a later
/// edit), that row takes the new values; otherwise a new row from the set's plan goes into the workout it belongs
/// to, or the session of that day, dated when the watch logged it.
Future<void> watchActKeepLateCommand(WatchImporter imp, WatchLateCommandItem item) =>
    watchKeepLateCommand(imp.db, imp.ledger, imp.paths, item);

/// [watchActKeepLateCommand] on the link's own database, ledger and files (gym_link.dart: a late `end` first keeps
/// its session's late sets).
Future<void> watchKeepLateCommand(
  DriftPowersyncDatabase db,
  WatchLedger ledger,
  WatchPaths paths,
  WatchLateCommandItem item,
) async {
  final plan = item.plan;
  final values = item.values;
  if (plan == null || values == null || item.setKey == null) {
    return;
  }
  final at = item.loggedAt ?? item.held.firstSeen;
  final known = await ledger.linkRow(item.held.sessionId, item.setKey!);
  await db.transaction(() async {
    final row = known == null
        ? null
        : await (db.select(db.workoutLogTable)..where((t) => t.id.equals(known))).getSingleOrNull();
    if (row != null) {
      await (db.update(db.workoutLogTable)..where((t) => t.id.equals(known!))).write(
        WorkoutLogTableCompanion(
          repetitions: Value(values.reps?.toDouble()),
          weight: Value(values.weight?.toDouble()),
          rir: Value(values.rir?.toDouble()),
          // The unit the watch logged it in, never converted (none sent: the row keeps its own).
          weightUnitId: values.weightUnit == null ? const Value.absent() : Value(values.weightUnit),
        ),
      );
      return;
    }
    final session = await (db.select(
      db.workoutSessionTable,
    )..where((t) => t.id.equals(item.held.sessionId))).getSingleOrNull();
    final routineId = plan.routineId == null ? null : await _routineIfKnown(db, plan.routineId!);
    final sessionId =
        session?.id ??
        await _sessionOfDay(db, at, routineId, routineId == null ? null : plan.dayId);
    // Recorded as this set's row (one set → one row): a later late edit of it updates this row.
    final id = known ?? ps.uuid.v7();
    await ledger.setLinkRow(item.held.sessionId, item.setKey!, id, clock.now());
    final log = plan.toLog(sessionId: sessionId, values: values, date: at)..id = id;
    if (routineId == null) {
      log.routineId = null;
    }
    await db.into(db.workoutLogTable).insert(log.toCompanion());
  });
  await _dropLate(ledger, paths, item);
}

Future<int?> _routineIfKnown(DriftPowersyncDatabase db, int routineId) async =>
    await (db.select(db.routineTable)..where((t) => t.id.equals(routineId))).getSingleOrNull() ==
        null
    ? null
    : routineId;

/// A session that started on [at]'s calendar day (local), preferring one of [routineId]; else a new one.
Future<String> _sessionOfDay(
  DriftPowersyncDatabase db,
  DateTime at,
  int? routineId,
  int? dayId,
) async {
  final local = at.toLocal();
  final dayStart = DateTime(local.year, local.month, local.day);
  final nextDay = DateTime(local.year, local.month, local.day + 1);
  // The start column has a converter, so the day is filtered here; Revisar is rare and the table small.
  final onDay = [
    for (final s in await (db.select(
      db.workoutSessionTable,
    )..orderBy([(t) => OrderingTerm.desc(t.datetimeStart)])).get())
      if (!s.datetimeStart.toLocal().isBefore(dayStart) &&
          s.datetimeStart.toLocal().isBefore(nextDay))
        s,
  ];
  final pick = onDay.where((s) => s.routineId == routineId).firstOrNull ?? onDay.firstOrNull;
  if (pick != null) {
    return pick.id!;
  }
  final created = await db
      .into(db.workoutSessionTable)
      .insertReturning(
        WorkoutSession(routineId: routineId, dayId: dayId, datetimeStart: at).toCompanion(),
      );
  return created.id!;
}

/// Resolved: exactly these seqs are done, so a later copy of one (the watch's queued copy) is a replay, never a
/// second item. An earlier seq still on its way is not decided on: it stays new and is held when it arrives.
Future<void> _dropLate(WatchLedger ledger, WatchPaths paths, WatchLateCommandItem item) async {
  final all = [item.held, ...item.older];
  await ledger.markLinkDone(
    item.held.sessionId,
    all.map((h) => h.seq),
    item.held.owner,
    clock.now(),
  );
  for (final h in all) {
    await dropHeldWatchCommand(ledger, paths, h);
  }
}

Future<void> watchActDiscardLateCommand(WatchImporter imp, WatchLateCommandItem item) =>
    _dropLate(imp.ledger, imp.paths, item);

Future<void> watchActDiscardQuarantine(WatchImporter imp, WatchQuarantineItem item) async {
  final f = File(p.join(imp.paths.quarantine.path, item.fileName));
  if (f.existsSync()) {
    await f.delete();
  }
}

Future<void> watchActKeepBoth(WatchImporter imp, WatchDuplicateItem d) =>
    imp.ledger.keepPair(d.watch.id, d.phone.id);

Future<void> watchActDeletePhone(WatchImporter imp, WatchDuplicateItem d) =>
    (imp.db.delete(imp.db.workoutLogTable)..where((t) => t.id.equals(d.phone.id))).go();

/// The watch row goes and its id becomes a tombstone (a resend is acked and skipped).
Future<void> watchActDeleteWatch(WatchImporter imp, WatchDuplicateItem d) async {
  await (imp.db.delete(imp.db.workoutLogTable)..where((t) => t.id.equals(d.watch.id))).go();
  await imp.resolve(d.watch.id, tombstone: true);
}

// --- screen ---------------------------------------------------------------------------------------------------

/// Settings → Freya → Apple Watch → `Revisar (n)`.
class WatchReviewScreen extends ConsumerStatefulWidget {
  const WatchReviewScreen({super.key});

  @override
  ConsumerState<WatchReviewScreen> createState() => _WatchReviewScreenState();
}

class _WatchReviewScreenState extends ConsumerState<WatchReviewScreen> {
  Future<List<WatchReviewItem>>? _items;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final sync = ref.read(freyaWatchSyncProvider);
    final owner = sync.owner;
    setState(() {
      _items = owner == null
          ? Future.value(const [])
          : sync.run((imp) => loadWatchReview(imp, owner));
    });
  }

  Future<void> _act(Future<void> Function(WatchImporter imp) action) async {
    final sync = ref.read(freyaWatchSyncProvider);
    await sync.run(action); // serialized with imports and confirmations
    await sync.refresh();
    if (mounted) {
      _reload();
    }
  }

  String _exerciseName(int id, bool pt) {
    final e = ref.read(exercisesProvider).value?.getByIdOrNull(id);
    final n = e?.getTranslation(pt ? 'pt' : 'en').name ?? '';
    return n.isEmpty ? '#$id' : n;
  }

  String _setText(WatchLogRec l) => _valuesText(l.repetitions, l.weight);

  String _valuesText(num? reps, num? weight) {
    String f(num? v) => v == null ? '–' : (v == v.roundToDouble() ? '${v.toInt()}' : '$v');
    return '${f(reps)} × ${f(weight)}';
  }

  @override
  Widget build(BuildContext context) {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    return Scaffold(
      appBar: AppBar(title: Text(watchReviewTitle(pt))),
      body: FutureBuilder<List<WatchReviewItem>>(
        future: _items,
        builder: (context, snap) {
          final items = snap.data;
          if (items == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (items.isEmpty) {
            return Center(child: Text(watchReviewEmpty(pt)));
          }
          return ListView(
            children: [
              for (final it in items) _tile(context, it, pt),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(watchNotMedical(pt), style: Theme.of(context).textTheme.bodySmall),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, WatchReviewItem it, bool pt) {
    switch (it) {
      case WatchHeldItem():
        final l = it.log;
        final detail = l == null
            ? watchWhen(it.when)
            : '${watchWhen(it.when)} · ${_exerciseName(l.exerciseId, pt)} · ${_setText(l)}';
        return Card(
          key: ValueKey('watch-review-${it.row.id}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                title: Text(watchHeldTitle(pt, it.row.state, it.row.reason)),
                subtitle: Text(detail),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  if (it.canCopy)
                    TextButton(
                      onPressed: () => unawaited(_act((imp) => watchActCopyToToday(imp, it))),
                      child: Text(watchCopyToToday(pt)),
                    ),
                  TextButton(
                    onPressed: () => unawaited(_act((imp) => imp.resolve(it.row.id))),
                    child: Text(watchDiscard(pt)),
                  ),
                ],
              ),
            ],
          ),
        );
      case WatchQuarantineItem():
        return Card(
          child: ListTile(
            title: Text(watchQuarantined(pt)),
            subtitle: it.receivedAt == null ? null : Text(watchWhen(it.receivedAt!)),
            trailing: TextButton(
              onPressed: () => unawaited(_act((imp) => watchActDiscardQuarantine(imp, it))),
              child: Text(watchDiscard(pt)),
            ),
          ),
        );
      case WatchNewerVersionItem():
        return Card(child: ListTile(title: Text(watchNewerVersion(pt, it.count))));
      case WatchLateCommandItem():
        final plan = it.plan;
        final values = it.values;
        final set = values == null ? watchUnreadable(pt) : _valuesText(values.reps, values.weight);
        final name = plan == null ? null : _exerciseName(plan.exerciseId, pt);
        return Card(
          key: ValueKey('watch-review-cmd-${it.held.sessionId}-${it.held.seq}'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                title: Text(watchLateCommandTitle(pt)),
                subtitle: Text([watchWhen(it.held.firstSeen), ?name, set].join(' · ')),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  if (it.canKeep)
                    TextButton(
                      onPressed: () => unawaited(_act((imp) => watchActKeepLateCommand(imp, it))),
                      child: Text(watchKeep(pt)),
                    ),
                  TextButton(
                    onPressed: () => unawaited(_act((imp) => watchActDiscardLateCommand(imp, it))),
                    child: Text(watchDiscard(pt)),
                  ),
                ],
              ),
            ],
          ),
        );
      case WatchDuplicateItem():
        final name = _exerciseName(it.watch.exerciseId, pt);
        return Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                title: Text(watchDuplicateTitle(pt)),
                subtitle: Text(
                  '$name · ${watchFromWatch(pt)} ${watchWhen(it.watch.date)} · '
                  '${watchFromPhone(pt)} ${watchWhen(it.phone.date)}',
                ),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => unawaited(_act((imp) => watchActKeepBoth(imp, it))),
                    child: Text(watchKeepBoth(pt)),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_act((imp) => watchActDeletePhone(imp, it))),
                    child: Text(watchDeletePhone(pt)),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_act((imp) => watchActDeleteWatch(imp, it))),
                    child: Text(watchDeleteWatch(pt)),
                  ),
                ],
              ),
            ],
          ),
        );
    }
  }
}
