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

// Freya (lamaral fork) — health runbooks/freya-phone-watch-interaction-REVIEW.md §4.2 (Together) and rank 9, step 3b:
// gym mode drives the watch. At gym mode's start (opted in, signed in) the phone opens the watch app
// (`startWatchApp`), sends `live` on every change (with the application-context backup) and answers the watch's
// `status` and `cmd` with a new `live`; the watch's commands and the phone's own taps share one queue
// (commands.dart). At the finish it sends `end` by message, by queue and in the context. Off until the watch's follow
// mode (step 3c, [freyaTogetherProvider]).

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' as ps;
import 'package:wger/core/consts.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart'
    show REST_EXTENSION;
import 'package:wger/features/routines/notifications/workout_notification_controller.dart'
    show gymModeVisibleProvider;
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/strings.dart';

final _logger = Logger('FreyaGymLink');

/// Whether gym mode leads the watch (Together). Off until the watch's follow mode (step 3c): the watch of today
/// starts a Watch alone workout on `startWatchApp`, has no handler for `live`, and drops an application context with
/// more than one key, so nothing here may reach it before then. Step 3c turns it on together with the watch side.
final freyaTogetherProvider = Provider<bool>((ref) => false);

/// Where the link stands, for gym mode's chip.
enum FreyaLinkState {
  /// No Together session (gym mode closed, not opted in, or Together off).
  off,

  /// The watch app was asked to follow; no `live` from it yet.
  starting,

  /// The watch answered with this session's `live`: "Relógio acompanhando".
  following,

  /// The watch answered with another session's `live`: its own workout runs ("Treino em andamento no relógio"),
  /// and the phone stops sending (§4.2 "A workout started on both").
  watchBusy,

  /// The watch didn't start or doesn't answer: Phone alone. The phone's own rest alerts work as always.
  alone,
}

class FreyaLinkStateNotifier extends Notifier<FreyaLinkState> {
  @override
  FreyaLinkState build() => FreyaLinkState.off;

  void set(FreyaLinkState s) => state = s;
}

final freyaLinkStateProvider = NotifierProvider<FreyaLinkStateNotifier, FreyaLinkState>(
  FreyaLinkStateNotifier.new,
);

/// The running Together session's command handler, for gym mode's own writes (80_watch hook in `logCurrentSet`).
class FreyaLinkQueueNotifier extends Notifier<WatchCommandHandler?> {
  @override
  WatchCommandHandler? build() => null;

  void set(WatchCommandHandler? h) => state = h;
}

final freyaLinkQueueProvider = NotifierProvider<FreyaLinkQueueNotifier, WatchCommandHandler?>(
  FreyaLinkQueueNotifier.new,
);

/// Gym mode's own write of the set on [pageKey] ([write] adds or updates [log], as upstream does): while a Together
/// session runs, on its queue with the watch's commands, so a set logged on both devices stays one row.
Future<void> freyaLinkWrite(
  Ref ref,
  String pageKey,
  Log log,
  Future<void> Function() write,
) {
  final handler = ref.read(freyaLinkQueueProvider);
  final setKey = watchLinkSetKey(pageKey);
  if (handler == null || setKey == null) {
    return write();
  }
  return handler.phoneWrite(setKey, log, write);
}

/// What a Together session needs besides gym state: the signed-in account and the link's files and database.
@immutable
class FreyaLinkBackend {
  const FreyaLinkBackend({
    required this.owner,
    required this.ledger,
    required this.paths,
    required this.repo,
    required this.ensureSession,
  });

  final String owner;
  final WatchLedger ledger;
  final WatchPaths paths;
  final WorkoutLogRepository repo;

  /// Creates the workout session row if it doesn't exist yet (before the session's first set).
  final Future<void> Function(WorkoutSession session) ensureSession;
}

/// The backend when Together may run (iOS, signed in, opted in), else null.
final freyaLinkBackendProvider = Provider<Future<FreyaLinkBackend?> Function()>((ref) {
  return () async {
    final sync = ref.read(freyaWatchSyncProvider);
    final owner = sync.owner;
    if (!sync.platformSupported || owner == null || !sync.optedIn) {
      return null;
    }
    final importer = await sync.importer();
    return FreyaLinkBackend(
      owner: owner,
      ledger: importer.ledger,
      paths: await ref.read(freyaWatchPathsProvider.future),
      repo: ref.read(workoutLogRepositoryProvider),
      ensureSession: (s) async {
        final db = ref.read(driftPowerSyncDatabase);
        final known = await (db.select(
          db.workoutSessionTable,
        )..where((t) => t.id.equals(s.id!))).getSingleOrNull();
        if (known == null) {
          await ref.read(workoutSessionRepositoryProvider).addLocalDrift(s);
        }
      },
    );
  };
});

