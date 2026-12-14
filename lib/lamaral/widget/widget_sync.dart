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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.5

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';

final _logger = Logger('Freya.widget');

/// "pt" for any pt* locale (the app's setting, else the system's), "en" otherwise.
String freyaWidgetLanguage(Locale? userLocale, Locale platform) =>
    freyaIsPt(userLocale ?? platform) ? 'pt' : 'en';

/// What the settings tile and sheet show.
@immutable
class FreyaWidgetStatus {
  const FreyaWidgetStatus({
    this.placedSmall = 0,
    this.placedMedium = 0,
    this.weightOn = 0,
    this.supported = true,
    this.available = true,
    this.lastWrite,
    this.daysFetchedAt,
    this.lastError,
  });

  final int placedSmall;
  final int placedMedium;

  /// Placed widgets with "Mostrar peso" on.
  final int weightOn;

  /// False on iOS < 17 (no widget possible).
  final bool supported;

  /// False when the native side is absent (MissingPluginException).
  final bool available;
  final DateTime? lastWrite;
  final DateTime? daysFetchedAt;

  /// 'app-group' when the App Group container is missing (the entitlement, spike S3).
  final String? lastError;

  int get placed => placedSmall + placedMedium;

  FreyaWidgetStatus copyWith({
    int? placedSmall,
    int? placedMedium,
    int? weightOn,
    bool? supported,
    bool? available,
    DateTime? lastWrite,
    DateTime? daysFetchedAt,
    String? lastError,
    bool clearLastWrite = false,
    bool clearError = false,
  }) => FreyaWidgetStatus(
    placedSmall: placedSmall ?? this.placedSmall,
    placedMedium: placedMedium ?? this.placedMedium,
    weightOn: weightOn ?? this.weightOn,
    supported: supported ?? this.supported,
    available: available ?? this.available,
    lastWrite: clearLastWrite ? null : (lastWrite ?? this.lastWrite),
    daysFetchedAt: clearLastWrite ? null : (daysFetchedAt ?? this.daysFetchedAt),
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

class FreyaWidgetStatusNotifier extends Notifier<FreyaWidgetStatus> {
  @override
  FreyaWidgetStatus build() => const FreyaWidgetStatus();

  // ignore: use_setters_to_change_properties
  void set(FreyaWidgetStatus s) => state = s;
}

final freyaWidgetStatusProvider = NotifierProvider<FreyaWidgetStatusNotifier, FreyaWidgetStatus>(
  FreyaWidgetStatusNotifier.new,
);

/// The widget controller, kept alive by WidgetModule.start (main engine only: the notification background engine
/// never builds MainApp, so it never exists there).
final freyaWidgetSyncProvider = Provider<FreyaWidgetSync>((ref) {
  final s = FreyaWidgetSync(ref);
  ref.onDispose(s.dispose);
  s.start();
  return s;
});

Future<String?> _detectDeviceZone() async => (await FlutterTimezone.getLocalTimezone()).identifier;

/// Listens to the app's local data, builds the snapshot (plan §5.3), merges it with the last one (§5.4) and writes
/// it through the channel on a serial queue. Clears the file at once on a real logout or an account change (§5.5).
class FreyaWidgetSync {
  FreyaWidgetSync(
    this._ref, {
    FreyaWidgetChannel? channel,
    Future<String?> Function()? deviceZone,
    bool? platformSupported,
    this.listenLifecycle = true,
  }) : _channelOverride = channel,
       _deviceZoneOf = deviceZone ?? _detectDeviceZone,
       _platformSupported =
           platformSupported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  static const debounce = Duration(seconds: 2);
  static const rehydrateAfter = Duration(minutes: 10);
  static const configsMaxAge = Duration(seconds: 60);

  /// A second configurations query after a resume: WidgetKit may report an "Editar widget" change (Mostrar peso)
  /// only a moment after the app comes back.
  static const resumeRequery = Duration(seconds: 5);

  final Ref _ref;
  final FreyaWidgetChannel? _channelOverride;
  final Future<String?> Function() _deviceZoneOf;
  final bool _platformSupported;
  final bool listenLifecycle;

  FreyaWidgetChannel get _channel => _channelOverride ?? _ref.read(freyaWidgetChannelProvider);

  bool _started = false;
  bool _disposed = false;
  AppLifecycleListener? _life;

  /// The owner tag last seen while loggedIn; null at process start and after a real logout.
  String? _owner;

  /// The last AsyncData status was loggedIn (writes allowed).
  bool _writable = false;
  Timer? _debounce;
  Timer? _requery;

  /// A cold start straight into loggedOut cleared the file once (security review F2).
  bool _clearedLoggedOutAtStart = false;

  /// The file was cleared because no Freya widget is placed (N3); reset when one is placed again.
  bool _clearedNoWidgets = false;

  /// Bumped by every clear: work started before it never writes afterwards.
  int _gen = 0;
  Future<void> _queue = Future.value();

  bool _previousRead = false;
  FreyaWidgetSnapshot? _lastWritten;
  String? _lastKey;
  DateTime? _daysFetchedAt;
  final _attempted = <int>{};
  final _inFlight = <int>{};

  FreyaWidgetConfigs? _configs;
  DateTime? _configsAt;
  bool _unsupported = false;
  bool _unavailable = false;
  bool _clearedUnsupported = false;
  String? _deviceZone;

  ProviderSubscription<AsyncValue<MeasurementCategory?>>? _categorySub;
  StreamSubscription<List<MeasurementEntry>>? _entrySub;
  String? _categoryId;
  String _categoryUnit = 'kg';
  MeasurementEntry? _latestEntry;
  bool _weightKnown = false;

  FreyaWidgetStatus _status = const FreyaWidgetStatus();

  /// Never changes another provider synchronously (start runs while freyaProvider builds).
  void _publish(FreyaWidgetStatus s) {
    _status = s;
    scheduleMicrotask(() {
      if (!_disposed) {
        _ref.read(freyaWidgetStatusProvider.notifier).set(_status);
      }
    });
  }

  void start() {
    if (_started || !_platformSupported) {
      return;
    }
    _started = true;
    _ref.listen<AsyncValue<AuthState>>(authProvider, _onAuth, fireImmediately: true);
    _ref.listen(routinesRiverpodProvider, (_, _) => _changed());
    _ref.listen(workoutSessionProvider, (_, _) => _changed());
    _ref.listen(exercisesProvider, (_, _) => _changed());
    _ref.listen(userProfileProvider, (_, _) => _changed());
    _ref.listen(ownerTimeZoneProvider, (_, _) => _changed());
    _ref.listen(appSettingsProvider.select((s) => s.value?.userLocale), (_, _) => _changed());
    _ref.listen(freyaTrainingWeekdaysProvider, (_, _) => _changed());
    _ref.listen(freyaTrainingDaysSinceProvider, (_, _) => _changed());
    _ref.listen(networkStatusProvider, (_, _) => _changed());
    if (listenLifecycle) {
      _life = AppLifecycleListener(onResume: () => unawaited(handleResume()));
    }
    unawaited(_init());
  }

  Future<void> _init() async {
    await _readDeviceZone();
    await _refreshConfigs();
    _changed();
  }

  Future<void> _readDeviceZone() async {
    try {
      _deviceZone = await _deviceZoneOf();
    } catch (e) {
      _logger.fine('device zone unavailable (${e.runtimeType})');
    }
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _requery?.cancel();
    _life?.dispose();
    _closeWeight();
  }

  // --- auth (plan §5.5 transition table) -------------------------------------------------------------------------
  void _onAuth(AsyncValue<AuthState>? _, AsyncValue<AuthState> next) {
    if (next is! AsyncData<AuthState>) {
      _writable = false; // loading / error: no write, no clear
      _debounce?.cancel();
      return;
    }
    final a = next.value;
    switch (a.status) {
      case AuthStatus.loggedIn:
        final tag = freyaOwnerTag(a.serverUrl ?? '', a.credential?.userId ?? '');
        if (_owner != null && _owner != tag) {
          _clearNow('account changed');
        }
        _owner = tag;
        _writable = true;
        _changed();
      case AuthStatus.loggedOut:
        _writable = false;
        if (_owner != null) {
          _clearNow('logged out');
          _owner = null;
        } else if (!_clearedLoggedOutAtStart) {
          // Security review F2 (plan §17.5): a process whose first status is loggedOut never saw an owner, but the
          // file may still hold the last account's routine and weight. Clear it once per process.
          _clearedLoggedOutAtStart = true;
          _clearNow('logged out at start');
        }
      case AuthStatus.appUpdateRequired ||
          AuthStatus.serverUpdateRequired ||
          AuthStatus.powerSyncUnreachable:
        _writable = false; // the file keeps the last good snapshot
        _debounce?.cancel();
    }
  }

  /// Immediate: bypasses the debounce and cancels a pending write; the clear is queued behind any earlier write.
  void _clearNow(String why) {
    _logger.fine('clearing the widget ($why)');
    _debounce?.cancel();
    _gen++;
    _lastWritten = null;
    _previousRead = true; // the file is gone: nothing to merge with
    _lastKey = null;
    _daysFetchedAt = null;
    _attempted.clear();
    _closeWeight();
    _publish(_status.copyWith(clearLastWrite: true));
    _queue = _queue.then((_) async {
      try {
        await _channel.clear();
      } catch (e) {
        _logger.fine('clear failed (${e.runtimeType})');
      }
    });
  }

  // --- inputs ----------------------------------------------------------------------------------------------------
  bool get _active => _started && !_disposed && _writable && !_unsupported && !_unavailable;

  void _changed() {
    if (!_active) {
      return;
    }
    _maybeHydrate();
    _debounce?.cancel();
    _debounce = Timer(debounce, () => unawaited(_writeNow()));
  }

  String _zone() => _ref.read(ownerTimeZoneProvider) ?? _deviceZone ?? '';

  /// Plan §5.5 hydration: the ACTIVE (or next future) routine, not routines.first; once per routine per process
  /// unless [resume] finds the last fetch ≥ 10 min old (the trainer's web edits never arrive through PowerSync).
  void _maybeHydrate({bool resume = false}) {
    final routines = _ref.read(routinesRiverpodProvider).value?.routines;
    if (routines == null) {
      return;
    }
    final now = clock.now();
    final sel = selectFreyaRoutine(routines, freyaDayIn(now, _zone()));
    final r = sel.routine;
    final id = r?.id;
    if (r == null || id == null) {
      return;
    }
    if (r.isHydrated) {
      // Plan data lives only in memory (REST): hydrated in this process means fetched in this process. Set before
      // the network check (C6): offline, the days still have an age (the widget's stale rule needs it).
      _daysFetchedAt ??= now;
    }
    if (!_ref.read(networkStatusProvider) || _inFlight.contains(id)) {
      return;
    }
    final stale = _daysFetchedAt == null || now.difference(_daysFetchedAt!) >= rehydrateAfter;
    final due = (!r.isHydrated && !_attempted.contains(id)) || (resume && stale);
    if (!due) {
      return;
    }
    unawaited(_hydrate(id));
  }

  Future<void> _hydrate(int id) async {
    _attempted.add(id);
    _inFlight.add(id);
    final gen = _gen;
    try {
      await _ref.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(id);
      if (gen == _gen && !_disposed) {
        _daysFetchedAt = clock.now();
        _lastKey = null;
      }
    } catch (e) {
      _logger.fine('widget: routine not hydrated (${e.runtimeType}); keeping the previous days');
    } finally {
      _inFlight.remove(id);
    }
    _changed();
  }

  // --- configurations / weight -----------------------------------------------------------------------------------
  Future<void> _refreshConfigs({bool force = false}) async {
    if (_unavailable || _disposed) {
      return;
    }
    final at = _configsAt;
    if (!force && at != null && clock.now().difference(at) < configsMaxAge) {
      return;
    }
    final c = await _channel.configurations();
    _configsAt = clock.now();
    switch (c) {
      case FreyaWidgetConfigsOk(:final widgets):
        _configs = c;
        final mine = widgets.where((w) => w.kind == freyaWidgetKind);
        _publish(
          _status.copyWith(
            placedSmall: mine.where((w) => w.family == 'systemSmall').length,
            placedMedium: mine.where((w) => w.family == 'systemMedium').length,
            weightOn: mine.where((w) => w.showWeight).length,
            supported: true,
            available: true,
          ),
        );
      case FreyaWidgetConfigsUnsupported():
        // iOS < 17: no widget can show the file, so no health data goes to disk in this process.
        _unsupported = true;
        _debounce?.cancel();
        _publish(_status.copyWith(supported: false));
        if (!_clearedUnsupported) {
          _clearedUnsupported = true;
          _queue = _queue.then((_) async {
            try {
              await _channel.clear();
            } catch (_) {}
          });
        }
      case FreyaWidgetConfigsFailed(:final missingPlugin):
        _configs = c; // wantsWeight false (privacy wins, M6)
        if (missingPlugin) {
          _unavailable = true; // no more calls until the next resume
          _debounce?.cancel();
          _publish(_status.copyWith(available: false));
        }
    }
  }

  bool get _wantsWeight => switch (_configs) {
    final FreyaWidgetConfigsOk ok => ok.wantsWeight,
    _ => false,
  };

  /// Opened only while some placed widget wants the weight: nothing reads it otherwise.
  void _openWeight() {
    if (_categorySub != null) {
      return;
    }
    _categorySub = _ref.listen<AsyncValue<MeasurementCategory?>>(
      bodyWeightCategoryOnlyProvider,
      (_, next) => _onCategory(next),
      fireImmediately: true,
    );
  }

  void _onCategory(AsyncValue<MeasurementCategory?> next) {
    if (!next.hasValue) {
      return;
    }
    final cat = next.value;
    if (cat?.id == _categoryId && (_entrySub != null || cat == null)) {
      return;
    }
    unawaited(_entrySub?.cancel());
    _entrySub = null;
    _categoryId = cat?.id;
    _latestEntry = null;
    if (cat == null || cat.id == null) {
      _weightKnown = true; // no weight category synced: nothing to show
      _changed();
      return;
    }
    _weightKnown = false;
    _categoryUnit = cat.unit;
    _entrySub = _ref.read(measurementRepositoryProvider).watchEntries(cat.id!, limit: 1).listen(
      (entries) {
        _latestEntry = entries.firstOrNull;
        _weightKnown = true;
        _changed();
      },
      onError: (Object e) => _logger.fine('weight stream failed (${e.runtimeType})'),
    );
  }

  void _closeWeight() {
    _categorySub?.close();
    _categorySub = null;
    unawaited(_entrySub?.cancel());
    _entrySub = null;
    _categoryId = null;
    _latestEntry = null;
    _weightKnown = false;
  }

  // --- the write pipeline ----------------------------------------------------------------------------------------
  Future<void> _writeNow({bool force = false}) async {
    if (!_active) {
      return;
    }
    final gen = _gen;
    // C5: a placed widget may have just turned "Mostrar peso" on while the file has no weight: ask WidgetKit again
    // instead of trusting the 60 s cache (the widget shows "Peso: abra a Freya" until a write carries the weight).
    final cached = _configs;
    final bypass =
        cached is FreyaWidgetConfigsOk && cached.placed > 0 && _lastWritten?.weight == null;
    await _refreshConfigs(force: bypass);
    if (!_active || gen != _gen) {
      return;
    }
    final configs = _configs;
    if (configs is FreyaWidgetConfigsOk && configs.placed == 0) {
      // N3 data minimisation: no Freya widget placed → no health data in the App Group file.
      _clearForNoWidgets();
      return;
    }
    _clearedNoWidgets = false;
    final routines = _ref.read(routinesRiverpodProvider);
    final sessions = _ref.read(workoutSessionProvider);
    if (!routines.hasValue || !sessions.hasValue) {
      return; // a listener fires when they arrive
    }
    final wants = _wantsWeight;
    if (wants) {
      _openWeight();
    } else {
      _closeWeight();
    }
    if (!_previousRead) {
      final prev = await _channel.read();
      if (gen != _gen || !_active) {
        return;
      }
      if (!prev.definite) {
        // C3: locked — the file may exist; merging with "nothing" would drop its carried days. Retry later (the
        // next change or the resume).
        _logger.fine('widget read refused: protected data unavailable (retry later)');
        return;
      }
      _previousRead = true;
      _lastWritten = FreyaWidgetSnapshot.tryParse(prev.text);
    }
    final now = clock.now();
    final zone = _zone();
    final exercises = _ref.read(exercisesProvider).value;
    final profile = _ref.read(userProfileProvider).value;
    final inputs = FreyaWidgetInputs(
      now: now,
      zone: zone,
      languageCode: freyaWidgetLanguage(
        _ref.read(appSettingsProvider).value?.userLocale,
        PlatformDispatcher.instance.locale,
      ),
      routines: routines.value!.routines,
      sessions: sessions.value!,
      exerciseById: (id) => exercises?.getByIdOrNull(id),
      ownerTag: _owner ?? '',
      trainingWeekdays: _ref.read(freyaTrainingWeekdaysProvider),
      trainingDaysSince: _ref.read(freyaTrainingDaysSinceProvider),
      wantsWeight: wants,
      latestWeight: wants
          ? freyaWidgetWeightOf(
              _latestEntry,
              isMetric: profile?.isMetric ?? true,
              categoryUnit: _categoryUnit,
              zone: zone,
            )
          : null,
      weightKnown: !wants || _weightKnown,
      daysFetchedAt: _daysFetchedAt,
    );
    final merged = mergeFreyaWidgetSnapshot(
      _lastWritten,
      buildFreyaWidgetSnapshot(inputs),
      weightKnown: inputs.weightKnown,
      retarget: (days) => freyaWidgetTargets(inputs, days),
    );
    final json = encodeWithinBudget(merged, today: freyaDayIn(now, zone));
    final key = _contentKey(json);
    if (!force && key == _lastKey) {
      return;
    }
    _queue = _queue.then((_) async {
      if (gen != _gen || !_active) {
        return;
      }
      final r = await _channel.write(json);
      if (gen != _gen) {
        return; // C4: a clear (logout, account change) ran while this write was in flight: forget its result
      }
      _onWrite(r, merged, key);
    });
    await _queue;
  }

  /// N3: clears the file once while no Freya widget is placed; writes resume when one is placed (next resume or
  /// change re-reads the configurations).
  void _clearForNoWidgets() {
    if (_clearedNoWidgets) {
      return;
    }
    _clearedNoWidgets = true;
    _logger.fine('no Freya widget placed: clearing the widget file');
    _debounce?.cancel();
    _gen++;
    _lastWritten = null;
    _previousRead = true;
    _lastKey = null;
    _closeWeight();
    _publish(_status.copyWith(clearLastWrite: true));
    _queue = _queue.then((_) async {
      try {
        await _channel.clear();
      } catch (e) {
        _logger.fine('clear failed (${e.runtimeType})');
      }
    });
  }

  /// The JSON without writtenAt: identical content is never rewritten.
  static String _contentKey(String json) {
    final m = (jsonDecode(json) as Map<String, Object?>)..remove('writtenAt');
    return jsonEncode(m);
  }

  void _onWrite(FreyaWriteResult r, FreyaWidgetSnapshot merged, String key) {
    switch (r) {
      case FreyaWriteResult.written:
        _lastWritten = merged;
        _lastKey = key;
        _publish(
          _status.copyWith(lastWrite: clock.now(), daysFetchedAt: _daysFetchedAt, clearError: true),
        );
      case FreyaWriteResult.protectedDataUnavailable:
        _logger.fine('widget write refused: protected data unavailable (retry on resume)');
      case FreyaWriteResult.noContainer:
        _logger.warning('widget write refused: no App Group container (entitlement missing?)');
        _publish(_status.copyWith(lastError: 'app-group'));
      case FreyaWriteResult.unsupported:
        _unsupported = true;
        _publish(_status.copyWith(supported: false));
      case FreyaWriteResult.unavailable:
        _unavailable = true;
        _publish(_status.copyWith(available: false));
      case FreyaWriteResult.tooLarge || FreyaWriteResult.failed:
        _logger.warning('widget write failed ($r)');
    }
  }

  // --- lifecycle / UI ----------------------------------------------------------------------------------------------
  /// Resume: retry after a missing plugin or a refused write, re-read the device zone and the widget
  /// configurations, re-hydrate when the last fetch is ≥ 10 min old.
  Future<void> handleResume() async {
    if (!_started || _disposed) {
      return;
    }
    _unavailable = false;
    _lastKey = null; // a write refused while locked is retried
    await _readDeviceZone();
    await _refreshConfigs(force: true);
    if (!_active) {
      return;
    }
    _maybeHydrate(resume: true);
    _changed();
    // C5: once more a moment later (an "Editar widget" change may reach WidgetCenter after the resume).
    _requery?.cancel();
    _requery = Timer(resumeRequery, () async {
      if (_disposed) {
        return;
      }
      final before = _wantsWeight;
      final placedBefore = _placedNow;
      await _refreshConfigs(force: true);
      if (_active && (before != _wantsWeight || placedBefore != _placedNow)) {
        _changed();
      }
    });
  }

  int? get _placedNow => switch (_configs) {
    final FreyaWidgetConfigsOk ok => ok.placed,
    _ => null,
  };

  /// The sheet's "Atualizar widget agora": re-hydrate (online) and write now.
  Future<void> refreshNow({bool rehydrate = true}) async {
    if (!_started || _disposed) {
      return;
    }
    _unavailable = false;
    await _refreshConfigs(force: true);
    if (!_active) {
      return;
    }
    if (rehydrate && _ref.read(networkStatusProvider)) {
      final routines = _ref.read(routinesRiverpodProvider).value?.routines;
      final id = routines == null
          ? null
          : selectFreyaRoutine(routines, freyaDayIn(clock.now(), _zone())).routine?.id;
      if (id != null && !_inFlight.contains(id)) {
        await _hydrate(id);
      }
    }
    _debounce?.cancel();
    await _writeNow(force: true);
  }
}
