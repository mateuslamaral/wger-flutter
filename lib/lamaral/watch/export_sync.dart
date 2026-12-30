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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §3.2, §3.3, §3.5, §14;
// SECURITY-REVIEW W-F4, W-F5, W-F9

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/jwt.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/database/powersync/powersync.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/export.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/ledger.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart' show freyaDayIn, selectFreyaRoutine;

// W-F9: logs kinds, counts and result codes only; never a copy, an event or a value.
final _logger = Logger('Freya.watch');

// --- W-F5 opt-in ----------------------------------------------------------------------------------------------------

/// The account that turned on `Usar o Apple Watch` (its owner tag). Off by default; cleared at logout, so another
/// account on the same phone never exports to this watch until it opts in itself (W-F5).
class WatchOptInStore {
  WatchOptInStore(this._prefs);

  static const key = 'freya_watch_opt_in_owner';

  final SharedPreferencesAsync _prefs;

  Future<String?> read() async {
    try {
      return await _prefs.getString(key);
    } catch (e) {
      _logger.fine('opt-in unreadable (${e.runtimeType})');
      return null;
    }
  }

  Future<void> write(String? owner) =>
      owner == null ? _prefs.remove(key) : _prefs.setString(key, owner);

  /// A wipe the watch has not received yet (W-F4): survives restarts until a send succeeds.
  static const wipeDueKey = 'freya_watch_wipe_due';

  /// The due wipe and its `unsent` (`Desligar relógio` to a watch that reports its queue) as one value, `all` or
  /// `all:0`: written in one step, so a kill can never leave the scope without its `unsent` (a wipe resent after a
  /// restart still never deletes events the phone did not show).
  Future<({WatchWipeScope scope, int? unsent})?> readWipeDue() async {
    try {
      final raw = await _prefs.getString(wipeDueKey);
      final m = raw == null ? null : RegExp(r'^(routine|all)(?::(\d{1,6}))?$').firstMatch(raw);
      if (m == null) {
        return null;
      }
      final scope = WatchWipeScope.values.byName(m.group(1)!);
      final unsent = m.group(2) == null ? await _legacyUnsent() : int.parse(m.group(2)!);
      return (scope: scope, unsent: scope == WatchWipeScope.all ? unsent : null);
    } catch (e) {
      _logger.fine('wipe flag unreadable (${e.runtimeType})');
      return null;
    }
  }

  Future<void> writeWipeDue(WatchWipeScope? scope, {int? unsent}) async {
    try {
      await (scope == null
          ? _prefs.remove(wipeDueKey)
          : _prefs.setString(wipeDueKey, unsent == null ? scope.name : '${scope.name}:$unsent'));
      await _prefs.remove(legacyWipeDueUnsentKey);
    } catch (e) {
      _logger.warning('wipe flag not stored (${e.runtimeType})');
    }
  }

  /// Where the first turn-off build kept `unsent`, apart from the scope (read once, then removed on the next write).
  static const legacyWipeDueUnsentKey = 'freya_watch_wipe_due_unsent';

  Future<int?> _legacyUnsent() async {
    try {
      return await _prefs.getInt(legacyWipeDueUnsentKey);
    } catch (_) {
      return null;
    }
  }
}

/// The copy's zone: the account's zone, else the device's; never empty. UTC only when the device lookup failed
/// (logged with its code); null while it is still running (wait rather than export a wrong day).
String? watchExportZone({String? owned, String? device, required bool deviceFailed}) {
  if (owned != null && owned.isNotEmpty) {
    return owned;
  }
  if (device != null && device.isNotEmpty) {
    return device;
  }
  return deviceFailed ? 'UTC' : null;
}

/// `Desligar relógio`: done only with nothing unconfirmed and no watch workout running.
@immutable
class WatchTurnOffResult {
  const WatchTurnOffResult({this.unconfirmed = 0, this.sessionOpen = false});

  final int unconfirmed;
  final bool sessionOpen;

  bool get done => unconfirmed == 0 && !sessionOpen;
}