/// The plan of each set of the workout by its link key, as gym mode logs it (`Log.fromSetConfigData`).
Map<String, WatchSetPlan> freyaLinkPlan(GymModeState s) {
  final out = <String, WatchSetPlan>{};
  for (final page in s.pages.expand((p) => p.slotPages)) {
    final key = watchLinkSetKey(page.key);
    final config = page.setConfigData;
    if (page.type != SlotPageType.log || key == null || config == null) {
      continue;
    }
    final draft = Log.fromSetConfigData(config, routineId: s.routine.id, iteration: s.iteration);
    out[key] = WatchSetPlan(
      slotEntryId: config.slotEntryId,
      exerciseId: config.exerciseId,
      routineId: s.routine.id,
      iteration: s.iteration,
      repetitionsUnitId: draft.repetitionsUnitId ?? REP_UNIT_REPETITIONS_ID,
      weightUnitId: draft.weightUnitId ?? WEIGHT_UNIT_KG,
      repetitionsTarget: draft.repetitionsTarget,
      weightTarget: draft.weightTarget,
      rirTarget: draft.rirTarget,
      dayId: s.dayId,
    );
  }
  return out;
}

/// The rows gym mode already logged in this workout, by link key (a watch log of one of them updates it).
Map<String, String> freyaLinkPhoneRows(GymModeState s) => {
  for (final MapEntry(:key, :value) in s.progress.entries)
    if (watchLinkSetKey(key) case final k? when value.done && value.loggedEntry?.id != null)
      k: value.loggedEntry!.id!,
};

num? _linkValue(num? v) => v != null && v.isFinite && v >= 0 && v <= 100000 ? v : null;

/// 2020-09-13 … 2100-01-01 in ms (PROTOCOL §8).
bool _linkInstant(int ms) => ms >= 1600000000000 && ms <= 4102444800000;

/// The `live` for gym state [s] (PROTOCOL §8), or null when [s] can't be named on the link (no routine id).
WatchLinkLive? freyaLive(
  GymModeState s, {
  required String owner,
  required String sessionId,
  required int lastSeq,
}) {
  final routineId = s.routine.id;
  if (!s.isInitialized || routineId == null || routineId < 1 || s.dayId < 1 || s.iteration < 1) {
    return null;
  }
  // On a log page that set; on a rest or an overview, or on the start page, the set that comes next.
  final page = s.getSlotEntryPageByIndex();
  final current = page?.type == SlotPageType.log ? page : s.getNextLogPage(s.currentPage);
  final setKey = current == null ? null : watchLinkSetKey(current.key);
  final config = current?.setConfigData;
  final shown =
      (current == null ? null : s.progressOf(current.key).loggedEntry) ??
      (config == null ? null : Log.fromSetConfigData(config));
  final rest = s.freyaRest;
  final done = [
    for (final MapEntry(:key, :value) in s.progress.entries)
      if (watchLinkSetKey(key) case final k? when value.done) k,
  ];
  return WatchLinkLive(
    owner: owner,
    sessionId: sessionId,
    routineId: routineId,
    dayId: s.dayId,
    iteration: s.iteration,
    setKey: setKey,
    draft: setKey == null || shown == null
        ? null
        : WatchLinkValues(
            reps: _linkValue(shown.repetitions),
            weight: _linkValue(shown.weight),
            rir: _linkValue(shown.rir),
          ),
    canLog: true,
    rest: rest == null || !_linkInstant(rest.endsAtMillis)
        ? null
        : WatchLinkRest(endsAt: rest.endsAtMillis, total: rest.total.inSeconds.clamp(0, 3600)),
    paused: false,
    phase: s.pages.any((p) => p.type == PageType.session && p.pageIndex == s.currentPage)
        ? WatchLinkPhase.endPrompt
        : WatchLinkPhase.active,
    done: done.take(500).toList(),
    lastSeq: lastSeq,
    unsent: 0,
  );
}

/// The link session of a workout, saved with it so a restart mid-workout keeps naming it the same.
const freyaLinkSessionKey = 'freya_link_session';

