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

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/date.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/lamaral/reminders/calendar.dart';

// Per-phone reminder settings (freya-reminders-PLAN.md §5.1). Never synced; prefix lamaral.reminders.

const _p = 'lamaral.reminders.';
const kPrefOwner = '${_p}owner';
const kPrefR1Enabled = '${_p}r1.enabled';
const kPrefR1Delay = '${_p}r1.delayMinutes';
const kPrefR5Enabled = '${_p}r5.enabled';
const kPrefR5Minute = '${_p}r5.minuteOfDay';
const kPrefR6Enabled = '${_p}r6.enabled';
const kPrefR6PendingSince = '${_p}r6.pendingSince';
const kPrefR6LastFiredFor = '${_p}r6.lastFiredFor';
const kPrefR6FiresAt = '${_p}r6.firesAt';
const kPrefR8Enabled = '${_p}r8.enabled';
const kPrefR8Weekday = '${_p}r8.weekday';
const kPrefR8Minute = '${_p}r8.minuteOfDay';
const kPrefDays = '${_p}trainingDays.weekdays';
const kPrefDaysSince = '${_p}trainingDays.since';
const kPrefBannerWeek = '${_p}banner.dismissedWeek';
const kPrefBannerCount = '${_p}banner.dismissedCount';
const kPrefTestMode = '${_p}testMode';
const kPrefLastPlan = '${_p}lastPlan';

/// R1 delay after the app went to the background; test2 only offered in test mode.
enum R1Delay {
  m30(30),
  m60(60),
  m90(90),
  m120(120),
  test2(2);

  const R1Delay(this.minutes);

  final int minutes;

  Duration get duration => Duration(minutes: minutes);

  /// test2 counts only in test mode; outside it the default (1 h) applies.
  R1Delay effective({required bool testMode}) => this == test2 && !testMode ? m60 : this;

  static R1Delay fromMinutes(int? m) =>
      R1Delay.values.firstWhere((d) => d.minutes == m, orElse: () => R1Delay.m60);
}

@immutable
class TrainingDays {
  const TrainingDays({this.weekdays = const {}, this.since});

  /// ISO weekdays: 1 = Monday … 7 = Sunday (DateTime.weekday).
  final Set<int> weekdays;

  /// Date-only UTC midnight: the day of the last change (owner zone); null when empty. Days before it never count
  /// as missed.
  final DateTime? since;

  bool get isEmpty => weekdays.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is TrainingDays && setEquals(other.weekdays, weekdays) && other.since == since;

  @override
  int get hashCode => Object.hash(Object.hashAllUnordered(weekdays), since);
}

@immutable
class ReminderSettings {
  const ReminderSettings({
    this.r1Enabled = false,
    this.r1Delay = R1Delay.m60,
    this.r5Enabled = false,
    this.r5MinuteOfDay = 600,
    this.r6Enabled = false,
    this.r8Enabled = false,
    this.r8Weekday = DateTime.sunday,
    this.r8MinuteOfDay = 1140,
    this.trainingDays = const TrainingDays(),
    this.testMode = false,
  });

  final bool r1Enabled;
  final R1Delay r1Delay;
  final bool r5Enabled;
  final int r5MinuteOfDay;
  final bool r6Enabled;
  final bool r8Enabled;
  final int r8Weekday;
  final int r8MinuteOfDay;
  final TrainingDays trainingDays;
  final bool testMode;

  bool get anyPushEnabled => r1Enabled || r5Enabled || r6Enabled || r8Enabled;

  int get enabledCount => [r1Enabled, r5Enabled, r6Enabled, r8Enabled].where((e) => e).length;

  ReminderSettings copyWith({
    bool? r1Enabled,
    R1Delay? r1Delay,
    bool? r5Enabled,
    int? r5MinuteOfDay,
    bool? r6Enabled,
    bool? r8Enabled,
    int? r8Weekday,
    int? r8MinuteOfDay,
    TrainingDays? trainingDays,
    bool? testMode,
  }) => ReminderSettings(
    r1Enabled: r1Enabled ?? this.r1Enabled,
    r1Delay: r1Delay ?? this.r1Delay,
    r5Enabled: r5Enabled ?? this.r5Enabled,
    r5MinuteOfDay: r5MinuteOfDay ?? this.r5MinuteOfDay,
    r6Enabled: r6Enabled ?? this.r6Enabled,
    r8Enabled: r8Enabled ?? this.r8Enabled,
    r8Weekday: r8Weekday ?? this.r8Weekday,
    r8MinuteOfDay: r8MinuteOfDay ?? this.r8MinuteOfDay,
    trainingDays: trainingDays ?? this.trainingDays,
    testMode: testMode ?? this.testMode,
  );

