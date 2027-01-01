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
// (commands.dart). At the finish it sends `end` by message, by queue and in the context. One switch
// ([freyaTogetherProvider]) gates it all; on since the switch PR.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:drift/drift.dart' hide Column, Table;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:powersync/powersync.dart' as ps;
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/json.dart';
import 'package:wger/core/keys.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/workout_progress.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart'
    show REST_EXTENSION;
import 'package:wger/features/routines/notifications/workout_notification_controller.dart'
    show gymModeVisibleProvider;
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_logs_repository.dart';
import 'package:wger/features/routines/providers/workout_session_repository.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_stored_workout.dart';
import 'package:wger/lamaral/gym_ui/freya_end_page.dart';
import 'package:wger/lamaral/surfaces.dart' show freyaGymQuietProvider;
import 'package:wger/lamaral/watch/added_exercises.dart' show freyaAddedExercisesKey;
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/commands.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/link_state.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/review.dart' show watchKeepLateCommand, watchLateCommandItems;
import 'package:wger/lamaral/watch/stored_rest.dart' show freyaStoredRestKey;
import 'package:wger/lamaral/watch/watch_follow.dart';

// The link's state moved to link_state.dart (the gym UI reads it); its users here keep importing it from the link.
export 'package:wger/lamaral/watch/link_state.dart';

final _logger = Logger('FreyaGymLink');

/// Whether gym mode leads the watch (Together). On since the switch PR (FOLLOW-PLAN.md, step 4 and part 2): the
/// watch app of this build follows. Turned back off, gym mode never reaches the watch and the link's context keys
/// leave it at the next launch (the way back for a build that must not link).
final freyaTogetherProvider = Provider<bool>((ref) => true);

/// The Together session's command handler, for gym mode's own writes (80_watch hook in `logCurrentSet`): null when
/// none runs, else a future that completes once the session is open (null when it didn't open).
class FreyaLinkQueueNotifier extends Notifier<Future<WatchCommandHandler?>?> {
  @override
  Future<WatchCommandHandler?>? build() => null;

  void set(Future<WatchCommandHandler?>? h) => state = h;
}

final freyaLinkQueueProvider =
    NotifierProvider<FreyaLinkQueueNotifier, Future<WatchCommandHandler?>?>(
      FreyaLinkQueueNotifier.new,
    );

/// The session id a link that is still opening has already chosen, with how to create its workout session row: a set
/// saved without the link after [freyaLinkOpenWait] joins that workout session instead of picking its own.
typedef FreyaLinkChosen = ({String id, Future<void> Function() ensureSession});

class FreyaLinkChosenNotifier extends Notifier<FreyaLinkChosen?> {
  @override
  FreyaLinkChosen? build() => null;

  void set(FreyaLinkChosen? c) => state = c;
}

final freyaLinkChosenProvider = NotifierProvider<FreyaLinkChosenNotifier, FreyaLinkChosen?>(
  FreyaLinkChosenNotifier.new,
);

/// The log page whose set gym mode's form (`gymLogProvider`) holds, and whether its values are in: a new set's form
/// first gets the plan's numbers, then (keep last values on) the ones last logged for the exercise. Until they are in,
/// the link sends no numbers for that set (80_watch WP sets it).
typedef FreyaLinkForm = ({String pageKey, bool loaded});

class FreyaLinkFormNotifier extends Notifier<FreyaLinkForm?> {
  @override
  FreyaLinkForm? build() => null;

  void set(FreyaLinkForm? f) => state = f;
}

final freyaLinkFormProvider = NotifierProvider<FreyaLinkFormNotifier, FreyaLinkForm?>(
  FreyaLinkFormNotifier.new,
);

/// Gym mode's form starts loading the set of [pageKey] (80_watch WP, before it is seeded).
void freyaLinkFormLoading(Ref ref, String pageKey) =>
    ref.read(freyaLinkFormProvider.notifier).set((pageKey: pageKey, loaded: false));

/// The form of [pageKey] has its values; nothing when the form moved to another set meanwhile.
void freyaLinkFormLoaded(Ref ref, String pageKey) {
  if (ref.read(freyaLinkFormProvider)?.pageKey == pageKey) {
    ref.read(freyaLinkFormProvider.notifier).set((pageKey: pageKey, loaded: true));
  }
}

/// The added exercises earlier workouts of the open link session already named (`x<id>` keys go on from there).
class FreyaLinkAddedBaseNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void set(int base) => state = base;
}

final freyaLinkAddedBaseProvider = NotifierProvider<FreyaLinkAddedBaseNotifier, int>(
  FreyaLinkAddedBaseNotifier.new,
);

/// How long a set logged while the link opens waits for it before it is saved without the link.
const freyaLinkOpenWait = Duration(seconds: 10);

/// Gym mode's own write of the set on [pageKey] ([add] inserts [log], [update] saves it, as upstream does): while a
/// Together session runs, on its queue with the watch's commands, so a set logged on both devices stays one row. A
/// set logged while the session opens waits for it. [wasDone]: the page already showed a logged set, so a [log]
/// without a row is another set ("Adicionar série").
Future<void> freyaLinkWrite(
  Ref ref,
  String pageKey,
  Log log, {
  required bool wasDone,
  required Future<void> Function() add,
  required Future<void> Function() update,
  Duration wait = freyaLinkOpenWait,
}) async {
  final pending = ref.read(freyaLinkQueueProvider);
  WatchCommandHandler? handler;
  if (pending != null && watchLinkSetKey(pageKey) != null) {
    try {
      handler = await pending.timeout(wait);
    } catch (e) {
      _logger.warning('watch link: not open in time, set saved without it (${e.runtimeType})');
      // The link already chose its workout session: the set joins it, so the workout isn't split in two.
      final chosen = ref.read(freyaLinkChosenProvider);
      if (chosen != null && log.id == null && log.sessionId == null) {
        try {
          await chosen.ensureSession();
          log.sessionId = chosen.id;
        } catch (e) {
          _logger.warning('watch link: its workout session not created (${e.runtimeType})');
        }
      }
    }
  }
  // Named once the link is open: an added exercise's key goes on from the session's earlier workouts.
  final setKey = watchLinkSetKey(pageKey, addedBase: ref.read(freyaLinkAddedBaseProvider));
  if (handler == null || setKey == null) {
    return log.id == null ? add() : update();
  }
  return handler.phoneWrite(setKey, log, extra: wasDone, add: add, update: update);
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
    required this.openSession,
  });

  final String owner;
  final WatchLedger ledger;
  final WatchPaths paths;
  final WorkoutLogRepository repo;

  /// Creates the workout session row if it doesn't exist yet (before the session's first set).
  final Future<void> Function(WorkoutSession session) ensureSession;

  /// The workout session a set of the routine logged at a time joins, as the app picks it (null: a new one).
  final Future<String?> Function(int? routineId, DateTime at) openSession;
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
      openSession: (routineId, at) => freyaOpenWorkoutSession(
        ref.read(driftPowerSyncDatabase),
        routineId: routineId,
        at: at,
      ),
    );
  };
});