Future<String?> _loadLinkSession(DateTime workoutStart) async {
  try {
    final raw = await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);
    if (raw == null) {
      return null;
    }
    final m = jsonDecode(raw) as Map<String, Object?>;
    return DateTime.parse(m['workoutStart']! as String).isAtSameMomentAs(workoutStart)
        ? m['sessionId']! as String
        : null;
  } catch (e) {
    _logger.fine('link session unreadable (${e.runtimeType})');
    return null;
  }
}

Future<void> _saveLinkSession(DateTime workoutStart, String? sessionId) async {
  try {
    final prefs = PreferenceHelper.asyncPref;
    await (sessionId == null
        ? prefs.remove(freyaLinkSessionKey)
        : prefs.setString(
            freyaLinkSessionKey,
            jsonEncode({
              'workoutStart': workoutStart.toUtc().toIso8601String(),
              'sessionId': sessionId,
            }),
          ));
  } catch (e) {
    _logger.warning('link session not saved (${e.runtimeType})');
  }
}

class _Session {
  _Session(this.id, this.workoutStart, this.handler, this.backend, this.plan);

  final String id;
  final DateTime workoutStart;
  final WatchCommandHandler handler;
  final FreyaLinkBackend backend;
  Map<String, WatchSetPlan> plan;
}

/// Gym mode's side of Together (health review §4.2): one session per workout, from gym mode's start to its finish.
class FreyaGymLink implements WatchLinkGym {
  FreyaGymLink(
    this._ref, {
    this.resendEvery = const Duration(seconds: 5),
    this.resendTries = 12,
  });

  final Ref _ref;

  /// §4.2 "Delivery, not ownership": a `live` the watch didn't get is sent again this often, this many times, unless
  /// a newer one replaced it.
  final Duration resendEvery;
  final int resendTries;

  _Session? _session;
  bool _opening = false;
  bool _started = false;
  String? _lastLive;
  Timer? _resend;
  StreamSubscription<void>? _commands;

  FreyaWatchChannel get _channel => _ref.read(freyaWatchChannelProvider);

  GymStateNotifier get _gym => _ref.read(gymStateProvider.notifier);

  GymModeState get _state => _ref.read(gymStateProvider);

  FreyaLinkState get _status => _ref.read(freyaLinkStateProvider);

  void _setStatus(FreyaLinkState s) => _ref.read(freyaLinkStateProvider.notifier).set(s);

  void start() {
    if (_started || !_ref.read(freyaTogetherProvider)) {
      return;
    }
    _started = true;
    _ref.listen(gymStateProvider, (_, s) => _onGym(s), fireImmediately: true);
    _ref.listen(gymModeVisibleProvider, (_, _) => _onGym(_state));
    _commands = _channel.commandsChanged.listen((_) => unawaited(drain()));
  }

  void dispose() {
    _resend?.cancel();
    unawaited(_commands?.cancel());
  }

  void _onGym(GymModeState s) {
    final session = _session;
    if (session == null) {
      if (!_opening && s.isInitialized && _ref.read(gymModeVisibleProvider)) {
        unawaited(_open(s));
      }
      return;
    }
    if (!s.isInitialized || !s.workoutStart.isAtSameMomentAs(session.workoutStart)) {
      unawaited(_finish(session, s.isInitialized ? null : clock.now()));
      return;
    }
    final plan = freyaLinkPlan(s);
    if (!const MapEquality<String, WatchSetPlan>().equals(plan, session.plan)) {
      session.plan = plan;
      unawaited(
        session.handler
            .updatePlan(
              WatchLinkSession(sessionId: session.id, owner: session.backend.owner, sets: plan),
            )
            .catchError((Object e) => _logger.warning('link plan not updated (${e.runtimeType})')),
      );
    }
    _sendLive();
  }