  @override
  bool operator ==(Object other) =>
      other is ReminderSettings &&
      other.r1Enabled == r1Enabled &&
      other.r1Delay == r1Delay &&
      other.r5Enabled == r5Enabled &&
      other.r5MinuteOfDay == r5MinuteOfDay &&
      other.r6Enabled == r6Enabled &&
      other.r8Enabled == r8Enabled &&
      other.r8Weekday == r8Weekday &&
      other.r8MinuteOfDay == r8MinuteOfDay &&
      other.trainingDays == trainingDays &&
      other.testMode == testMode;

  @override
  int get hashCode => Object.hash(
    r1Enabled,
    r1Delay,
    r5Enabled,
    r5MinuteOfDay,
    r6Enabled,
    r8Enabled,
    r8Weekday,
    r8MinuteOfDay,
    trainingDays,
    testMode,
  );
}

/// One R6 episode: the upload queue went 0 → >0 at pendingSince; R6 was scheduled for it at firesAt.
@immutable
class R6Episode {
  const R6Episode({this.pendingSince, this.lastFiredFor, this.firesAt});

  final DateTime? pendingSince;
  final DateTime? lastFiredFor;
  final DateTime? firesAt;

  bool get scheduledForThisEpisode => pendingSince != null && lastFiredFor == pendingSince;
}

@immutable
class BannerDismissal {
  const BannerDismissal(this.weekStart, this.missedCount);

  final DateTime weekStart;
  final int missedCount;
}

String _ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

DateTime? _parseYmd(String? s) {
  if (s == null) {
    return null;
  }
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  return m == null ? null : DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
}

DateTime? _parseInstant(String? s) => s == null ? null : DateTime.tryParse(s)?.toUtc();

/// "1,3,5" → {1,3,5}; entries outside 1..7 or not numbers are ignored.
Set<int> parseWeekdays(String? s) => {
  for (final part in (s ?? '').split(','))
    if (int.tryParse(part.trim()) case final int w when w >= 1 && w <= 7) w,
};

String formatWeekdays(Set<int> days) => (days.toList()..sort()).join(',');

class ReminderSettingsStore {
  ReminderSettingsStore(this._prefs);

  final SharedPreferencesAsync _prefs;

  Future<ReminderSettings> load() async {
    final days = parseWeekdays(await _prefs.getString(kPrefDays));
    final testMode = await _prefs.getBool(kPrefTestMode) ?? false;
    return ReminderSettings(
      r1Enabled: await _prefs.getBool(kPrefR1Enabled) ?? false,
      r1Delay: R1Delay.fromMinutes(
        await _prefs.getInt(kPrefR1Delay),
      ).effective(testMode: testMode),
      r5Enabled: await _prefs.getBool(kPrefR5Enabled) ?? false,
      r5MinuteOfDay: _minute(await _prefs.getInt(kPrefR5Minute), 600),
      r6Enabled: await _prefs.getBool(kPrefR6Enabled) ?? false,
      r8Enabled: await _prefs.getBool(kPrefR8Enabled) ?? false,
      r8Weekday: _weekday(await _prefs.getInt(kPrefR8Weekday)),
      r8MinuteOfDay: _minute(await _prefs.getInt(kPrefR8Minute), 1140),
      trainingDays: TrainingDays(
        weekdays: days,
        since: days.isEmpty ? null : _parseYmd(await _prefs.getString(kPrefDaysSince)),
      ),
      testMode: testMode,
    );
  }

  static int _minute(int? v, int fallback) => v != null && v >= 0 && v < 1440 ? v : fallback;

  static int _weekday(int? v) => v != null && v >= 1 && v <= 7 ? v : DateTime.sunday;

  Future<void> save(ReminderSettings s) async {
    await _prefs.setBool(kPrefR1Enabled, s.r1Enabled);
    await _prefs.setInt(kPrefR1Delay, s.r1Delay.minutes);
    await _prefs.setBool(kPrefR5Enabled, s.r5Enabled);
    await _prefs.setInt(kPrefR5Minute, s.r5MinuteOfDay);
    await _prefs.setBool(kPrefR6Enabled, s.r6Enabled);
    await _prefs.setBool(kPrefR8Enabled, s.r8Enabled);
    await _prefs.setInt(kPrefR8Weekday, s.r8Weekday);
    await _prefs.setInt(kPrefR8Minute, s.r8MinuteOfDay);
    await _prefs.setString(kPrefDays, formatWeekdays(s.trainingDays.weekdays));
    final since = s.trainingDays.since;
    if (since == null) {
      await _prefs.remove(kPrefDaysSince);
    } else {
      await _prefs.setString(kPrefDaysSince, _ymd(since));
    }
    await _prefs.setBool(kPrefTestMode, s.testMode);
  }

