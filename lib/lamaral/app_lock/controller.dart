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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2 (C10a–C10d)

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/lamaral/app_lock/channel.dart';
import 'package:wger/lamaral/app_lock/rules.dart';

final _logger = Logger('FreyaAppLock');

const freyaAppLockPrefsKey = 'freya.app_lock.enabled';

/// The user's setting (default off).
class FreyaAppLockStore {
  FreyaAppLockStore([this._injected]);

  final SharedPreferencesAsync? _injected;
  late final SharedPreferencesAsync _prefs = _injected ?? SharedPreferencesAsync();

  Future<bool> read() async => (await _prefs.getBool(freyaAppLockPrefsKey)) ?? false;

  Future<void> write(bool on) => _prefs.setBool(freyaAppLockPrefsKey, on);
}

final freyaAppLockStoreProvider = Provider<FreyaAppLockStore>(
  (ref) => FreyaAppLockStore(),
);

/// Gym pause input (C10c): gym mode visible + the time of its last activity (workout start, a rest timer start,
/// a set marked done). Fed by the module's workout surface.
class FreyaGymActivity extends Notifier<({bool visible, DateTime? last})> {
  @override
  ({bool visible, DateTime? last}) build() => (visible: false, last: null);

  void report({required bool visible, DateTime? activity}) {
    final last = state.last;
    final next = activity == null || (last != null && !activity.isAfter(last)) ? last : activity;
    if (visible != state.visible || next != last) {
      state = (visible: visible, last: next);
    }
  }
}

final freyaGymActivityProvider =
    NotifierProvider<FreyaGymActivity, ({bool visible, DateTime? last})>(
      FreyaGymActivity.new,
    );

@immutable
class FreyaLockUi {
  const FreyaLockUi({this.enabled = false, this.locked = false, this.ready = false});

  /// The user's setting, once read.
  final bool enabled;

  /// The Dart lock overlay is up (the native cover is up too).
  final bool locked;

  /// The setting has been read and the first decision taken.
  final bool ready;

  FreyaLockUi copyWith({bool? enabled, bool? locked, bool? ready}) => FreyaLockUi(
    enabled: enabled ?? this.enabled,
    locked: locked ?? this.locked,
    ready: ready ?? this.ready,
  );
}

/// Decides when the app locks and drives the native cover. Started by AppLockModule.start (after the first frame
/// is not required: the native cover is already up when the lock is on).
class FreyaAppLockController extends Notifier<FreyaLockUi> {
  AppLifecycleListener? _lifecycle;
  DateTime? _pausedAt;
  bool _fromBackground = false;
  bool _promptOnResume = false;
  bool _prompting = false;
  bool _started = false;

  /// Reason strings (PT-BR / EN) handed in by the module (it knows the locale).
  String Function() unlockReason = () => 'Desbloquear o Freya';

  FreyaAppLockChannel get _channel => ref.read(freyaAppLockChannelProvider);

  @override
  FreyaLockUi build() {
    ref.onDispose(() => _lifecycle?.dispose());
    return const FreyaLockUi();
  }