final freyaWatchOptInStoreProvider = Provider<WatchOptInStore>(
  (_) => WatchOptInStore(SharedPreferencesAsync()),
);

// --- status for the settings UI -------------------------------------------------------------------------------------

@immutable
class WatchStatus {
  const WatchStatus({
    this.loggedIn = false,
    this.optedIn = false,
    this.review = 0,
    this.unconfirmed = 0,
    this.sessionOpen = false,
    this.mismatchNames = const [],
  });

  final bool loggedIn;
  final bool optedIn;

  /// `Revisar (n)`.
  final int review;

  /// `Desligar relógio`'s count (plan §14): the phone's unconfirmed items, or the watch's reported queue when larger.
  final int unconfirmed;

  /// `Treino em andamento no relógio` (settings banner only in stage 1).
  final bool sessionOpen;

  /// Display names of other accounts with watch data waiting (≤ 30 days).
  final List<String> mismatchNames;

  WatchStatus copyWith({
    bool? loggedIn,
    bool? optedIn,
    int? review,
    int? unconfirmed,
    bool? sessionOpen,
    List<String>? mismatchNames,
  }) => WatchStatus(
    loggedIn: loggedIn ?? this.loggedIn,
    optedIn: optedIn ?? this.optedIn,
    review: review ?? this.review,
    unconfirmed: unconfirmed ?? this.unconfirmed,
    sessionOpen: sessionOpen ?? this.sessionOpen,
    mismatchNames: mismatchNames ?? this.mismatchNames,
  );
}

class WatchStatusNotifier extends Notifier<WatchStatus> {
  @override
  WatchStatus build() => const WatchStatus();

  // ignore: use_setters_to_change_properties
  void set(WatchStatus s) => state = s;
}

final freyaWatchStatusProvider = NotifierProvider<WatchStatusNotifier, WatchStatus>(
  WatchStatusNotifier.new,
);

/// The controller, kept alive by WatchModule.start (listen, never watch).
final freyaWatchSyncProvider = Provider<WatchSync>((ref) {
  final s = WatchSync(ref);
  ref.onDispose(s.dispose);
  s.start();
  return s;
});

/// Builds the export inputs for an owner (tests replace the app's providers with this).
typedef WatchInputsReader =
    Future<WatchExportInputs?> Function(String owner, String ownerName, WatchUnits units);

/// The display name for the mismatch message: the token's username when it carries one, else `#<id>`.
String watchOwnerNameOf(AuthState a) {
  final token = a.credential?.accessToken;
  final claims = token == null ? null : decodeJwtPayload(token);
  final n = (claims?['username'] ?? claims?['name'])?.toString().trim() ?? '';
  return watchCap(n.isEmpty ? '#${a.credential?.userId ?? '?'}' : n, watchOwnerNameMax);
}

enum _Sent { none, copy, wipeRoutine, wipeNotOptedIn, wipeAll, wipeAllNotOptedIn }

_Sent _sentFor(WatchWipeScope scope, bool notOptedIn) => scope == WatchWipeScope.all
    ? (notOptedIn ? _Sent.wipeAllNotOptedIn : _Sent.wipeAll)
    : (notOptedIn ? _Sent.wipeNotOptedIn : _Sent.wipeRoutine);

/// Export (plan §3.2), import scans (§3.3: start, resume, `inboxChanged`), server confirmation on every sync
/// status change, acks, the opt-in (W-F5) and the wipes (W-F4). Every operation runs on one serial queue.
/// Gym mode's saved countdown between sets as the copy's default rest (gym mode's own defaults when never set: off,
/// DEFAULT_COUNTDOWN_DURATION).
Future<int?> watchSavedDefaultRest() async {
  final prefs = PreferenceHelper.asyncPref;
  return watchDefaultRestSeconds(
    countdownOn: await prefs.getBool(PREFS_USE_COUNTDOWN_BETWEEN_SETS) ?? false,
    seconds: await prefs.getInt(PREFS_COUNTDOWN_DURATION) ?? DEFAULT_COUNTDOWN_DURATION,
  );
}