  Future<void> _open(GymModeState started) async {
    _opening = true;
    try {
      final backend = await _ref.read(freyaLinkBackendProvider)();
      // Gym mode as it is now: sets restored or logged meanwhile count.
      final s = _state;
      if (backend == null ||
          !s.isInitialized ||
          !s.workoutStart.isAtSameMomentAs(started.workoutStart)) {
        return;
      }
      final logged = s.progress.values.map((p) => p.loggedEntry?.sessionId).nonNulls.firstOrNull;
      final id = logged ?? await _loadLinkSession(s.workoutStart) ?? ps.uuid.v7();
      await _saveLinkSession(s.workoutStart, id);
      final plan = freyaLinkPlan(s);
      final handler = await WatchCommandHandler.open(
        session: WatchLinkSession(sessionId: id, owner: backend.owner, sets: plan),
        gym: this,
        repo: backend.repo,
        ledger: backend.ledger,
        paths: backend.paths,
        phoneRows: freyaLinkPhoneRows(s),
        beforeNewRow: () => backend.ensureSession(
          WorkoutSession(
            id: id,
            routineId: s.routine.id,
            dayId: s.dayId,
            datetimeStart: s.workoutStart,
          ),
        ),
      );
      _session = _Session(id, s.workoutStart, handler, backend, plan);
      _ref.read(freyaLinkQueueProvider.notifier).set(handler);
      _channel.onLinkMessage(_onMessage);
      _setStatus(FreyaLinkState.starting);
      await drain();
      final result = await _channel.startWatchApp();
      if (_session?.id != id) {
        return;
      }
      if (result != WatchStartResult.started) {
        _logger.info('watch link: watch not started (${result.name}), phone alone');
        _setStatus(FreyaLinkState.alone);
        return;
      }
      _sendLive();
    } catch (e) {
      _logger.warning('watch link not opened (${e.runtimeType})');
    } finally {
      _opening = false;
    }
  }

  /// The workout ended ([endedAt]) or gave way to another one (null): the watch gets `end` by every road, and the
  /// session's late commands go to Revisar from now on.
  Future<void> _finish(_Session session, DateTime? endedAt) async {
    _session = null;
    _resend?.cancel();
    _lastLive = null;
    _ref.read(freyaLinkQueueProvider.notifier).set(null);
    _channel.onLinkMessage(null);
    final wasLinked = _status == FreyaLinkState.following || _status == FreyaLinkState.starting;
    _setStatus(FreyaLinkState.off);
    try {
      await session.handler.close();
      await _saveLinkSession(session.workoutStart, null);
      if (!wasLinked) {
        return;
      }
      final end = encodeWatchLink(
        WatchLinkEnd(sessionId: session.id, save: true, endedAt: endedAt ?? clock.now()),
      );
      await _channel.updateLinkContext(end: end);
      await _channel.transferEnd(end);
      await _channel.sendLink(end);
    } catch (e) {
      _logger.warning('watch link not closed cleanly (${e.runtimeType})');
    }
  }

  String? _liveJson() {
    final session = _session;
    if (session == null) {
      return null;
    }
    final live = freyaLive(
      _state,
      owner: session.backend.owner,
      sessionId: session.id,
      lastSeq: session.handler.lastSeq,
    );
    return live == null ? null : encodeWatchLink(live);
  }

  void _sendLive() {
    if (_status != FreyaLinkState.starting && _status != FreyaLinkState.following) {
      return;
    }
    final json = _liveJson();
    if (json == null || json == _lastLive) {
      return;
    }
    _lastLive = json;
    _resend?.cancel();
    unawaited(_channel.updateLinkContext(live: json));
    unawaited(_deliver(json, resendTries));
  }

  Future<void> _deliver(String json, int triesLeft) async {
    final r = await _channel.sendLink(json);
    if (json != _lastLive) {
      return; // a newer live went out meanwhile
    }
    final reply = r.reply;
    if (reply != null && _onReply(reply)) {
      return;
    }
    if (r.error == WatchLinkSendError.unavailable || triesLeft <= 1) {
      if (_status == FreyaLinkState.starting) {
        _logger.info('watch link: no answer, phone alone');
        _setStatus(FreyaLinkState.alone);
      }
      return;
    }
    _resend = Timer(resendEvery, () {
      if (json == _lastLive) {
        unawaited(_deliver(json, triesLeft - 1));
      }
    });
  }

  /// The watch's answer to a `live`. True once it is settled (delivered to a watch that follows, or one busy with
  /// its own workout); false to send again (no answer that counts, e.g. `idle` while follow mode starts).
  bool _onReply(String reply) {
    final session = _session;
    final m = parseWatchLink(reply).message;
    if (session == null || m is! WatchLinkLive) {
      return false;
    }
    if (m.sessionId == session.id) {
      _setStatus(FreyaLinkState.following);
    } else {
      _logger.info('watch link: the watch runs its own workout');
      _setStatus(FreyaLinkState.watchBusy);
    }
    return true;
  }