  Future<void> start() async {
    if (_started) {
      return;
    }
    _started = true;
    _channel.setHandler(onUnlocked: _nativeUnlocked);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    bool enabled;
    try {
      enabled = await ref.read(freyaAppLockStoreProvider).read();
    } catch (e, st) {
      _logger.warning('could not read the lock setting; keeping the lock on', e, st);
      enabled = true; // fail closed: the cover stays until an unlock
    }
    await _channel.setEnabled(enabled);
    state = state.copyWith(enabled: enabled);
    await _evaluate(coldStart: true);
    state = state.copyWith(ready: true);
    if (state.locked) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(unlock());
      } else {
        _promptOnResume = true;
      }
    }
  }

  void _onLifecycle(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _pausedAt ??= clock.now();
        _fromBackground = true;
      case AppLifecycleState.resumed:
        unawaited(_onResumed());
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _onResumed() async {
    // Review fix 3: before start() has read the setting nothing may lower the cover; start() itself prompts (or
    // leaves _promptOnResume) once it has decided.
    if (_prompting || !_started || !state.ready) {
      return;
    }
    final fromBackground = _fromBackground;
    _fromBackground = false;
    if (!state.locked) {
      await _evaluate(coldStart: false);
    }
    // The prompt only after a real return (cold start or background), never on inactive → resumed: a cancel
    // would otherwise re-prompt in a loop. The cover's "Desbloquear" button prompts again.
    if (state.locked && (fromBackground || _promptOnResume)) {
      _promptOnResume = false;
      unawaited(unlock());
    }
  }

  Future<bool> _loggedIn() async {
    try {
      final auth = await ref.read(authProvider.future);
      return auth.status == AuthStatus.loggedIn;
    } catch (_) {
      return false;
    }
  }

  /// Lock or lower the cover. Never unlocks a locked app (only [unlock] does).
  Future<void> _evaluate({required bool coldStart}) async {
    var cover = await _channel.getState();
    final loggedIn = await _loggedIn();
    // read after the awaits: the setting may have changed meanwhile
    final now = clock.now();
    final gym = ref.read(freyaGymActivityProvider);
    final due = freyaLockDue(
      enabled: state.enabled,
      loggedIn: loggedIn,
      coldStart: coldStart,
      background: freyaBackgroundFor(native: cover.background, pausedAt: _pausedAt, now: now),
      now: now,
      gymVisible: gym.visible,
      lastGymActivity: gym.last,
    );
    if (due) {
      if (!cover.covered) {
        await _channel.raise();
      }
      state = state.copyWith(locked: true);
      return;
    }
    _pausedAt = null;
    if (cover.covered && !state.locked) {
      if (!await _channel.lower(cover.seq, unlocked: false)) {
        // a newer cover went up meanwhile: decide again on its seq
        cover = await _channel.getState();
        if (cover.covered) {
          await _channel.lower(cover.seq, unlocked: false);
        }
      }
    }
  }

  /// Face ID / passcode, then lower the cover. Safe to call repeatedly (one prompt at a time).
  Future<void> unlock() async {
    if (_prompting || !state.locked) {
      return;
    }
    _prompting = true;
    try {
      final r = await _channel.authenticate(unlockReason());
      if (r == FreyaLockAuthResult.ok) {
        final cover = await _channel.getState();
        if (!cover.covered || await _channel.lower(cover.seq, unlocked: true)) {
          _unlocked();
        }
      } else if (r == FreyaLockAuthResult.passcodeNotSet) {
        // No passcode: the lock cannot work; never trap the user (plan §8.2). Anything else (unavailable, failed,
        // canceled) stays locked; the cover's own "Desbloquear" (device passcode) remains the way out.
        final cover = await _channel.getState();
        if (!cover.covered || await _channel.lower(cover.seq, unlocked: false)) {
          _unlocked();
        }
      }
    } finally {
      _prompting = false;
    }
  }

  void _nativeUnlocked() {
    if (state.locked) {
      _unlocked();
    }
  }

  void _unlocked() {
    _pausedAt = null;
    _promptOnResume = false;
    state = state.copyWith(locked: false);
  }

  /// The tile: turning the lock on AND off each need one successful authentication (C10b). False = unchanged.
  Future<bool> setEnabledByUser(bool on, {required String reason}) async {
    final r = await _channel.authenticate(reason);
    if (r != FreyaLockAuthResult.ok) {
      return false;
    }
    await ref.read(freyaAppLockStoreProvider).write(on);
    await _channel.setEnabled(on);
    state = state.copyWith(enabled: on);
    if (!on) {
      // the prompt itself may have raised the cover (willDeactivate while the lock was on)
      await _evaluate(coldStart: false);
    }
    return true;
  }

  @visibleForTesting
  void debugLifecycle(AppLifecycleState s) => _onLifecycle(s);
}

final freyaAppLockControllerProvider = NotifierProvider<FreyaAppLockController, FreyaLockUi>(
  FreyaAppLockController.new,
);