class WatchSync {
  WatchSync(
    this._ref, {
    this.listenSources = true,
    this.debounce = const Duration(seconds: 2),
    WatchInputsReader? readInputs,
    @visibleForTesting bool? platformSupported,
  }) : _readInputsOverride = readInputs,
       _platformSupported =
           platformSupported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  final Ref _ref;

  /// App data listeners, the lifecycle and the sync status (off in unit tests).
  final bool listenSources;
  final Duration debounce;
  final WatchInputsReader? _readInputsOverride;
  final bool _platformSupported;

  /// iOS only: elsewhere there is no watch, no watch files and nothing to ask at logout.
  bool get platformSupported => _platformSupported;

  bool _started = false;
  bool _disposed = false;
  AppLifecycleListener? _life;
  StreamSubscription<void>? _inboxSub;
  Timer? _debounce;
  Future<void> _queue = Future.value();

  String? _owner;
  String _ownerName = '';
  String? _optInOwner;
  bool _optInLoaded = false;
  bool _writable = false;
  bool _clearedLoggedOutAtStart = false;
  _Sent _lastSent = _Sent.none;
  String? _lastKey;
  DateTime? _lastSyncedAt;

  /// Set by onLogoutConfirmed until the auth change lands (fix: no re-import between the wipe and the logout).
  DateTime? _scanBlockedUntil;
  final _hydrateTried = <int>{};
  String? _deviceZone;

  /// The device zone lookup threw (then, and only then, the export falls back to UTC).
  bool _deviceZoneFailed = false;

  /// A wipe not yet delivered (mirrors the persisted flag).
  WatchWipeScope? _wipeDue;

  /// The due wipe (either scope) is the "not opted in" one (memory only: after a restart the plain wipe goes, then
  /// the next export sends this variant again).
  bool _wipeDueNotOptedIn = false;

  /// The due wipe's `unsent` (persisted with it), and the last sent one's (memory only, like [_lastSent]): a routine
  /// wipe merged into a full one keeps it, so it never deletes what a `Desligar relógio` wipe left on the watch.
  int? _wipeDueUnsent;
  int? _lastSentUnsent;
  WatchImporter? _importer;

  WatchStatus _status = const WatchStatus();

  FreyaWatchChannel get _channel => _ref.read(freyaWatchChannelProvider);

  bool get optedIn => _owner != null && _optInOwner == _owner;

  /// The login is known to be signed out (not just still loading).
  bool get signedOut => _signedOut;
  bool _signedOut = false;

  /// Gym mode's watch link, closed before the confirmed logout deletes the account's link data (gym_link.dart).
  Future<void> Function()? beforeLogoutWipe;

  String? get owner => _owner;

  /// The importer over this process's ledger and the drift DB.
  Future<WatchImporter> importer() async {
    final existing = _importer;
    if (existing != null) {
      return existing;
    }
    final paths = await _ref.read(freyaWatchPathsProvider.future);
    final ledger = await _ref.read(freyaWatchLedgerProvider.future);
    return _importer = WatchImporter(
      paths: paths,
      ledger: ledger,
      db: _ref.read(driftPowerSyncDatabase),
    );
  }

  void _publish(WatchStatus s) {
    _status = s;
    scheduleMicrotask(() {
      if (!_disposed) {
        _ref.read(freyaWatchStatusProvider.notifier).set(_status);
      }
    });
  }

  /// Serial queue; errors are logged (type only) and never escape.
  Future<void> _enqueue(Future<void> Function() job) {
    final next = _queue.then((_) async {
      if (_disposed) {
        return;
      }
      try {
        await job();
      } catch (e) {
        _logger.warning('watch job failed (${e.runtimeType})');
      }
    });
    _queue = next;
    return next;
  }

  /// Waits for every queued job (tests, and the UI before it reads counts).
  Future<void> idle() => _queue;