  Future<R6Episode> r6Episode() async => R6Episode(
    pendingSince: _parseInstant(await _prefs.getString(kPrefR6PendingSince)),
    lastFiredFor: _parseInstant(await _prefs.getString(kPrefR6LastFiredFor)),
    firesAt: _parseInstant(await _prefs.getString(kPrefR6FiresAt)),
  );

  Future<void> setR6Episode(R6Episode e) async {
    Future<void> put(String key, DateTime? v) =>
        v == null ? _prefs.remove(key) : _prefs.setString(key, v.toUtc().toIso8601String());
    await put(kPrefR6PendingSince, e.pendingSince);
    await put(kPrefR6LastFiredFor, e.lastFiredFor);
    await put(kPrefR6FiresAt, e.firesAt);
  }

  Future<BannerDismissal?> bannerDismissal() async {
    final week = _parseYmd(await _prefs.getString(kPrefBannerWeek));
    final count = await _prefs.getInt(kPrefBannerCount);
    return week == null || count == null ? null : BannerDismissal(week, count);
  }

  Future<void> setBannerDismissal(BannerDismissal d) async {
    await _prefs.setString(kPrefBannerWeek, _ymd(d.weekStart));
    await _prefs.setInt(kPrefBannerCount, d.missedCount);
  }

  /// Diagnostics only: zone, fallback, time and ids of the last foreground plan (no health values).
  Future<void> saveLastPlan(String zone, bool fallback, DateTime at, List<int> ids) =>
      _prefs.setString(
        kPrefLastPlan,
        jsonEncode({
          'zone': zone,
          'fallback': fallback,
          'at': at.toUtc().toIso8601String(),
          'ids': ids,
        }),
      );

  Future<Map<String, dynamic>?> lastPlan() async {
    final s = await _prefs.getString(kPrefLastPlan);
    if (s == null) {
      return null;
    }
    try {
      return jsonDecode(s) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Returns true when the stored owner differed (and everything was cleared). A first owner is just stored.
  Future<bool> ensureOwner(String ownerKey) async {
    final stored = await _prefs.getString(kPrefOwner);
    if (stored == ownerKey) {
      return false;
    }
    if (stored != null) {
      await clearAll();
    }
    await _prefs.setString(kPrefOwner, ownerKey);
    return stored != null;
  }

  /// Removes every lamaral.reminders.* key.
  Future<void> clearAll() async {
    final keys = (await _prefs.getKeys()).where((k) => k.startsWith(_p)).toSet();
    if (keys.isNotEmpty) {
      await _prefs.clear(allowList: keys);
    }
  }
}

final reminderSettingsStoreProvider = Provider<ReminderSettingsStore>(
  (ref) => ReminderSettingsStore(SharedPreferencesAsync()),
);

/// "Today" (date-only UTC midnight) in the owner's zone, as upstream cuts calendar days.
DateTime ownerToday(String? ownerZone) => dateOnly(dayIn(clock.now(), ownerZone));

final reminderSettingsProvider = AsyncNotifierProvider<ReminderSettingsNotifier, ReminderSettings>(
  ReminderSettingsNotifier.new,
);

class ReminderSettingsNotifier extends AsyncNotifier<ReminderSettings> {
  @override
  Future<ReminderSettings> build() => ref.read(reminderSettingsStoreProvider).load();

  /// Turning test mode off also resets the 2-min test delay to 1 h (persisted).
  Future<void> change(ReminderSettings Function(ReminderSettings) update) async {
    final current = state.value ?? await future;
    var next = update(current);
    if (!next.testMode && next.r1Delay == R1Delay.test2) {
      next = next.copyWith(r1Delay: R1Delay.m60);
    }
    state = AsyncData(next);
    await ref.read(reminderSettingsStoreProvider).save(next);
  }

  /// since = today (owner zone), or null when the set is empty.
  Future<void> setTrainingWeekdays(Set<int> weekdays) {
    final days = {...weekdays.where((w) => w >= 1 && w <= 7)};
    final since = days.isEmpty ? null : ownerToday(ref.read(ownerTimeZoneProvider));
    return change(
      (s) => s.copyWith(
        trainingDays: TrainingDays(weekdays: days, since: since),
      ),
    );
  }
}
