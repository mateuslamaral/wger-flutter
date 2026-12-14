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
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../helpers/fake_auth_notifier.dart';

/// tz database + in-memory prefs (call from setUpAll / setUp).
void initTz() => tzdata.initializeTimeZones();

void freshPrefs() =>
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();

ResolvedZone zoneOf(String name) => ResolvedZone(tz.getLocation(name), requested: name);

Routine routine(
  int id,
  DateTime start,
  DateTime end, {
  bool template = false,
  DateTime? created,
}) => Routine(
  id: id,
  name: 'Fixture routine $id',
  start: DateTime.utc(start.year, start.month, start.day),
  end: DateTime.utc(end.year, end.month, end.day),
  isTemplate: template,
  created: created ?? DateTime.utc(2026),
);

/// A JWT whose payload carries sub=userId (signature irrelevant here).
String jwtFor(String userId) {
  String part(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': userId})}.sig';
}

AuthState loggedIn({String server = 'https://a.example', String user = '1'}) => AuthState(
  status: AuthStatus.loggedIn,
  serverUrl: server,
  credential: JwtCredential(accessToken: jwtFor(user)),
);

const loggedOut = AuthState();

/// AuthNotifier with a settable state.
class SettableAuth extends FakeAuthNotifier {
  SettableAuth(super.state);

  // ignore: use_setters_to_change_properties
  void set(AuthState s) => state = AsyncData(s);
}

/// Routines from a fixed list, settable.
class StubRoutines extends RoutinesRiverpod {
  StubRoutines(this._routines);

  final List<Routine> _routines;

  @override
  Stream<RoutinesState> build() => Stream.value(RoutinesState(routines: _routines));

  // ignore: use_setters_to_change_properties
  void set(List<Routine> routines) => state = AsyncData(RoutinesState(routines: routines));
}

/// Routines that never arrive until set (AsyncLoading).
class LoadingRoutines extends StubRoutines {
  LoadingRoutines() : super(const []);

  @override
  Stream<RoutinesState> build() => StreamController<RoutinesState>().stream;
}

/// Routines that fail to load (AsyncError without a value).
class ErrorRoutines extends StubRoutines {
  ErrorRoutines() : super(const []);

  @override
  Stream<RoutinesState> build() => Stream.error(StateError('routines failed'));
}

/// Records every call: 'ready', 'permission', 'request', 'open', 'pending', 'schedule(id)', 'cancel(id)'.
class FakeReminderScheduler implements ReminderScheduler {
  FakeReminderScheduler({Map<int, String?>? pending, this.permission = true})
    : pendingMap = pending ?? {};

  final ops = <String>[];
  final scheduled = <PlannedReminder>[];
  final Map<int, String?> pendingMap;
  bool? permission;

  /// When set, pending() waits for it (a replan stuck in the queue).
  Completer<void>? gate;
  int requests = 0;
  int opens = 0;

  List<String> get mutations =>
      ops.where((o) => o.startsWith('schedule') || o.startsWith('cancel')).toList();

  @override
  Future<void> ensureReady() async => ops.add('ready');

  @override
  Future<bool?> permissionEnabled() async {
    ops.add('permission');
    return permission;
  }

  @override
  Future<bool> requestPermission() async {
    ops.add('request');
    requests++;
    return permission ?? true;
  }

  @override
  Future<void> openSystemSettings() async {
    ops.add('open');
    opens++;
  }

  @override
  Future<List<PendingReminder>> pending() async {
    ops.add('pending');
    await gate?.future;
    return [for (final e in pendingMap.entries) PendingReminder(e.key, e.value)];
  }

  @override
  Future<void> cancel(int id) async {
    ops.add('cancel($id)');
    pendingMap.remove(id);
  }

  @override
  Future<void> schedule(PlannedReminder r) async {
    ops.add('schedule(${r.id})');
    scheduled.add(r);
    pendingMap[r.id] = r.payload;
  }
}

/// Settings stored before the test container reads them.
Future<void> seedSettings(ReminderSettings s) =>
    ReminderSettingsStore(SharedPreferencesAsync()).save(s);

/// A value a test can change.
class Settable<T> extends Notifier<T> {
  Settable(this._initial);

  final T _initial;

  @override
  T build() => _initial;

  // ignore: use_setters_to_change_properties
  void set(T v) => state = v;
}

/// Sessions from a stream (WorkoutSessionNotifier is final: override its build).
Override sessionsFrom(Stream<List<WorkoutSession>> s) =>
    workoutSessionProvider.overrideWithBuild((ref, notifier) => s);

class FixedToday extends FreyaTodayNotifier {
  FixedToday(this._day);

  final DateTime _day;

  @override
  DateTime build() => _day;
}

class FixedOpenedAt extends FreyaOpenedAt {
  FixedOpenedAt(this._at);

  final DateTime _at;

  @override
  DateTime build() => _at;
}

/// A session on [day] at 12:00 São Paulo.
WorkoutSession sessionOn(DateTime day) => WorkoutSession(
  routineId: 1,
  datetimeStart: DateTime.utc(day.year, day.month, day.day, 15),
);