  void start() {
    if (_started || !_platformSupported) {
      return;
    }
    _started = true;
    unawaited(
      _enqueue(() async {
        final store = _ref.read(freyaWatchOptInStoreProvider);
        _optInOwner = await store.read();
        _optInLoaded = true;
        final due = await store.readWipeDue();
        _wipeDue = due?.scope;
        _wipeDueUnsent = due?.unsent;
        await _flushWipe(); // a cold start is like a resume
      }),
    );
    _ref.listen<AsyncValue<AuthState>>(authProvider, _onAuth, fireImmediately: true);
    _inboxSub = _channel.inboxChanged.listen((_) {
      resendWipeDue(); // the watch is reachable
      scanNow();
    });
    if (listenSources) {
      _ref.listen(routinesRiverpodProvider, (_, _) => _changed());
      _ref.listen(workoutSessionProvider, (_, _) => _changed());
      _ref.listen(exercisesProvider, (_, _) => _changed());
      _ref.listen(ownerTimeZoneProvider, (_, _) => _changed());
      _ref.listen(appSettingsProvider.select((s) => s.value?.userLocale), (_, _) => _changed());
      _ref.listen(freyaTrainingWeekdaysProvider, (_, _) => _changed());
      _ref.listen(freyaTrainingDaysSinceProvider, (_, _) => _changed());
      // Gym mode's countdown between sets is the copy's default rest.
      _ref.listen(
        gymStateProvider.select((s) => (s.useCountdownBetweenSets, s.countdownDuration)),
        (_, _) => _changed(),
      );
      _ref.listen(syncStatus.select((s) => s.lastSyncedAt), (_, at) => onSynced(at));
      _life = AppLifecycleListener(
        onResume: () {
          resendWipeDue();
          scanNow();
        },
      );
      unawaited(_readDeviceZone());
    }
  }

  Future<void> _readDeviceZone() async {
    try {
      final z = (await FlutterTimezone.getLocalTimezone()).identifier;
      if (z.isEmpty) {
        _deviceZoneFailed = true;
        _logger.info('device zone empty (zone_empty)');
      } else {
        _deviceZone = z;
      }
    } catch (e) {
      _deviceZoneFailed = true;
      _logger.info('device zone unavailable (zone_lookup_failed, ${e.runtimeType})');
    }
    _changed();
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _life?.dispose();
    unawaited(_inboxSub?.cancel());
  }

  // --- auth (W-F4: routine wipe on owner change, logout and a cold start in loggedOut) ---------------------------

  void _onAuth(AsyncValue<AuthState>? _, AsyncValue<AuthState> next) {
    if (next is AsyncData<AuthState>) {
      _scanBlockedUntil = null; // the logout (or a new login) landed: scans may run again
    }
    if (next is! AsyncData<AuthState>) {
      _writable = false;
      _debounce?.cancel();
      return;
    }
    final a = next.value;
    _signedOut = a.status == AuthStatus.loggedOut;
    switch (a.status) {
      case AuthStatus.loggedIn:
        final tag = watchOwnerTag(a.serverUrl, a.credential?.userId);
        if (tag == null) {
          _writable = false;
          return;
        }
        if (_owner != null && _owner != tag) {
          unawaited(_enqueue(() => _sendWipe(WatchWipeScope.routine)));
        }
        _owner = tag;
        _ownerName = watchOwnerNameOf(a);
        _writable = true;
        _publish(_status.copyWith(loggedIn: true));
        scanNow();
        _changed();
      case AuthStatus.loggedOut:
        _writable = false;
        _debounce?.cancel();
        if (_owner != null) {
          _owner = null;
          _lastKey = null;
          // A forced logout (session expired, `clearSessionOnly`) keeps the opt-in: only the explicit logout
          // (onLogoutConfirmed) or `Desligar relógio` clears it. The routine still leaves the watch (W-F4).
          unawaited(_enqueue(() => _sendWipe(WatchWipeScope.routine)));
        } else if (!_clearedLoggedOutAtStart) {
          // W-F4 / widget F2: a process that starts loggedOut never saw an owner, but the watch may still hold the
          // last account's routine and weights.
          _clearedLoggedOutAtStart = true;
          unawaited(_enqueue(() => _sendWipe(WatchWipeScope.routine)));
        }
        _publish(const WatchStatus());
      case AuthStatus.appUpdateRequired ||
          AuthStatus.serverUpdateRequired ||
          AuthStatus.powerSyncUnreachable:
        _writable = false;
        _debounce?.cancel();
    }
  }

