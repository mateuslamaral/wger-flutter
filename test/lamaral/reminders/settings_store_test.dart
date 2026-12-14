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

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import 'helpers.dart';

void main() {
  setUpAll(initTz);
  late SharedPreferencesAsync prefs;
  late ReminderSettingsStore store;

  setUp(() {
    freshPrefs();
    prefs = SharedPreferencesAsync();
    store = ReminderSettingsStore(prefs);
  });

  test('S1 defaults all off', () async {
    final s = await store.load();
    expect(s, const ReminderSettings());
    expect(s.anyPushEnabled, isFalse);
    expect(s.trainingDays.isEmpty, isTrue);
    expect((s.r1Delay, s.r5MinuteOfDay, s.r8Weekday, s.r8MinuteOfDay), (R1Delay.m60, 600, 7, 1140));
  });

  test('S2 round trip', () async {
    final s = ReminderSettings(
      r1Enabled: true,
      r1Delay: R1Delay.m90,
      r5Enabled: true,
      r5MinuteOfDay: 555,
      r6Enabled: true,
      r8Enabled: true,
      r8Weekday: 3,
      r8MinuteOfDay: 1200,
      trainingDays: TrainingDays(weekdays: const {1, 3, 5}, since: DateTime.utc(2026, 12, 14)),
      testMode: true,
    );
    await store.save(s);
    expect(await store.load(), s);
    expect(await prefs.getString(kPrefDays), '1,3,5');
    expect(await prefs.getString(kPrefDaysSince), '2026-12-14');
  });

  test('S3 owner switch clears', () async {
    expect(await store.ensureOwner('a|1'), isFalse);
    await store.save(const ReminderSettings(r8Enabled: true));
    await store.setR6Episode(R6Episode(pendingSince: DateTime.utc(2026)));
    expect(await store.ensureOwner('a|2'), isTrue);
    expect(await store.load(), const ReminderSettings());
    expect((await store.r6Episode()).pendingSince, isNull);
    expect(await prefs.getString(kPrefOwner), 'a|2');
  });

  test('S4 same owner keeps', () async {
    await store.ensureOwner('a|1');
    await store.save(const ReminderSettings(r8Enabled: true));
    expect(await store.ensureOwner('a|1'), isFalse);
    expect((await store.load()).r8Enabled, isTrue);
  });

  test('S5 weekdays set since today (F7)', () async {
    final container = ProviderContainer.test(
      overrides: [ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo')],
    );
    // Thursday 12:00 São Paulo
    await withClock(Clock.fixed(DateTime.utc(2026, 12, 17, 15)), () async {
      await container.read(reminderSettingsProvider.future);
      await container.read(reminderSettingsProvider.notifier).setTrainingWeekdays({1, 3});
    });
    var s = await store.load();
    expect(s.trainingDays.weekdays, {1, 3});
    expect(s.trainingDays.since, DateTime.utc(2026, 12, 17));
    await container.read(reminderSettingsProvider.notifier).setTrainingWeekdays({});
    s = await store.load();
    expect(s.trainingDays.isEmpty, isTrue);
    expect(s.trainingDays.since, isNull);
    expect(await prefs.getString(kPrefDaysSince), isNull);
  });

  test('S8 test mode off resets the 2-min delay (F5)', () async {
    final container = ProviderContainer.test();
    final n = container.read(reminderSettingsProvider.notifier);
    await container.read(reminderSettingsProvider.future);
    await n.change((s) => s.copyWith(testMode: true, r1Enabled: true, r1Delay: R1Delay.test2));
    expect((await store.load()).r1Delay, R1Delay.test2);
    await n.change((s) => s.copyWith(testMode: false));
    expect(container.read(reminderSettingsProvider).value!.r1Delay, R1Delay.m60);
    expect(await prefs.getInt(kPrefR1Delay), 60);
    // a stored test2 without test mode (older build) loads as 1 h
    await prefs.setInt(kPrefR1Delay, 2);
    expect((await store.load()).r1Delay, R1Delay.m60);
  });

  test('S6 corrupt weekdays ignored', () async {
    await prefs.setString(kPrefDays, 'x,9,3');
    expect((await store.load()).trainingDays.weekdays, {3});
  });

  test('S7 r6 episode round trip', () async {
    final e = R6Episode(
      pendingSince: DateTime.utc(2026, 12, 14, 10),
      lastFiredFor: DateTime.utc(2026, 12, 14, 10),
      firesAt: DateTime.utc(2026, 12, 15, 10),
    );
    await store.setR6Episode(e);
    final back = await store.r6Episode();
    expect(
      (back.pendingSince, back.lastFiredFor, back.firesAt),
      (e.pendingSince, e.lastFiredFor, e.firesAt),
    );
    await store.setR6Episode(const R6Episode());
    for (final k in [kPrefR6PendingSince, kPrefR6LastFiredFor, kPrefR6FiresAt]) {
      expect(await prefs.containsKey(k), isFalse);
    }
  });
}