/// The session a set of [routineId] logged at [at] joins, as `WorkoutLogRepository.addLocalDrift` picks it, without
/// creating one: a session that covers [at], else the latest still open one that started no more than
/// [sessionMaxDuration] before it.
Future<String?> freyaOpenWorkoutSession(
  DriftPowersyncDatabase db, {
  required int? routineId,
  required DateTime at,
}) async {
  final iso = dateToUtcIso8601(at);
  final covering =
      await (db.select(db.workoutSessionTable)
            ..where(
              (t) =>
                  t.routineId.equalsNullable(routineId) &
                  t.datetimeStart.isSmallerOrEqualValue(iso) &
                  t.datetimeEnd.isBiggerOrEqualValue(iso),
            )
            ..limit(1))
          .getSingleOrNull();
  if (covering != null) {
    return covering.id;
  }
  final windowStart = dateToUtcIso8601(at.subtract(sessionMaxDuration));
  final open =
      await (db.select(db.workoutSessionTable)
            ..where(
              (t) =>
                  t.routineId.equalsNullable(routineId) &
                  t.datetimeEnd.isNull() &
                  t.datetimeStart.isBiggerOrEqualValue(windowStart) &
                  t.datetimeStart.isSmallerOrEqualValue(iso),
            )
            ..orderBy([(t) => OrderingTerm.desc(t.datetimeStart)])
            ..limit(1))
          .getSingleOrNull();
  return open?.id;
}

/// Leaves gym mode as its end page does: the gym screen is popped, with anything shown above it. Only while gym mode
/// shows (the navigator can't be asked whether a route is there; without one this pops down to the first route).
void freyaLeaveGymMode(NavigatorState? nav) {
  if (nav == null) {
    return;
  }
  var gymPopped = false;
  nav.popUntil((route) {
    if (gymPopped || route.isFirst) {
      return true;
    }
    gymPopped = route.settings.name == GymModeScreen.routeName;
    return false;
  });
}

/// What the watch's end does outside gym state: leave gym mode. The app's global navigator; tests replace it.
typedef FreyaLinkUi = ({void Function() leaveGymMode});

final freyaLinkUiProvider = Provider<FreyaLinkUi>(
  (ref) => (leaveGymMode: () => freyaLeaveGymMode(navigatorKey.currentState)),
);

/// The signed-in account (its owner tag, null when signed out), whether it turned on `Usar o Apple Watch`, and
/// whether the app is known to be signed out (not just still loading the login).
typedef FreyaLinkAccount = ({String? owner, bool optedIn, bool signedOut});

/// The account as the watch link knows it now (WatchSync); a change is announced by `freyaWatchStatusProvider`.
final freyaLinkAccountProvider = Provider<FreyaLinkAccount Function()>((ref) {
  return () {
    final sync = ref.read(freyaWatchSyncProvider);
    return (owner: sync.owner, optedIn: sync.optedIn, signedOut: sync.signedOut);
  };
});

/// Registers what the confirmed logout runs before its wipe (WatchSync.beforeLogoutWipe).
final freyaLinkWipeHookProvider = Provider<void Function(Future<void> Function() hook)>((ref) {
  return (hook) => ref.read(freyaWatchSyncProvider).beforeLogoutWipe = hook;
});