  Future<void> _clearOptIn(String owner) async {
    if (_optInOwner == owner) {
      _optInOwner = null;
      await _ref.read(freyaWatchOptInStoreProvider).write(null);
    }
  }

  // --- export -----------------------------------------------------------------------------------------------------

  void _changed() {
    if (!_started || _disposed || !_writable) {
      return;
    }
    _debounce?.cancel();
    _debounce = Timer(debounce, () => unawaited(_enqueue(_export)));
  }

  /// Export now (tests; settings after the opt-in).
  Future<void> exportNow() => _enqueue(_export);

  /// The watch's reported queue size (PROTOCOL §2), or null: a watch app that doesn't report it.
  Future<int?> _watchUnsent() async => (await _watchReport()).count;

  /// The watch's queue report: none (an older watch app, which also rejects `unsent`), a count, or present but
  /// unreadable (`count` null): an unknown count, so its queue must not be wiped.
  Future<({bool reported, int? count})> _watchReport() async {
    final raw = await _channel.watchQueue();
    return (reported: raw != null, count: parseWatchQueueReport(raw));
  }

  /// [unsent]: `Desligar relógio` only (see [encodeWatchWipe]).
  Future<void> _sendWipe(WatchWipeScope scope, {bool notOptedIn = false, int? unsent}) async {
    // The application context is latest-state: a routine wipe must never replace a full wipe the watch may not
    // have received yet (wipe all ⊇ routine). After (or over) a full wipe it is sent as a full wipe carrying the
    // new reason, so a signed-in account without the opt-in never reads "sign in" (review of the device fix).
    // Nothing repeats itself.
    final due = _wipeDue;
    final allSent = _lastSent == _Sent.wipeAll || _lastSent == _Sent.wipeAllNotOptedIn;
    final merged = due == WatchWipeScope.all || (due == null && allSent)
        ? WatchWipeScope.all
        : scope;
    final mergedUnsent = merged != WatchWipeScope.all
        ? null
        : scope == WatchWipeScope.all
        ? unsent
        : due == WatchWipeScope.all
        ? _wipeDueUnsent
        : _lastSentUnsent;
    if (due == null &&
        _lastSent == _sentFor(merged, notOptedIn) &&
        _lastSentUnsent == mergedUnsent) {
      return;
    }
    // Persist first (all ⊇ routine): a failed send is retried on resume, on the next channel success and before
    // any new export, and cleared only once a send succeeds.
    _wipeDueNotOptedIn = notOptedIn;
    final store = _ref.read(freyaWatchOptInStoreProvider);
    if (merged != due || mergedUnsent != _wipeDueUnsent) {
      _wipeDue = merged;
      _wipeDueUnsent = mergedUnsent;
      await store.writeWipeDue(merged, unsent: mergedUnsent);
    }
    await _flushWipe();
  }

  /// Sends the pending wipe, if any. True when none is left.
  Future<bool> _flushWipe() async {
    final scope = _wipeDue;
    if (scope == null) {
      return true;
    }
    final notOptedIn = _wipeDueNotOptedIn;
    final unsent = _wipeDueUnsent;
    final ok = await _channel.updateContext(
      encodeWatchWipe(scope, notOptedIn: notOptedIn, unsent: unsent),
    );
    _logger.fine(
      'watch wipe ${scope.name}${notOptedIn ? ' (not opted in)' : ''}: ${ok ? 'sent' : 'not sent (kept due)'}',
    );
    if (!ok) {
      return false;
    }
    _lastSent = _sentFor(scope, notOptedIn);
    _lastSentUnsent = unsent;
    _lastKey = null;
    if (_wipeDue == scope) {
      _wipeDue = null;
      _wipeDueNotOptedIn = false;
      _wipeDueUnsent = null;
      final store = _ref.read(freyaWatchOptInStoreProvider);
      await store.writeWipeDue(null);
    }
    return true;
  }

