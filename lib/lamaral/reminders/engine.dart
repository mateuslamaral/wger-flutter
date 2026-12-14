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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/database/powersync/powersync.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/ids.dart';
import 'package:wger/lamaral/reminders/open_workout.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/rules.dart';
import 'package:wger/lamaral/reminders/scheduler.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/texts.dart';
import 'package:wger/lamaral/reminders/zone.dart';
import 'package:wger/lamaral/router.dart';

final _logger = Logger('Freya.reminders');

enum ReplanReason {
  started,
  resumed,
  dataChanged,
  pendingEdge,
  settingsChanged,
  authChanged,
  localeChanged,
}

const _backgroundStates = {
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
  AppLifecycleState.detached,
};

const _dataDebounce = Duration(seconds: 2);
const _settingsDebounce = Duration(milliseconds: 300);

/// Schedules the reminders (freya-reminders-PLAN.md §10): foreground replans re-add every planned id and cancel
/// only stale ones; a hide touches only id 1001; nothing happens before the first foreground of the process.
/// All operations run one after the other through a single queue.
class RemindersEngine {
  RemindersEngine(
    this._ref, {
    ReminderScheduler? scheduler,
    Future<ResolvedZone> Function()? zone,
    AppLifecycleState? Function()? lifecycle,
    bool? platformSupported,
    bool listenLifecycle = true,
  }) : _scheduler = scheduler ?? _ref.read(reminderSchedulerProvider),
       _zoneOf = zone,
       _lifecycle = lifecycle ?? (() => WidgetsBinding.instance.lifecycleState),
       _platformSupported =
           platformSupported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
    if (!_platformSupported) {
      return;
    }
    _foregroundSeen = _lifecycle() == AppLifecycleState.resumed;
    if (listenLifecycle) {
      _listener = AppLifecycleListener(
        onHide: _handleHide,
        onPause: _handlePause,
        onResume: _handleResume,
      );
    }
    _listen();
    if (_foregroundSeen) {
      unawaited(replan(ReplanReason.started));
    }
  }

  final Ref _ref;
  final ReminderScheduler _scheduler;
  final Future<ResolvedZone> Function()? _zoneOf;
  final AppLifecycleState? Function() _lifecycle;
  final bool _platformSupported;

  AppLifecycleListener? _listener;
  Future<void> _queue = Future.value();
  bool _foregroundSeen = false;
  bool _dirty = false;
  bool _hideHandled = false;
  bool _disposed = false;
  final _timers = <String, Timer>{};

  /// Pending-upload state: null until the first emission (the baseline).
  bool? _lastNonEmpty;
  int _latestCount = 0;

  /// Cached by the last foreground replan for the hide path (no plugin/prefs/zone call at hide).
  ResolvedZone? _lastZone;
  ReminderLang? _lastLang;

  /// Reasons of the replans that reached the planning step (tests).
  @visibleForTesting
  final replans = <ReplanReason>[];

  @visibleForTesting
  bool get dirty => _dirty;

  bool get _inBackground => _backgroundStates.contains(_lifecycle());

  void _listen() {
    _ref.listen(authProvider, (prev, next) {
      final a = prev?.value;
      final b = next.value;
      if (a?.status == b?.status &&
          a?.serverUrl == b?.serverUrl &&
          a?.credential?.userId == b?.credential?.userId) {
        return;
      }
      _request(ReplanReason.authChanged, Duration.zero);
    });
    _ref.listen(reminderSettingsProvider, (_, _) {
      _request(ReplanReason.settingsChanged, _settingsDebounce);
    });
    _ref.listen(reminderLangProvider, (_, _) {
      _request(ReplanReason.localeChanged, _settingsDebounce);
    });
    _ref.listen(routinesRiverpodProvider, (_, _) {
      _request(ReplanReason.dataChanged, _dataDebounce);
    });
    _ref.listen<AsyncValue<int>>(pendingUploadCountProvider, (_, next) {
      final c = next.value;
      if (c == null) {
        return;
      }
      _latestCount = c;
      _debounce('pending', _dataDebounce, _onPendingSettled);
    }, fireImmediately: true);
  }

  void _debounce(String key, Duration d, void Function() action) {
    _timers.remove(key)?.cancel();
    _timers[key] = Timer(d, () {
      _timers.remove(key);
      if (!_disposed) {
        action();
      }
    });
  }

  /// A listener while backgrounded only marks the plan dirty; the next resume replans anyway.
  void _request(ReplanReason reason, Duration debounce) {
    if (_disposed) {
      return;
    }
    if (!_foregroundSeen || _inBackground) {
      _dirty = true;
      return;
    }
    if (debounce == Duration.zero) {
      unawaited(replan(reason));
      return;
    }
    _debounce(reason.name, debounce, () => unawaited(replan(reason)));
  }

  /// Edge-only (0 ↔ >0); 3 → 4 → 2 is not an edge. The first emission is the baseline.
  void _onPendingSettled() {
    final nonEmpty = _latestCount > 0;
    final previous = _lastNonEmpty;
    _lastNonEmpty = nonEmpty;
    if (previous == nonEmpty) {
      return;
    }
    unawaited(
      _enqueue(() async {
        final store = _ref.read(reminderSettingsStoreProvider);
        final e = await store.r6Episode();
        if (nonEmpty && e.pendingSince == null) {
          await store.setR6Episode(R6Episode(pendingSince: clock.now().toUtc()));
        } else if (!nonEmpty && (e.pendingSince != null || e.firesAt != null)) {
          await store.setR6Episode(const R6Episode());
        } else if (previous == null) {
          return; // baseline matches what is stored: the started replan covers it
        }
        if (!_foregroundSeen || _inBackground) {
          _dirty = true;
          return;
        }
        await _replan(ReplanReason.pendingEdge);
      }),
    );
  }

  Future<void> _enqueue(Future<void> Function() op) {
    final next = _queue.then((_) => op());
    _queue = next.catchError((Object e, StackTrace st) {
      _logger.warning('reminders operation failed', e, st);
    });
    return _queue;
  }

  /// Foreground only; re-adds the planned ids (same id replaces), then cancels only ids no longer planned.
  Future<void> replan(ReplanReason reason) => _enqueue(() => _replan(reason));

  Future<void> _replan(ReplanReason reason) async {
    if (_disposed || !_platformSupported) {
      return;
    }
    if (!_foregroundSeen || _inBackground) {
      _dirty = true;
      return;
    }
    final auth = _ref.read(authProvider);
    if (!auth.hasValue) {
      _dirty = true; // still loading: the auth listener replans
      return;
    }
    final a = auth.value!;
    if (a.status != AuthStatus.loggedIn) {
      await _cancelRange();
      _dirty = false;
      return;
    }
    final store = _ref.read(reminderSettingsStoreProvider);
    if (await store.ensureOwner('${a.serverUrl ?? ''}|${a.credential?.userId ?? ''}')) {
      _logger.info('reminders: another user logged in, settings reset');
      _ref.invalidate(reminderSettingsProvider);
      await _cancelRange();
    }
    final routines = _ref.read(routinesRiverpodProvider);
    if (!routines.hasValue) {
      _dirty = true; // unknown routines must never cancel R5/R8; the routines listener replans
      return;
    }
    final settings = await _ref.read(reminderSettingsProvider.future);
    replans.add(reason);
    if (!settings.anyPushEnabled) {
      await _cancelRange();
      _dirty = false;
      return;
    }
    await _scheduler.ensureReady();
    if (await _scheduler.permissionEnabled() == false) {
      await _cancelRange();
      _dirty = false;
      return;
    }
    final zone = await (_zoneOf ?? _deviceZone)();
    final lang = _ref.read(reminderLangProvider);
    _lastZone = zone;
    _lastLang = lang;
    var r6 = await store.r6Episode();
    final now = clock.now();
    final plan = planForeground(
      PlanInput(
        now: now,
        zone: zone,
        settings: settings,
        routines: routines.value!.routines,
        pendingUploads: _latestCount,
        r6: r6,
        texts: ReminderTexts.of(lang),
      ),
    );
    final before = (await _scheduler.pending()).map((p) => p.id).where(isReminderId).toSet();
    for (final p in plan) {
      try {
        await _scheduler.schedule(p);
      } catch (e, st) {
        _logger.warning('reminder ${p.id} not scheduled', e, st);
        continue;
      }
      if (p.id == kReminderIdR6 && !r6.scheduledForThisEpisode) {
        r6 = R6Episode(
          pendingSince: r6.pendingSince,
          lastFiredFor: r6.pendingSince,
          firesAt: p.at.toUtc(),
        );
        await store.setR6Episode(r6);
      }
    }
    final keep = {...plan.map((p) => p.id), if (settings.testMode) ...kReminderTestIds};
    for (final id in before.difference(keep)) {
      await _scheduler.cancel(id);
    }
    await store.saveLastPlan(zone.location.name, zone.fallback, now, [for (final p in plan) p.id]);
    _dirty = false;
  }

  Future<ResolvedZone> _deviceZone() =>
      resolveDeviceZone(ownerZone: _ref.read(ownerTimeZoneProvider));

  void _handleHide() {
    _hideHandled = true;
    unawaited(onHidden());
  }

  void _handlePause() {
    if (!_hideHandled) {
      _hideHandled = true;
      unawaited(onHidden());
    }
  }

  void _handleResume() {
    _hideHandled = false;
    unawaited(onResumed());
  }

  /// Touches only 1001: at most one zonedSchedule; no pending(), no cancel, no permission call. Reads the gym state
  /// synchronously, in the hide callback.
  Future<void> onHidden() {
    if (_disposed || !_platformSupported || !_foregroundSeen) {
      return Future.value();
    }
    final settings = _ref.read(reminderSettingsProvider).value;
    if (settings == null || !settings.r1Enabled) {
      return Future.value();
    }
    final visible = _ref.read(gymModeVisibleProvider);
    final open = visible ? openWorkoutAtHide(_ref.read(gymStateProvider), visible: true) : null;
    final now = clock.now();
    final r = planR1(
      now: now,
      hiddenAt: now,
      open: open,
      settings: settings,
      zone: _lastZone ?? resolveZone(null, _ref.read(ownerTimeZoneProvider)),
      texts: ReminderTexts.of(_lastLang ?? _ref.read(reminderLangProvider)),
    );
    if (r == null) {
      return Future.value();
    }
    return _enqueue(() => _scheduler.schedule(r));
  }

  /// cancel(1001) first, then a full replan.
  Future<void> onResumed() {
    if (_disposed || !_platformSupported) {
      return Future.value();
    }
    _foregroundSeen = true;
    return _enqueue(() async {
      await _scheduler.cancel(kReminderIdR1);
      await _replan(ReplanReason.resumed);
    });
  }

  Future<void> cancelRange() => _enqueue(_cancelRange);

  Future<void> _cancelRange() async {
    final ids = {...kReminderKnownIds};
    try {
      ids.addAll((await _scheduler.pending()).map((p) => p.id).where(isReminderId));
    } catch (e) {
      _logger.info('pending reminders unreadable (${e.runtimeType}); cancelling the known ids');
    }
    for (final id in ids) {
      await _scheduler.cancel(id);
    }
  }

  /// Test mode: ids 1090–1093 at now + 1 min, one per lock-screen text, refused while ≥ 8 of ours are pending.
  Future<void> scheduleTestSamples() => _enqueue(() async {
    if (_disposed || !_platformSupported) {
      return;
    }
    if ((await _scheduler.pending()).where((p) => isReminderId(p.id)).length >= kReminderBudget) {
      _logger.info('test samples refused: reminder budget reached');
      return;
    }
    await _scheduler.ensureReady();
    final zone = _lastZone ?? await (_zoneOf ?? _deviceZone)();
    final texts = ReminderTexts.of(_lastLang ?? _ref.read(reminderLangProvider));
    final now = clock.now();
    final at = wallClockIn(zone, now.add(const Duration(minutes: 1)));
    final active = activeRoutineOn(
      _ref.read(routinesRiverpodProvider).value?.routines ?? const [],
      todayIn(zone, now),
    );
    final samples = [
      (
        kReminderTestIds[0],
        texts.openWorkout,
        active?.id == null ? const FreyaWeekTarget() : FreyaRoutineTarget(active!.id!),
        false,
      ),
      (kReminderTestIds[1], texts.unsynced, const FreyaSyncTarget(), false),
      (kReminderTestIds[2], texts.weeklySummary, const FreyaWeekTarget(), true),
      (kReminderTestIds[3], texts.programEnding, const FreyaRemindersSettingsTarget(), true),
    ];
    for (final (id, body, target, passive) in samples) {
      await _scheduler.schedule(
        PlannedReminder(
          id: id,
          at: at,
          repeat: ReminderRepeat.none,
          title: texts.title,
          body: body,
          payload: freyaPayload(target),
          passive: passive,
        ),
      );
    }
  });

  Future<List<PendingReminder>> diagnostics() async {
    if (!_platformSupported) {
      return const [];
    }
    return [
      for (final p in await _scheduler.pending())
        if (isReminderId(p.id)) p,
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  void dispose() {
    _disposed = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _listener?.dispose();
    _listener = null;
  }
}

final remindersEngineProvider = Provider<RemindersEngine>((ref) {
  final engine = RemindersEngine(ref);
  ref.onDispose(engine.dispose);
  return engine;
});

/// Janitor body (feature off): pending ∩ 1000–1099 → cancel each; id 1 untouched.
Future<void> cancelFreyaReminders(ReminderScheduler s) async {
  await s.ensureReady();
  for (final p in await s.pending()) {
    if (isReminderId(p.id)) {
      await s.cancel(p.id);
    }
  }
}