/// The plan of each set of the workout by its link key, as gym mode logs it (`Log.fromSetConfigData`); an added
/// exercise's sets too (`x<id>:<n>`, with the slot entry gym mode lends them).
Map<String, WatchSetPlan> freyaLinkPlan(GymModeState s, {int addedBase = 0}) {
  final out = <String, WatchSetPlan>{};
  for (final page in s.pages.expand((p) => p.slotPages)) {
    final key = watchLinkSetKey(page.key, addedBase: addedBase);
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
Map<String, String> freyaLinkPhoneRows(GymModeState s, {int addedBase = 0}) => {
  for (final MapEntry(:key, :value) in s.progress.entries)
    if (watchLinkSetKey(key, addedBase: addedBase) case final k?
        when value.done && value.loggedEntry?.id != null)
      k: value.loggedEntry!.id!,
};

num? _linkValue(num? v) => v != null && v.isFinite && v >= 0 && v <= 100000 ? v : null;

int? _linkUnit(int? id) => id != null && id >= 1 && id <= 0x7fffffff ? id : null;

/// A set's values as the link carries them, with their unit.
WatchLinkValues freyaLinkValues(Log l) => WatchLinkValues(
  reps: _linkValue(l.repetitions),
  weight: _linkValue(l.weight),
  rir: _linkValue(l.rir),
  weightUnit: _linkUnit(l.weightUnitId),
);

/// How many done sets `live` carries the values of (the most recent).
const freyaLinkDoneValuesMax = 100;

/// A random `draftEpoch` (16 lowercase hex): a new one each time the phone's link opens.
String freyaLinkEpoch([math.Random? random]) {
  final r = random ?? math.Random.secure();
  return [for (var i = 0; i < 8; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// 2020-09-13 … 2100-01-01 in ms (PROTOCOL §8).
bool _linkInstant(int ms) => ms >= 1600000000000 && ms <= 4102444800000;

/// Whether gym mode leads the watch: past its start page, or a set done. On the start page with nothing done (gym
/// mode just opened, or waiting for "Começar treino") the link stays closed; a restore, a Dashboard or Continuar
/// entry that lands on a set, a swipe and "Começar treino" all lead.
bool freyaLinkLeads(GymModeState s) =>
    s.progress.values.any((p) => p.done) ||
    !s.pages.any((p) => p.type == PageType.start && p.pageIndex == s.currentPage);

final RegExp _controlChars = RegExp(r'[\x00-\x1f\x7f-\x9f]');

/// An exercise name as the link carries it: no control characters, at most 120 runes, null when empty.
String? freyaLinkExerciseName(String? name) {
  final clean = name?.replaceAll(_controlChars, ' ').trim();
  if (clean == null || clean.isEmpty) {
    return null;
  }
  final runes = clean.runes;
  return runes.length <= 120 ? clean : String.fromCharCodes(runes.take(120)).trimRight();
}

/// The `live` for gym state [s] (PROTOCOL §8), or null when [s] can't be named on the link (no routine id).
/// [sentAt]: when it is built (whole ms); [language]: the exercise name's language, as gym mode shows it.
/// Part 2: [form] is gym mode's form (its page and its values, when they are in): the shown set's `draft` is the
/// form's values when it holds that set, else its logged values, else none (never the plan's numbers). [draftEpoch],
/// [revs] and [edits] (by set key) name the phone's version of the shown set.
WatchLinkLive? freyaLive(
  GymModeState s, {
  required String owner,
  required String sessionId,
  required int lastSeq,
  required int sentAt,
  String language = 'en',
  int addedBase = 0,
  ({String pageKey, Log log})? form,
  String? draftEpoch,
  Map<String, int> revs = const {},
  Map<String, int> edits = const {},
}) {
  final routineId = s.routine.id;
  if (!s.isInitialized || routineId == null || routineId < 1 || s.dayId < 1 || s.iteration < 1) {
    return null;
  }
  // On a log page that set; on a rest or an overview, or on the start page, the set that comes next.
  final page = s.getSlotEntryPageByIndex();
  final current = page?.type == SlotPageType.log ? page : s.getNextLogPage(s.currentPage);
  final setKey = current == null ? null : watchLinkSetKey(current.key, addedBase: addedBase);
  final config = current?.setConfigData;
  final shown = current == null
      ? null
      : form != null && form.pageKey == current.key
      ? form.log
      : s.progressOf(current.key).loggedEntry;
  final rest = s.freyaRest;
  final done = [
    for (final MapEntry(:key, :value) in s.progress.entries)
      if (watchLinkSetKey(key, addedBase: addedBase) case final k? when value.done) k,
  ].take(500).toList();
  // The most recent logged sets' values (by the time they were logged), oldest first.
  final logged =
      [
        for (final MapEntry(:key, :value) in s.progress.entries)
          if (watchLinkSetKey(key, addedBase: addedBase) case final k?
              when value.done && value.loggedEntry != null && done.contains(k))
            (k, value.loggedEntry!),
      ].indexed.toList()..sort((a, b) {
        final byDate = a.$2.$2.date.compareTo(b.$2.$2.date);
        return byDate != 0 ? byDate : a.$1.compareTo(b.$1); // stable: gym mode's order on a tie
      });
  return WatchLinkLive(
    owner: owner,
    sessionId: sessionId,
    routineId: routineId,
    dayId: s.dayId,
    iteration: s.iteration,
    setKey: setKey,
    draft: setKey == null || shown == null ? null : freyaLinkValues(shown),
    canLog: true,
    rest: rest == null || !_linkInstant(rest.endsAtMillis)
        ? null
        : WatchLinkRest(endsAt: rest.endsAtMillis, total: rest.total.inSeconds.clamp(0, 3600)),
    paused: false,
    phase: s.pages.any((p) => p.type == PageType.session && p.pageIndex == s.currentPage)
        ? WatchLinkPhase.endPrompt
        : WatchLinkPhase.active,
    done: done,
    lastSeq: lastSeq,
    unsent: 0,
    workoutStart: s.workoutStart.millisecondsSinceEpoch,
    sentAt: sentAt,
    exercise: _exerciseName(config, language),
    draftEpoch: draftEpoch,
    draftRev: setKey == null ? 0 : math.min(revs[setKey] ?? 0, 1000000),
    watchEdit: setKey == null ? 0 : edits[setKey] ?? 0,
    doneValues: {
      for (final (_, (k, l)) in logged.skip(math.max(0, logged.length - freyaLinkDoneValuesMax)))
        k: freyaLinkValues(l),
    },
  );
}

String? _exerciseName(SetConfigData? config, String language) {
  if (config == null) {
    return null;
  }
  try {
    return freyaLinkExerciseName(config.exercise.getTranslation(language).name);
  } catch (e) {
    return null; // an exercise not hydrated yet: no name rather than no live
  }
}

/// The link session of a workout, saved with it so a restart mid-workout keeps naming it the same.
const freyaLinkSessionKey = 'freya_link_session';

Future<String?> _loadLinkSession(DateTime workoutStart) async =>
    (await _loadLinkSessionWithBase(workoutStart))?.id;

/// The saved session of the workout that started at [workoutStart], with the added exercises its earlier workouts
/// named (absent in what older builds saved: 0).
Future<({String id, int addedBase})?> _loadLinkSessionWithBase(DateTime workoutStart) async {
  try {
    final raw = await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);
    if (raw == null) {
      return null;
    }
    final m = jsonDecode(raw) as Map<String, Object?>;
    return DateTime.parse(m['workoutStart']! as String).isAtSameMomentAs(workoutStart)
        ? (id: m['sessionId']! as String, addedBase: (m['addedBase'] as int?) ?? 0)
        : null;
  } catch (e) {
    _logger.fine('link session unreadable (${e.runtimeType})');
    return null;
  }
}

/// Saves [sessionId] for the workout that started at [workoutStart]; null removes the saved one.
Future<void> _saveLinkSession(
  DateTime? workoutStart,
  String? sessionId, {
  int addedBase = 0,
}) async {
  try {
    final prefs = PreferenceHelper.asyncPref;
    await (sessionId == null || workoutStart == null
        ? prefs.remove(freyaLinkSessionKey)
        : prefs.setString(
            freyaLinkSessionKey,
            jsonEncode({
              'workoutStart': workoutStart.toUtc().toIso8601String(),
              'sessionId': sessionId,
              'addedBase': addedBase,
            }),
          ));
  } catch (e) {
    _logger.warning('link session not saved (${e.runtimeType})');
  }
}

/// Removes the saved session id when it is [sessionId]'s (another session may have saved its own meanwhile).
Future<void> _forgetLinkSession(String sessionId) async {
  try {
    final raw = await PreferenceHelper.asyncPref.getString(freyaLinkSessionKey);
    if (raw != null && (jsonDecode(raw) as Map<String, Object?>)['sessionId'] == sessionId) {
      await PreferenceHelper.asyncPref.remove(freyaLinkSessionKey);
    }
  } catch (e) {
    _logger.warning('link session not removed (${e.runtimeType})');
  }
}

class _Session {
  _Session(this.id, this.backend, this.plan, GymModeState s, {this.addedBase = 0})
    : epoch = freyaLinkEpoch() {
    see(s);
  }

  final String id;

  /// Part 2: the phone's version of each set's values, in memory (a restart makes a new [epoch], so the watch drops
  /// edits based on the old one). [revs]: raised only by the phone's own changes to a set; [edits]: the last watch
  /// edit applied to it; [formSeen]: the form's values of a set as last seen, so a change can be told.
  final String epoch;
  final revs = <String, int>{};
  final edits = <String, int>{};
  final formSeen = <String, WatchLinkValues>{};

  /// Added exercises named by earlier workouts of this session (another day logged into the same workout session):
  /// this workout's `x<id>` keys go on after them. [addedSeen]: how many this workout has added so far.
  int addedBase;
  int addedSeen = 0;

  /// Set right after the session is made: the handler's open may already write a set (a kept watch log), which
  /// creates the workout session row from this session's fields.
  late final WatchCommandHandler handler;
  final FreyaLinkBackend backend;
  Map<String, WatchSetPlan> plan;

  /// Gym mode's workout as last seen: "Começar treino" moves its start, the session stays; so does another day of
  /// the same workout session.
  late DateTime workoutStart;
  late int dayId;
  late int? routineId;
  late DateTime validUntil;

  /// The phone's rows the handler was told about, by set key.
  Map<String, String> phoneRows = const {};

  int _lastSentAt = 0;

  /// A `live`'s `sentAt`: now, and always after the previous one, so the watch never takes a newer `live` for an old
  /// one (it keeps the newest `sentAt` it accepted).
  int nextSentAt() => _lastSentAt = math.max(clock.now().millisecondsSinceEpoch, _lastSentAt + 1);

  void see(GymModeState s) {
    workoutStart = s.workoutStart;
    dayId = s.dayId;
    routineId = s.routine.id;
    validUntil = s.validUntil;
    addedSeen = math.max(addedSeen, s.addedExercises.length);
  }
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

  /// Deciding whether a new workout in gym mode is still this session (async: its workout session is looked up).
  bool _switching = false;

  /// The signed-out cleanup ran (once per sign-out).
  bool _signedOutCleared = false;
  bool _started = false;
  String? _lastLive;
  Timer? _resend;
  StreamSubscription<void>? _commands;

  /// The account the link last ran for (owner tag, opted in): a change closes the link and clears the watch's copy.
  String? _account;

  FreyaWatchChannel get _channel => _ref.read(freyaWatchChannelProvider);

  GymStateNotifier get _gym => _ref.read(gymStateProvider.notifier);

  GymModeState get _state => _ref.read(gymStateProvider);

  FreyaLinkState get _status => _ref.read(freyaLinkStateProvider);

  void _setStatus(FreyaLinkState s) => _ref.read(freyaLinkStateProvider.notifier).set(s);

  /// The signed-in, opted-in account, or null.
  String? _currentAccount() {
    final a = _ref.read(freyaLinkAccountProvider)();
    return a.optedIn ? a.owner : null;
  }

  /// The confirmed logout's wipe (WatchSync, before it deletes the account's link data): the session closes without
  /// keeping anything for Revisar, and the watch's copy goes.
  Future<void> closeForWipe() async {
    closeWatchFollow(); // following the watch's own workout: it stops too (step 5)
    final session = _session;
    if (session != null) {
      _detach(session);
      try {
        await session.handler.close(hold: false);
      } catch (e) {
        _logger.warning('watch link not closed (${e.runtimeType})');
      }
    }
    await _clearSaved();
  }

  void start() {
    if (_started) {
      return;
    }
    _started = true;
    if (!_ref.read(freyaTogetherProvider)) {
      // Off (again): what an earlier build with Together on left in the watch's context goes.
      unawaited(_channel.updateLinkContext());
      return;
    }
    _account = _currentAccount();
    _ref.read(freyaLinkWipeHookProvider)(closeForWipe);
    _ref.listen(gymStateProvider, (_, s) => _onGym(s), fireImmediately: true);
    // Step 5: while the phone follows the watch's own workout, the phone's gym state shows nowhere else.
    _ref.listen(
      watchFollowProvider,
      (_, f) => _ref.read(freyaGymQuietProvider.notifier).set(f != null),
    );
    _ref.listen(gymModeVisibleProvider, (_, _) => _onGym(_state));
    _ref.listen(freyaWatchStatusProvider, (_, _) => _onAccount());
    // Part 2: the form's values travel as the shown set's draft; the phone's own changes raise its draftRev.
    _ref.listen(freyaLinkFormProvider, (_, _) => _onForm());
    _ref.listen(gymLogProvider, (_, _) => _onForm());
    // WatchSync reads the login first (its own listener): a start signed out publishes no new status.
    _ref.listen(
      authProvider,
      (_, _) => scheduleMicrotask(() => _ref.mounted ? _onAccount() : null),
    );
    _onAccount();
    _commands = _channel.commandsChanged.listen((_) => unawaited(drain()));
    // Late ends kept before the app stopped, for workouts gym mode may never open again.
    unawaited(applyLateEnds());
  }

  void dispose() {
    _resend?.cancel();
    unawaited(_commands?.cancel());
  }

  /// Logout (also an expired login) or `Desligar relógio`: the running session closes without a word to the watch,
  /// its waiting sets go to Revisar (a confirmed logout already closed it through [closeForWipe], keeping none), and
  /// the old account's `live`, `end` and saved session id go. An app that starts signed out clears them too.
  void _onAccount() {
    final now = _currentAccount();
    final was = _account;
    _account = now;
    final signedOut = _ref.read(freyaLinkAccountProvider)().signedOut;
    // Following another account's workout (a logout, another login): the phone stops following (step 5).
    if (_ref.read(watchFollowProvider) case final f? when signedOut || f.live.owner != now) {
      // Not while a provider builds (the first read of this link runs start and this)
      scheduleMicrotask(() => _ref.mounted ? closeWatchFollow() : null);
    }
    if (!signedOut) {
      _signedOutCleared = false;
    }
    if (was == null || was == now) {
      if (signedOut && !_signedOutCleared) {
        _signedOutCleared = true;
        unawaited(_clearSaved());
      }
      return;
    }
    _signedOutCleared = signedOut;
    final session = _session;
    if (session != null) {
      _detach(session);
      unawaited(
        session.handler.close().catchError((Object e) {
          _logger.warning('watch link not closed (${e.runtimeType})');
          return 0;
        }),
      );
    }
    unawaited(_clearSaved());
  }

  Future<void> _clearSaved() async {
    await _saveLinkSession(null, null);
    await _channel.updateLinkContext();
  }

  void _onGym(GymModeState s) {
    if (_switching) {
      return; // looked at again once decided
    }
    final session = _session;
    if (session == null) {
      if (_ref.read(watchFollowProvider) != null) {
        // Following the watch's own workout: the phone leads nothing (step 5). Gym mode closed (its X, or any way
        // out): the phone is free again. The watch's workout goes on, and gym mode opened again asks for it first.
        if (!_ref.read(gymModeVisibleProvider)) {
          closeWatchFollow();
        }
        return;
      }
      if (!_opening && s.isInitialized && _ref.read(gymModeVisibleProvider) && freyaLinkLeads(s)) {
        unawaited(_open());
      }
      return;
    }
    if (session.backend.owner != _currentAccount()) {
      _account = session.backend.owner;
      _onAccount();
      return;
    }
    if (!s.isInitialized) {
      // Saved on the end page (gym mode still shows), or left without saving (it no longer shows). A set done on the
      // phone saves the watch's Health workout anyway: the watch may never have heard of it (switch review S1).
      final save = _ref.read(gymModeVisibleProvider) || session.phoneRows.isNotEmpty;
      unawaited(_finish(session, clock.now(), save: save));
      return;
    }
    if (!s.workoutStart.isAtSameMomentAs(session.workoutStart)) {
      if (!_sameWorkout(session, s)) {
        unawaited(_switch(session));
        return;
      }
      // "Começar treino", or the saved progress restored: the same workout, the same session.
      session.workoutStart = s.workoutStart;
      unawaited(_saveLinkSession(s.workoutStart, session.id, addedBase: session.addedBase));
    }
    session.validUntil = s.validUntil;
    session.addedSeen = math.max(session.addedSeen, s.addedExercises.length);
    // The plan first (both go through the handler's queue in this order): a row of a set new to the plan is
    // registered by the rows below, not skipped for good.
    final plan = freyaLinkPlan(s, addedBase: session.addedBase);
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
    // Sets the handler doesn't know yet (saved without the link while it opened, restored meanwhile).
    final rows = freyaLinkPhoneRows(s, addedBase: session.addedBase);
    if (!const MapEquality<String, String>().equals(rows, session.phoneRows)) {
      session.phoneRows = rows;
      unawaited(
        session.handler
            .notePhoneRows(rows)
            .catchError((Object e) => _logger.warning('link rows not noted (${e.runtimeType})')),
      );
    }
    _sendLive();
  }

  /// A new start of the same workout: gym mode resets the start only for another day or an expired workout
  /// (`initData`), so a move within the same day before [_Session.validUntil] is "Começar treino" or the restore,
  /// unless a set it logged belongs to another session.
  bool _sameWorkout(_Session session, GymModeState s) =>
      s.dayId == session.dayId &&
      s.routine.id == session.routineId &&
      !session.validUntil.isBefore(clock.now()) &&
      s.progress.values.every((p) => (p.loggedEntry?.sessionId ?? session.id) == session.id);

  /// The session id gym mode's workout [s] has: a set's, the saved one, or the workout session the app would join.
  Future<String?> _idFor(GymModeState s, FreyaLinkBackend backend) async =>
      s.progress.values.map((p) => p.loggedEntry?.sessionId).nonNulls.firstOrNull ??
      await _loadLinkSession(s.workoutStart) ??
      await backend.openSession(s.routine.id, clock.now());

  /// Gym mode shows another workout (another day, an expired one): when it still has this session's id (another
  /// day logged into the same workout session) the session goes on, else it ends and a new one opens.
  Future<void> _switch(_Session session) async {
    _switching = true;
    var same = false;
    try {
      final s = _state;
      same = s.isInitialized && await _idFor(s, session.backend) == session.id;
      if (same && _session == session) {
        // Another workout in the same session: its added exercises are named after the earlier one's.
        session.addedBase += session.addedSeen;
        session.addedSeen = 0;
        _ref.read(freyaLinkAddedBaseProvider.notifier).set(session.addedBase);
        session.see(s);
        await _saveLinkSession(s.workoutStart, session.id, addedBase: session.addedBase);
      }
    } catch (e) {
      _logger.warning('watch link: new workout not checked (${e.runtimeType})');
    } finally {
      _switching = false;
    }
    if (!_ref.mounted || _session != session) {
      return;
    }
    if (!same) {
      unawaited(_finish(session, null, save: true));
    }
    _onGym(_state); // the same session's live, or the new workout's session
  }

  Future<void> _open() async {
    _opening = true;
    final ready = Completer<WatchCommandHandler?>();
    final queue = _ref.read(freyaLinkQueueProvider.notifier)..set(ready.future);
    final chosen = _ref.read(freyaLinkChosenProvider.notifier);
    var retry = false;
    try {
      final backend = await _ref.read(freyaLinkBackendProvider)();
      // Gym mode as it is now (its start may have moved meanwhile): sets restored or logged meanwhile count.
      var s = _state;
      if (backend == null || backend.owner != _currentAccount()) {
        return;
      }
      if (!s.isInitialized || !_ref.read(gymModeVisibleProvider)) {
        retry = true;
        return;
      }
      // Step 5, status first (§2.7): the watch's own workout, asked before the phone publishes an id of its own.
      final watchLive = await _watchWorkout(s, backend);
      // Whether it takes the phone's commands, asked before gym mode is read again: nothing awaited after that read.
      final led = watchLive != null && await _channel.watchLed();
      if (!_ref.mounted) {
        return;
      }
      // Gym mode as it is after the asks: it may have moved on, or logged a set (then the phone leads).
      s = _state;
      if (!s.isInitialized || !_ref.read(gymModeVisibleProvider)) {
        retry = true;
        return;
      }
      if (watchLive != null && !s.progress.values.any((p) => p.done)) {
        _ref.read(watchFollowProvider.notifier).begin(watchLive, led: led);
        _setStatus(FreyaLinkState.watchLeads);
        _logger.info(
          "watch link: following the watch's own workout (${led ? 'led' : 'read-only'})",
        );
        return;
      }
      final id = await _idFor(s, backend) ?? ps.uuid.v7();
      // Chosen: a set saved without the link from now on (the open takes over freyaLinkOpenWait) joins this
      // workout session instead of picking its own.
      final FreyaLinkChosen published = (
        id: id,
        ensureSession: () => backend.ensureSession(
          WorkoutSession(
            id: id,
            routineId: s.routine.id,
            dayId: s.dayId,
            datetimeStart: s.workoutStart,
          ),
        ),
      );
      chosen.set(published);
      // The added exercises an earlier workout of this session named (saved with it), so no x<id> is used twice.
      final saved = await _loadLinkSessionWithBase(s.workoutStart);
      final addedBase = saved?.id == id ? saved!.addedBase : 0;
      await _saveLinkSession(s.workoutStart, id, addedBase: addedBase);
      final plan = freyaLinkPlan(s, addedBase: addedBase);
      final opened = _Session(id, backend, plan, s, addedBase: addedBase)
        ..phoneRows = freyaLinkPhoneRows(s, addedBase: addedBase);
      final handler = opened.handler = await WatchCommandHandler.open(
        session: WatchLinkSession(sessionId: id, owner: backend.owner, sets: plan),
        gym: this,
        repo: backend.repo,
        ledger: backend.ledger,
        paths: backend.paths,
        phoneRows: opened.phoneRows,
        beforeNewRow: () => backend.ensureSession(
          WorkoutSession(
            id: id,
            routineId: opened.routineId,
            dayId: opened.dayId,
            datetimeStart: opened.workoutStart,
          ),
        ),
      );
      _session = opened;
      _ref.read(freyaLinkAddedBaseProvider.notifier).set(addedBase);
      _seeForm(opened);
      ready.complete(handler);
      _channel.onLinkMessage(_onMessage);
    } catch (e) {
      _logger.warning('watch link not opened (${e.runtimeType})');
    } finally {
      if (!ready.isCompleted) {
        ready.complete(null);
        if (identical(_ref.read(freyaLinkQueueProvider), ready.future)) {
          queue.set(null);
        }
      }
      _opening = false;
      if (_ref.mounted) {
        chosen.set(null); // open or not, the handler (or today's path) takes it from here
      }
    }
    final session = _session;
    if (session == null) {
      if (retry &&
          _state.isInitialized &&
          _ref.read(gymModeVisibleProvider) &&
          freyaLinkLeads(_state)) {
        unawaited(_open()); // gym mode was not ready yet when the backend came
      }
      return;
    }
    // What changed while it opened (a new start, the end, a logout) applies now; nothing reached the watch yet.
    _onGym(_state);
    if (_session != session) {
      return;
    }
    _setStatus(FreyaLinkState.starting);
    await drain();
    if (!_ref.mounted || _session != session) {
      return;
    }
    // An older watch app would start a workout of its own: only one that said it follows is opened (review M1).
    final follows = await _channel.watchFollows();
    if (!_ref.mounted || _session != session) {
      return;
    }
    final result = follows ? await _channel.startWatchApp(led: true) : null;
    if (!_ref.mounted || _session != session) {
      return;
    }
    if (result != WatchStartResult.started) {
      _logger.info(
        'watch link: watch not started (${result?.name ?? 'older watch app'}), phone alone',
      );
      _setStatus(FreyaLinkState.alone);
      _sendLive(); // the context's live only, for Acompanhar
      return;
    }
    _sendLive();
  }

  /// The watch's own workout, if one runs for [backend]'s account (step 5, §2.4, §2.7), else null: the phone then
  /// leads as before. Asked only while this workout has no set of its own (the phone never switches to following
  /// mid-workout); a session the phone led (saved for this workout, or in the ledger's link records) is the watch
  /// still following it, never the watch's own.
  Future<WatchLinkLive?> _watchWorkout(GymModeState s, FreyaLinkBackend backend) async {
    if (s.progress.values.any((p) => p.done)) {
      return null;
    }
    final r = await _channel
        .sendLink(encodeWatchLink(const WatchLinkStatus()))
        .timeout(
          watchFollowAnswerWithin,
          onTimeout: () => const WatchLinkSendResult.error(WatchLinkSendError.timeout),
        );
    final reply = r.reply;
    final m = reply == null ? null : parseWatchLink(reply).message;
    if (m is! WatchLinkLive || m.owner != backend.owner || m.phase == WatchLinkPhase.ended) {
      return null;
    }
    if ((await _loadLinkSessionWithBase(s.workoutStart))?.id == m.sessionId ||
        await backend.ledger.linkSeq(m.sessionId) != null ||
        (await backend.ledger.linkDone(m.sessionId)).isNotEmpty) {
      return null;
    }
    return m;
  }

  /// The followed watch workout ended and its screen was closed: gym mode leaves, holding nothing (step 5).
  void closeWatchFollow() {
    if (_ref.read(watchFollowProvider) == null) {
      return;
    }
    _ref.read(watchFollowProvider.notifier).stop();
    _setStatus(FreyaLinkState.off);
    final shown = _ref.read(gymModeVisibleProvider);
    if (_state.isInitialized) {
      _gym.clear();
    }
    _ref.read(freyaEndEditsProvider.notifier).clear();
    if (shown) {
      _ref.read(freyaLinkUiProvider).leaveGymMode();
    }
  }

  /// The session stops here: no more `live`, gym mode's writes go straight to the database again.
  void _detach(_Session session) {
    if (_session == session) {
      _session = null;
    }
    _resend?.cancel();
    _lastLive = null;
    // The same session opening again (same state) sends its live again.
    _lastLiveContent = null;
    _ref.read(freyaLinkQueueProvider.notifier).set(null);
    _ref.read(freyaLinkAddedBaseProvider.notifier).set(0);
    _channel.onLinkMessage(null);
    _setStatus(FreyaLinkState.off);
  }

  /// The workout ended ([endedAt]) or gave way to another one (null): the watch gets `end` by every road ([save]:
  /// false when it was left without saving), and the session's late commands go to Revisar from now on. A watch busy
  /// with its own workout gets no `end`, only the `live` taken out of its context.
  Future<void> _finish(_Session session, DateTime? endedAt, {required bool save}) async {
    final was = _status;
    _detach(session);
    try {
      await session.handler.close();
      await _forgetLinkSession(session.id);
      if (was == FreyaLinkState.off) {
        return; // it ended before the watch was asked to follow
      }
      if (was == FreyaLinkState.watchBusy) {
        await _channel.updateLinkContext();
        return;
      }
      final end = encodeWatchLink(
        WatchLinkEnd(sessionId: session.id, save: save, endedAt: endedAt ?? clock.now()),
      );
      await _channel.updateLinkContext(end: end);
      await _channel.transferEnd(end);
      await _channel.sendLink(end);
    } catch (e) {
      _logger.warning('watch link not closed cleanly (${e.runtimeType})');
    }
  }

  String get _language {
    final locale =
        _ref.read(appSettingsProvider).value?.userLocale ?? PlatformDispatcher.instance.locale;
    return locale.languageCode;
  }

  /// This session's `live`; [sentAt] null stamps it now (a newer one each time).
  String? _liveJson({int? sentAt}) {
    final session = _session;
    if (session == null) {
      return null;
    }
    final f = _ref.read(freyaLinkFormProvider);
    final log = _ref.read(gymLogProvider);
    final live = freyaLive(
      _state,
      owner: session.backend.owner,
      sessionId: session.id,
      lastSeq: session.handler.lastSeq,
      sentAt: sentAt ?? session.nextSentAt(),
      language: _language,
      addedBase: session.addedBase,
      form: f != null && f.loaded && log != null ? (pageKey: f.pageKey, log: log) : null,
      draftEpoch: session.epoch,
      revs: session.revs,
      edits: session.edits,
    );
    return live == null ? null : encodeWatchLink(live);
  }

  /// A watch edit being applied to the form: the form's change is the watch's, not the phone's.
  bool _applyingDraft = false;

  /// The form's set and values (its link key, its values), when the form has them and the link can name its set.
  (String, WatchLinkValues)? _formNow(_Session session) {
    final f = _ref.read(freyaLinkFormProvider);
    final log = _ref.read(gymLogProvider);
    final k = f == null || !f.loaded || log == null
        ? null
        : watchLinkSetKey(f.pageKey, addedBase: session.addedBase);
    return k == null ? null : (k, freyaLinkValues(log!));
  }

  /// The form as the link opens: what it shows now is the phone's starting point, not a change.
  void _seeForm(_Session session) {
    if (_formNow(session) case (final k, final v)) {
      session.formSeen[k] = v;
    }
  }

  /// Gym mode's form changed, or loaded a set: a change of the phone's own to that set's values raises its draftRev
  /// (a load, or a watch edit being applied, doesn't), and the `live` follows.
  void _onForm() {
    final form = _ref.read(freyaLinkFormProvider);
    final loadedNow = form != _formSeenOf;
    _formSeenOf = form;
    final session = _session;
    if (session == null) {
      return;
    }
    if (_formNow(session) case (final k, final v)) {
      final seen = session.formSeen[k];
      session.formSeen[k] = v;
      if (seen != null && seen != v && !_applyingDraft && !loadedNow) {
        session.revs[k] = (session.revs[k] ?? 0) + 1;
      }
    }
    _sendLive();
  }

  /// The form state [_onForm] last looked at: a new one (another set, or its values just in) is a load.
  FreyaLinkForm? _formSeenOf;

  /// A watch edit (`cmd draft`) of the set on screen: applied to the form when that set is shown, not done, its
  /// values are in, and the edit is based on the phone's current version (epoch and rev) and newer than the last
  /// applied; else dropped. Returns whether it was applied.
  bool _applyDraft(_Session session, WatchLinkCommand c) {
    final base = c.base;
    final values = c.values;
    final k = c.setKey;
    if (base == null || values == null || k == null) {
      return false;
    }
    final s = _state;
    final page = s.getSlotEntryPageByIndex();
    final f = _ref.read(freyaLinkFormProvider);
    final log = _ref.read(gymLogProvider);
    if (!s.isInitialized ||
        page == null ||
        page.type != SlotPageType.log ||
        watchLinkSetKey(page.key, addedBase: session.addedBase) != k ||
        s.progressOf(page.key).done ||
        f == null ||
        !f.loaded ||
        f.pageKey != page.key ||
        log == null) {
      return false;
    }
    if (base.epoch != session.epoch ||
        base.rev != (session.revs[k] ?? 0) ||
        base.edit <= (session.edits[k] ?? 0)) {
      return false;
    }
    final next = log.copyWith()
      ..repetitions = values.reps
      ..weight = values.weight
      ..rir = values.rir;
    // In the unit the watch shows, never converted.
    if (values.weightUnit case final unit? when unit != log.weightUnitId) {
      next
        ..weightUnitObj = _ref
            .read(routineWeightUnitProvider)
            .value
            ?.firstWhereOrNull((u) => u.id == unit)
        ..weightUnitId = unit;
    }
    session.edits[k] = base.edit;
    _applyingDraft = true;
    try {
      _ref.read(gymLogProvider.notifier).copyValuesFrom(next);
    } finally {
      _applyingDraft = false;
    }
    return true;
  }

  /// What a `live` says, without its `sentAt`: a new stamp alone is no news.
  String? _lastLiveContent;

  void _sendLive() {
    // A watch not reached at the start (Phone alone) still gets the context's live, which Acompanhar needs; never by
    // message.
    final alone = _status == FreyaLinkState.alone;
    if (!alone && _status != FreyaLinkState.starting && _status != FreyaLinkState.following) {
      return;
    }
    final content = _liveJson(sentAt: 0);
    if (content == null || content == _lastLiveContent) {
      return;
    }
    final json = _liveJson();
    if (json == null) {
      return;
    }
    _lastLiveContent = content;
    unawaited(_channel.updateLinkContext(live: json));
    if (alone) {
      return;
    }
    _lastLive = json;
    _resend?.cancel();
    unawaited(_deliver(json, resendTries));
  }

  Future<void> _deliver(String json, int triesLeft) async {
    final r = await _channel.sendLink(json);
    if (!_ref.mounted || json != _lastLive) {
      return; // a newer live went out meanwhile
    }
    final reply = r.reply;
    if (reply != null && _onReply(reply)) {
      if (_status == FreyaLinkState.watchBusy) {
        // Step 5: a watch busy with its own workout is asked again, so the sign follows when that workout ends.
        _resend = Timer(resendEvery, () {
          if (json == _lastLive && _ref.read(gymModeVisibleProvider)) {
            unawaited(_deliver(json, resendTries));
          }
        });
      }
      return;
    }
    // `idle`: a watch that answers but doesn't follow yet (it may be saving the part of a switch): not busy and not
    // out of reach, so the next change goes to it by message again.
    final idle = reply != null && parseWatchLink(reply).message is WatchLinkIdle;
    if (idle && _status == FreyaLinkState.watchBusy) {
      _setStatus(FreyaLinkState.alone); // its own workout ended; it doesn't follow this one
    }
    if (r.error == WatchLinkSendError.unavailable || triesLeft <= 1) {
      if (_status == FreyaLinkState.starting && !idle) {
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
      if (m is WatchLinkCommand && m.op != WatchLinkOp.draft) {
        await _routeMessage(m);
      }
      return null;
    }
    if (m is WatchLinkCommand && m.op == WatchLinkOp.draft) {
      // A watch edit: this session's and account's only, never held or queued.
      if (m.sessionId == session.id && m.owner == session.backend.owner) {
        _applyDraft(session, m);
      }
    } else if (m is WatchLinkCommand) {
      await _routeMessage(m);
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
    if (c.op == WatchLinkOp.draft) {
      return true; // an edit is never queued: one that came that way means nothing now
    }
    final session = _session;
    if (session != null && c.sessionId == session.id) {
      final out = await session.handler.handle(c);
      return out.every((o) => o.$2 != WatchCommandOutcome.full);
    }
    final backend = session?.backend ?? await _ref.read(freyaLinkBackendProvider)();
    if (backend == null) {
      return false;
    }
    // Under the command's own account, never the signed-in one's.
    await holdLateWatchCommand(
      ledger: backend.ledger,
      paths: backend.paths,
      command: c,
      now: clock.now(),
    );
    return true;
  }

  /// A command by message; a late end of another workout applies to its stored session at once.
  Future<void> _routeMessage(WatchLinkCommand c) async {
    await _route(c);
    if (c.op == WatchLinkOp.end && c.sessionId != _session?.id) {
      unawaited(applyLateEnds());
    }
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
        final handled = <WatchLinkCommand>[];
        await drainQueuedWatchCommands(backend.paths, _route, onDone: handled.add);
        // Stored here: the watch may let them go (M5). An ack that isn't queued costs a resend a day later.
        for (final a in watchLinkAcksFor(handled)) {
          await _channel.transferLinkAck(encodeWatchLinkAck(a));
        }
        await applyLateEnds();
      }
    } catch (e) {
      _logger.warning('watch link: queued commands not drained (${e.runtimeType})');
    } finally {
      _draining = false;
    }
  }

  Future<void> _lateEnds = Future.value();

  /// The watch's late ends (kept for workouts no handler runs) applied to their stored workout sessions (PROTOCOL §8):
  /// one pass, after any that runs. A workout session not stored yet keeps its end for its handler, at most
  /// [watchLateEndRetention].
  Future<void> applyLateEnds() => _lateEnds = _lateEnds
      .then((_) => _lateEndsPass())
      .catchError(
        (Object e) => _logger.warning('watch link: late ends not applied (${e.runtimeType})'),
      );

  Future<void> _lateEndsPass() async {
    if (!_ref.mounted) {
      return;
    }
    final backend = await _ref.read(freyaLinkBackendProvider)();
    if (backend == null || !_ref.mounted || backend.owner != _currentAccount()) {
      return;
    }
    for (final end in await keptWatchLateEnds(backend.paths)) {
      // The open handler's own, or one a handler that is opening takes: applied there, in its sequence. Another
      // account's stays for its own account.
      if (!_ref.mounted ||
          _opening ||
          _switching ||
          end.sessionId == _session?.id ||
          end.owner != backend.owner) {
        continue;
      }
      try {
        await _endStored(backend, end);
      } catch (e) {
        _logger.warning('watch link: late end not applied (${e.runtimeType})');
      }
    }
  }

  Future<WorkoutSession?> _storedSession(String sessionId) {
    final db = _ref.read(driftPowerSyncDatabase);
    return (db.select(
      db.workoutSessionTable,
    )..where((t) => t.id.equals(sessionId))).getSingleOrNull();
  }

  /// Gym mode holds the workout [sessionId] in memory (shown or not): its handler takes the end when it shows.
  Future<bool> _gymHolds(String sessionId, FreyaLinkBackend backend) async =>
      _state.isInitialized && await _idFor(_state, backend) == sessionId;

  /// The date of [sessionId]'s latest stored set (null: none).
  Future<DateTime?> _lastStoredSet(String sessionId) async {
    final db = _ref.read(driftPowerSyncDatabase);
    final logs = await (db.select(
      db.workoutLogTable,
    )..where((t) => t.sessionId.equals(sessionId))).get();
    return logs
        .map((l) => l.date)
        .fold<DateTime?>(null, (a, d) => a == null || d.isAfter(a) ? d : a);
  }

  /// The watch's late [end] of a workout no handler runs, on its stored workout session: it ends there, without a
  /// question, at the tap or at a phone set saved after it (never before its start). A session the phone already
  /// ended stays as it is. Not stored yet, or held by gym mode: kept.
  Future<void> _endStored(FreyaLinkBackend backend, WatchLinkCommand end) async {
    final sessionId = end.sessionId;
    final row = await _storedSession(sessionId);
    if (row == null || await _gymHolds(sessionId, backend)) {
      return;
    }
    await _keepLateSets(backend, end);
    final at = end.loggedAt!;
    if (row.datetimeEnd == null) {
      final ends = await watchEndAt(
        backend.ledger,
        sessionId,
        at,
        phoneLogged: await _lastStoredSet(sessionId),
      );
      await _closeStored(backend, row, ends);
    }
    await dropWatchLateEnd(backend.ledger, backend.paths, end, clock.now());
  }

  /// The watch's late sets of [end]'s session still waiting in Revisar (sent before its end) go into that workout
  /// first, as Manter does, so none is left out of it; one of a set gym mode saved after the watch logged it stays in
  /// Revisar (the newer values stay, only a tap on Manter replaces them).
  Future<void> _keepLateSets(FreyaLinkBackend backend, WatchLinkCommand end) async {
    final db = _ref.read(driftPowerSyncDatabase);
    for (final item in await watchLateCommandItems(backend.ledger, backend.paths, end.owner)) {
      if (item.held.sessionId == end.sessionId &&
          item.canKeep &&
          item.held.seq < end.seq! &&
          !await watchPhoneSavedSetAfter(
            backend.ledger,
            end.sessionId,
            item.setKey!,
            item.loggedAt ?? item.held.firstSeen,
          )) {
        try {
          await watchKeepLateCommand(db, backend.ledger, backend.paths, item);
        } catch (e) {
          _logger.warning('watch link: a late set not kept (${e.runtimeType})');
        }
      }
    }
  }

  /// The stored workout session [row] ends at [at] (never before its start) and counts as ended; gym mode's saved
  /// progress of it goes, so a restore never brings it back as running.
  Future<void> _closeStored(FreyaLinkBackend backend, WorkoutSession row, DateTime at) async {
    final sessionId = row.id!;
    await _ref
        .read(workoutSessionRepositoryProvider)
        .editLocalDrift(
          row.copyWith(datetimeEnd: at.isBefore(row.datetimeStart) ? row.datetimeStart : at),
        );
    try {
      await _ref.read(freyaEndedWorkoutsProvider.notifier).add({sessionId});
    } catch (e) {
      _logger.warning('ended workout not noted (${e.runtimeType})');
    }
    await _forgetStoredWorkout(backend, sessionId);
  }

  /// Gym mode's saved progress, when it is the workout [sessionId]'s (by its saved link session or a set's row), goes
  /// as gym mode's own clear removes it; another workout's stays.
  Future<void> _forgetStoredWorkout(FreyaLinkBackend backend, String sessionId) async {
    try {
      final prefs = PreferenceHelper.asyncPref;
      final raw = await prefs.getString(PREFS_WORKOUT_PROGRESS);
      if (raw != null && !_state.isInitialized) {
        final saved = WorkoutProgress.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        final logIds = saved.pages.values.map((p) => p.logId).nonNulls.toList();
        final ours =
            await _loadLinkSession(saved.workoutStart) == sessionId ||
            (logIds.isNotEmpty &&
                (await backend.repo.getLogsByIds(logIds)).any((l) => l.sessionId == sessionId));
        if (ours) {
          await prefs.remove(PREFS_WORKOUT_PROGRESS);
          await prefs.remove(freyaStoredRestKey);
          await prefs.remove(freyaAddedExercisesKey);
          _ref.invalidate(freyaStoredWorkoutProvider);
        }
      }
      await _forgetLinkSession(sessionId);
    } catch (e) {
      _logger.warning('saved workout not cleared (${e.runtimeType})');
    }
  }

  // WatchLinkGym: the watch's commands on gym mode.

  @override
  int? get restEndsAt => _state.freyaRest?.endsAtMillis;

  @override
  void skipRest() => _gym.skipRest();

  @override
  void addRest() => _gym.extendRest(REST_EXTENSION);

  /// Gym mode's page key of the link's [setKey] (an added exercise's too).
  String? _pageKey(String setKey) => watchLinkPageKey(setKey, addedBase: _session?.addedBase ?? 0);

  @override
  void select(String setKey) {
    final key = _pageKey(setKey);
    final i = key == null ? null : _state.pageIndexOf(key);
    if (i != null) {
      _gym.setCurrentPage(i);
    }
  }

  /// Gym mode has no pause of its own: the watch's pause stays on the watch.
  @override
  void setPaused(bool paused) {}

  /// The latest date of this workout's logged sets: the watch's are dated by their own taps, before the watch's end,
  /// so only a set logged on the phone afterwards is later. A row's date is when its form opened; the handler also
  /// asks the link's record of when the phone saved its sets.
  @override
  DateTime? lastLoggedAt() => _state.progress.values
      .where((p) => p.done)
      .map((p) => p.loggedEntry?.date)
      .nonNulls
      .fold<DateTime?>(null, (a, d) => a == null || d.isAfter(a) ? d : a);

  /// As the end page's Salvar (freya_end_page.dart, `_save` and `_finish`): the workout session (created when it
  /// isn't stored yet) gets the end page's edits and ends at [at]; the workout counts as ended, gym state and the
  /// edits are cleared and gym mode closes. Clearing gym mode while it shows ends the link with `end` (save: true).
  @override
  Future<void> endWorkout(String sessionId, DateTime at) async {
    final open = _session;
    final s = _state;
    if ((open != null && open.id != sessionId) || !s.isInitialized) {
      return; // another workout, or none
    }
    final db = _ref.read(driftPowerSyncDatabase);
    final row = await (db.select(
      db.workoutSessionTable,
    )..where((t) => t.id.equals(sessionId))).getSingleOrNull();
    final base =
        row ??
        WorkoutSession(
          id: sessionId,
          routineId: s.routine.id,
          dayId: s.dayId,
          datetimeStart: s.workoutStart,
        );
    final done = s.progress.values.where((p) => p.done).length;
    final edited = _ref
        .read(freyaEndEditsProvider.notifier)
        .of(s.workoutStart)
        .validFor(base, done)
        .applyTo(base, at);
    final draft = edited.copyWith(
      // Never before its start (the two devices' clocks may differ a little).
      datetimeEnd: at.isBefore(edited.datetimeStart) ? edited.datetimeStart : at,
    );
    final sessions = _ref.read(workoutSessionRepositoryProvider);
    await (row == null ? sessions.addLocalDrift(draft) : sessions.editLocalDrift(draft));
    if (!_ref.mounted || !_state.isInitialized || _state.workoutStart != s.workoutStart) {
      return; // gym mode moved on meanwhile
    }
    final loggedIn = s.progress.values
        .where((p) => p.done)
        .map((p) => p.loggedEntry?.sessionId)
        .nonNulls;
    unawaited(
      _ref
          .read(freyaEndedWorkoutsProvider.notifier)
          .add({...loggedIn, sessionId})
          .catchError((Object e) => _logger.warning('ended workout not noted (${e.runtimeType})')),
    );
    final shown = _ref.read(gymModeVisibleProvider);
    _gym.clear();
    _ref.read(freyaEndEditsProvider.notifier).clear();
    if (shown) {
      _ref.read(freyaLinkUiProvider).leaveGymMode();
    }
  }

  /// As after the phone's own tap: the page is done with that row, the rest after it starts when the set was logged
  /// on the watch, and gym mode moves on when it shows that set.
  @override
  void logged(String setKey, Log row) {
    final key = _pageKey(setKey);
    final page = key == null ? null : _state.getSlotPageByKey(key);
    if (key == null || page == null) {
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