  /// Resume / watch reachable: retry an undelivered wipe.
  void resendWipeDue() {
    if (!_started || _disposed || _wipeDue == null) {
      return;
    }
    unawaited(_enqueue(_flushWipe));
  }

  Future<void> _export() async {
    final owner = _owner;
    if (!_writable || owner == null || !_optInLoaded) {
      return;
    }
    if (!await _flushWipe()) {
      return; // an undelivered wipe goes first; a copy must never overtake it
    }
    if (!optedIn) {
      // W-F5: nothing is exported for an account without the opt-in; the watch drops any routine it holds and
      // says how to turn the opt-in on.
      await _sendWipe(WatchWipeScope.routine, notOptedIn: true);
      await _sendAckOnly(owner);
      return;
    }
    final importer = await this.importer();
    final db = _ref.read(driftPowerSyncDatabase);
    final units = await loadWatchUnits(db);
    final base = await (_readInputsOverride ?? _readInputs)(owner, _ownerName, units);
    if (base == null || owner != _owner) {
      return;
    }
    final inputs = WatchExportInputs(
      now: base.now,
      zone: base.zone,
      locale: base.locale,
      owner: owner,
      ownerName: _ownerName,
      routines: base.routines,
      sessions: base.sessions,
      exerciseName: base.exerciseName,
      units: units,
      trainingWeekdays: base.trainingWeekdays,
      trainingDaysSince: base.trainingDaysSince,
      acked: await importer.acked(owner),
      lastAckAt: await importer.lastAckAt(owner),
      review: await importer.reviewCount(owner),
      plateStep: base.plateStep,
      defaultRestSeconds: base.defaultRestSeconds,
    );
    final copy = buildWatchCopy(inputs);
    final json = encodeWatchCopy(copy);
    final key = watchCopyContentKey(json);
    if (key == _lastKey && _lastSent == _Sent.copy) {
      return;
    }
    // Refs first: an event may arrive right after the watch gets this copy (W-F3).
    await importer.ledger.addRefs(owner, watchCopyRefs(copy), clock.now());
    await importer.ledger.setOwnerName(owner, _ownerName, clock.now());
    final ok = await _channel.updateContext(json);
    _logger.fine(
      'watch copy: ${ok ? 'sent' : 'not sent'} (${(copy['days']! as List).length} days)',
    );
    if (ok) {
      _lastKey = key;
      _lastSent = _Sent.copy;
    }
  }

  Future<void> _sendAckOnly(String owner) async {
    final importer = await this.importer();
    final acked = await importer.acked(owner);
    if (acked.isEmpty) {
      return;
    }
    final ok = await _channel.transferAck(
      encodeWatchAck(acked, await importer.lastAckAt(owner), await importer.reviewCount(owner)),
    );
    if (ok) {
      await _flushWipe(); // the channel works again
    }
  }