  /// A v2 message from the watch (`status`, a Together `cmd`): answered with this session's `live`.
  Future<String?> _onMessage(String json) async {
    final session = _session;
    final m = parseWatchLink(json).message;
    if (session == null) {
      if (m is WatchLinkCommand) {
        await _route(m);
      }
      return null;
    }
    if (m is WatchLinkCommand) {
      await _route(m);
    } else if (m is! WatchLinkStatus) {
      return null;
    }
    if (_session != session) {
      return null;
    }
    if (_status == FreyaLinkState.starting || _status == FreyaLinkState.alone) {
      _setStatus(FreyaLinkState.following);
    }
    final live = _liveJson();
    _lastLive = live;
    return live;
  }

  /// One watch command: this session's handler, or Revisar for a session no handler runs. False keeps a queued copy
  /// for the next drain (the handler's store is full).
  Future<bool> _route(WatchLinkCommand c) async {
    final session = _session;
    if (session != null && c.sessionId == session.id) {
      final out = await session.handler.handle(c);
      return out.every((o) => o.$2 != WatchCommandOutcome.full);
    }
    final backend = session?.backend ?? await _ref.read(freyaLinkBackendProvider)();
    if (backend == null) {
      return false;
    }
    await holdLateWatchCommand(
      ledger: backend.ledger,
      paths: backend.paths,
      owner: backend.owner,
      command: c,
      now: clock.now(),
    );
    return true;
  }

  bool _draining = false;

  /// The watch's queued commands (`cmd_inbox/`), oldest first.
  Future<void> drain() async {
    if (_draining) {
      return;
    }
    _draining = true;
    try {
      final backend = _session?.backend ?? await _ref.read(freyaLinkBackendProvider)();
      if (backend != null) {
        await drainQueuedWatchCommands(backend.paths, _route);
      }
    } catch (e) {
      _logger.warning('watch link: queued commands not drained (${e.runtimeType})');
    } finally {
      _draining = false;
    }
  }

  // WatchLinkGym: the watch's commands on gym mode.

  @override
  int? get restEndsAt => _state.freyaRest?.endsAtMillis;

  @override
  void skipRest() => _gym.skipRest();

  @override
  void addRest() => _gym.extendRest(REST_EXTENSION);

  @override
  void select(String setKey) {
    final i = _state.pageIndexOf('log:$setKey');
    if (i != null) {
      _gym.setCurrentPage(i);
    }
  }

  /// Gym mode has no pause of its own: the watch's pause stays on the watch.
  @override
  void setPaused(bool paused) {}

  /// As after the phone's own tap: the page is done with that row, the rest after it starts when the set was logged
  /// on the watch, and gym mode moves on when it shows that set.
  @override
  void logged(String setKey, Log row) {
    final key = 'log:$setKey';
    final page = _state.getSlotPageByKey(key);
    if (page == null) {
      return;
    }
    final now = clock.now();
    final at = row.date.isAfter(now) ? now : row.date;
    withClock(Clock.fixed(at), () => _gym.markSlotPageAsDone(key, isDone: true, log: row));
    if (_state.currentPage == page.pageIndex) {
      _gym.setCurrentPage(_state.getNextPageIndex(page.pageIndex));
    }
  }
}

final freyaGymLinkProvider = Provider<FreyaGymLink>((ref) {
  final link = FreyaGymLink(ref);
  ref.onDispose(link.dispose);
  link.start();
  return link;
});

/// Gym mode's chip: "Relógio acompanhando" while the watch follows, "Treino em andamento no relógio" while it runs
/// its own workout; nothing otherwise.
Widget freyaLinkChip(Widget child) => FreyaLinkChip(child: child);

class FreyaLinkChip extends ConsumerWidget {
  const FreyaLinkChip({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(freyaLinkStateProvider);
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    final text = switch (s) {
      FreyaLinkState.following => watchFollowing(pt),
      FreyaLinkState.watchBusy => watchSessionOpen(pt),
      _ => null,
    };
    if (text == null) {
      return child;
    }
    return Stack(
      children: [
        child,
        Positioned(
          top: 4,
          left: 0,
          right: 0,
          child: Center(
            child: Chip(
              key: const ValueKey('freya-link-chip'),
              avatar: Icon(
                s == FreyaLinkState.following ? Icons.watch : Icons.watch_off_outlined,
                size: 18,
              ),
              label: Text(text),
            ),
          ),
        ),
      ],
    );
  }
}