  /// The app's providers → export inputs; null while the selected routine still has to be hydrated (the watch
  /// keeps its previous copy instead of getting an empty one).
  Future<WatchExportInputs?> _readInputs(String owner, String ownerName, WatchUnits units) async {
    final routines = _ref.read(routinesRiverpodProvider).value?.routines;
    final sessions = _ref.read(workoutSessionProvider).value;
    if (routines == null || sessions == null) {
      return null; // a listener fires when they arrive
    }
    final zone = watchExportZone(
      owned: _ref.read(ownerTimeZoneProvider),
      device: _deviceZone,
      deviceFailed: _deviceZoneFailed || !listenSources,
    );
    if (zone == null) {
      return null; // the device zone lookup is still running; it re-exports when done
    }
    final now = clock.now();
    final r = selectFreyaRoutine(routines, freyaDayIn(now, zone)).routine;
    if (r != null && !r.isHydrated) {
      final id = r.id;
      if (id != null && _ref.read(networkStatusProvider) && _hydrateTried.add(id)) {
        unawaited(_hydrate(id));
      }
      return null;
    }
    final locale = _ref.read(appSettingsProvider).value?.userLocale;
    final pt = freyaIsPt(locale ?? PlatformDispatcher.instance.locale);
    final exercises = _ref.read(exercisesProvider).value;
    return WatchExportInputs(
      now: now,
      zone: zone,
      locale: pt ? 'pt' : 'en',
      owner: owner,
      ownerName: ownerName,
      routines: routines,
      sessions: sessions,
      exerciseName: (id) => exercises?.getByIdOrNull(id)?.getTranslation(pt ? 'pt' : 'en').name,
      units: units,
      trainingWeekdays: _ref.read(freyaTrainingWeekdaysProvider),
      trainingDaysSince: _ref.read(freyaTrainingDaysSinceProvider),
      defaultRestSeconds: await watchSavedDefaultRest(),
    );
  }

  Future<void> _hydrate(int id) async {
    try {
      await _ref.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(id);
    } catch (e) {
      _logger.fine('watch: routine not hydrated (${e.runtimeType})');
    }
    _changed();
  }

  // --- import, confirmation, ack ------------------------------------------------------------------------------

  /// A scan of the inbox (start, resume, `inboxChanged`, login).
  void scanNow() {
    if (!_started || _disposed) {
      return;
    }
    unawaited(_enqueue(_scan));
  }

  Future<void> _scan() async {
    final blocked = _scanBlockedUntil;
    if (blocked != null && clock.now().isBefore(blocked)) {
      return; // between `Sair e apagar` and the auth change: nothing may be imported again
    }
    final importer = await this.importer();
    final owner = _writable ? _owner : null;
    final report = await importer.scan(owner: owner, optedIn: optedIn);
    if (owner != null) {
      await importer.confirm(owner: owner, lastSyncedAt: _lastSyncedAt);
    }
    await _refreshStatus();
    if (report.changed) {
      _changed();
    }
  }

  /// Every sync status change (plan §3.3.5): confirm, then deliver acks.
  void onSynced(DateTime? lastSyncedAt) {
    _lastSyncedAt = lastSyncedAt;
    if (!_started || _disposed || lastSyncedAt == null) {
      return;
    }
    unawaited(
      _enqueue(() async {
        final owner = _writable ? _owner : null;
        if (owner == null) {
          return;
        }
        final changed = await (await importer()).confirm(owner: owner, lastSyncedAt: lastSyncedAt);
        if (changed) {
          await _refreshStatus();
          if (optedIn) {
            _changed();
          } else {
            await _sendAckOnly(owner);
          }
        }
      }),
    );
  }

  Future<void> _refreshStatus() async {
    final importer = await this.importer();
    final owner = _writable ? _owner : null;
    final names = <String>[];
    for (final o in (await importer.mismatchedOwners()).keys) {
      if (o != owner) {
        names.add(await importer.ledger.ownerName(o) ?? '');
      }
    }
    _publish(
      _status.copyWith(
        loggedIn: owner != null,
        optedIn: optedIn,
        review: owner == null ? 0 : await importer.reviewCount(owner),
        unconfirmed: max(await importer.unconfirmedCount(), await _watchUnsent() ?? 0),
        sessionOpen: owner != null && await importer.sessionOpen(owner),
        mismatchNames: names,
      ),
    );
  }

  /// Re-reads the counts (after a Revisar action).
  Future<void> refresh({bool export = true}) async {
    await _enqueue(_refreshStatus);
    if (export) {
      await _enqueue(() async {
        final owner = _owner;
        if (owner == null) {
          return;
        }
        if (optedIn) {
          await _export();
        } else {
          await _sendAckOnly(owner);
        }
      });
    }
  }

  // --- UI actions ---------------------------------------------------------------------------------------------

  /// `Usar o Apple Watch` (W-F5): stores this account's owner tag; off sends the routine wipe.
  Future<void> setOptIn(bool on) => _enqueue(() async {
    final owner = _owner;
    if (owner == null) {
      return;
    }
    _optInOwner = on ? owner : null;
    _optInLoaded = true;
    await _ref.read(freyaWatchOptInStoreProvider).write(_optInOwner);
    _lastKey = null;
    if (on) {
      if (_lastSent == _Sent.wipeAll || _lastSent == _Sent.wipeAllNotOptedIn) {
        _lastSent = _Sent.none; // a new opt-in after `Desligar relógio` may export again
      }
      await (await importer()).requeueNotOptedIn(owner);
      await _scan();
      await _export();
    } else {
      await _sendWipe(WatchWipeScope.routine, notOptedIn: true);
      await _refreshStatus();
    }
  });

  Future<WatchStartResult> startOnWatch() => _channel.startWatchApp();

  /// W-D11 count for the logout warning: what the confirmed logout deletes for this account.
  Future<WatchLogoutCount> logoutCount() async {
    await _queue;
    final owner = _owner;
    if (owner == null) {
      return const WatchLogoutCount();
    }
    final n = await (await importer()).logoutCount(owner);
    // Sets still on the watch never reached the phone's count: the watch's report shows them too.
    final report = await _watchReport();
    return n.withWatch(unsent: report.count ?? 0, unknown: report.reported && report.count == null);
  }

  /// A Revisar action, serialized with imports and confirmations (never concurrent with a scan).
  Future<T> run<T>(Future<T> Function(WatchImporter importer) job) {
    final done = Completer<T>();
    unawaited(
      _enqueue(() async {
        try {
          done.complete(await job(await importer()));
        } catch (e, st) {
          done.completeError(e, st);
        }
      }),
    );
    return done.future;
  }

  /// The explicit logout, after the warning (or with nothing to warn about). [wipeAll] only after `Sair e apagar`
  /// (W-F4): it also clears the watch queue. Inbox scans stay blocked until the auth change lands (at most 1 min).
  Future<void> onLogoutConfirmed({required bool wipeAll}) {
    _scanBlockedUntil = clock.now().add(const Duration(minutes: 1));
    return _enqueue(() async {
      final owner = _owner;
      try {
        await beforeLogoutWipe?.call();
      } catch (e) {
        _logger.warning('watch link not closed before the wipe (${e.runtimeType})');
      }
      if (owner != null) {
        await (await importer()).wipeForLogout(owner);
      }
      if (wipeAll) {
        await _sendWipe(WatchWipeScope.all);
      } else {
        await _sendWipe(WatchWipeScope.routine);
      }
      if (owner != null) {
        await _clearOptIn(owner);
      }
      await _refreshStatus();
    });
  }

  /// `Desligar relógio` (plan §14): only at 0 unconfirmed items and with no watch workout running (wipe:all would
  /// end it and cancel its transfers); sends `wipe:"all"` and turns the opt-in off.
  Future<WatchTurnOffResult> turnOff() async {
    var result = const WatchTurnOffResult();
    await _enqueue(() async {
      final imp = await importer();
      final owner = _owner;
      // Events still on the watch never reached the phone's count: the watch's own report covers them (a watch
      // that doesn't report gets the wipe as before).
      final report = await _watchReport();
      result = WatchTurnOffResult(
        unconfirmed: max(await imp.unconfirmedCount(), report.count ?? 0),
        sessionOpen: owner != null && await imp.sessionOpen(owner),
      );
      if (!result.done) {
        return;
      }
      // Still signed in: the watch says how to turn it back on, not "sign in". `unsent: 0` (what was shown) only
      // to a watch that reported (an unreadable report too: the count is unknown): it keeps whatever it holds.
      await _sendWipe(
        WatchWipeScope.all,
        notOptedIn: owner != null,
        unsent: report.reported ? 0 : null,
      );
      if (owner != null) {
        await _clearOptIn(owner);
      }
      await _refreshStatus();
    });
    return result;
  }
}
