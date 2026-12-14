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

import 'dart:io';
import 'dart:math';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import 'helpers.dart';

/// Records any plugin call (none expected).
class _RecordingPlugin implements FlutterLocalNotificationsPlugin {
  final calls = <Symbol>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    return Future<void>.value();
  }
}

const _zones = ['America/Sao_Paulo', 'Europe/Lisbon', 'America/New_York', 'Asia/Tokyo'];

/// Random routines, settings, progress and episodes (seeded).
({List<PlannedReminder> plans, List<String> payloads}) _randomPlans(int seed) {
  final rnd = Random(seed);
  final plans = <PlannedReminder>[];
  final base = DateTime.utc(2026, 12, 14).add(Duration(hours: rnd.nextInt(24 * 400)));
  for (var i = 0; i < 300; i++) {
    final now = base.add(Duration(minutes: rnd.nextInt(60 * 24 * 60)));
    final zone = zoneOf(_zones[rnd.nextInt(_zones.length)]);
    final lang = rnd.nextBool() ? ReminderLang.ptBr : ReminderLang.en;
    final settings = ReminderSettings(
      r1Enabled: rnd.nextBool(),
      r5Enabled: rnd.nextBool(),
      r6Enabled: rnd.nextBool(),
      r8Enabled: rnd.nextBool(),
      r8Weekday: 1 + rnd.nextInt(7),
      r8MinuteOfDay: rnd.nextInt(1440),
      r5MinuteOfDay: rnd.nextInt(1440),
      testMode: rnd.nextBool(),
      r1Delay: R1Delay.values[rnd.nextInt(R1Delay.values.length)],
      trainingDays: TrainingDays(
        weekdays: {
          for (var d = 1; d <= 7; d++)
            if (rnd.nextBool()) d,
        },
      ),
    );
    final routines = <Routine>[
      for (var r = 0; r < rnd.nextInt(4); r++)
        routine(
          1 + rnd.nextInt(999999),
          now.subtract(Duration(days: rnd.nextInt(60))),
          now.add(Duration(days: rnd.nextInt(60))),
          template: rnd.nextInt(5) == 0,
        ),
    ];
    final since = now.subtract(Duration(hours: rnd.nextInt(72)));
    final i0 = PlanInput(
      now: now,
      zone: zone,
      settings: settings,
      routines: routines,
      pendingUploads: rnd.nextInt(3),
      r6: R6Episode(
        pendingSince: rnd.nextBool() ? since : null,
        lastFiredFor: rnd.nextBool() ? since : null,
        firesAt: rnd.nextBool() ? now.add(Duration(hours: rnd.nextInt(30) - 5)) : null,
      ),
      texts: ReminderTexts.of(lang),
    );
    plans.addAll(planForeground(i0));
    final r1 = planR1(
      now: now,
      hiddenAt: now,
      open: rnd.nextBool()
          ? OpenWorkout(
              routineId: 1 + rnd.nextInt(999999),
              validUntil: now.add(Duration(minutes: rnd.nextInt(300))),
            )
          : null,
      settings: settings,
      zone: zone,
      texts: ReminderTexts.of(lang),
    );
    if (r1 != null) {
      plans.add(r1);
    }
  }
  return (plans: plans, payloads: [for (final p in plans) p.payload]);
}

const _weekdaysAndMonths = [
  'segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado', 'domingo', //
  'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
  'janeiro',
  'fevereiro',
  'março',
  'abril',
  'maio',
  'junho',
  'julho',
  'agosto',
  'setembro',
  'outubro',
  'novembro', 'dezembro', 'january', 'february', 'march', 'april', 'may', 'june', 'july', 'august',
  'september', 'october', 'november', 'december',
];

void main() {
  setUpAll(initTz);
  tearDown(() => debugFreyaModules = null);

  test('P1 plans only use allow-listed texts', () {
    final r = _randomPlans(20261214);
    expect(r.plans.length, greaterThan(300));
    for (final p in r.plans) {
      expect(reminderLockScreenTexts, contains(p.title));
      expect(reminderLockScreenTexts, contains(p.body));
    }
  });

  test('P2 allow-list content', () {
    expect(reminderLockScreenTexts, hasLength(9));
    for (final t in reminderLockScreenTexts) {
      final lower = t.toLowerCase();
      expect(t, isNot(matches(RegExp(r'[0-9%]'))), reason: t);
      expect(t.length, lessThanOrEqualTo(110), reason: t);
      for (final w in [..._weekdaysAndMonths, 'amanhã', 'tomorrow', 'supino', 'fixture routine']) {
        // "mar" alone is allowed inside other words; whole names only
        expect(
          RegExp('\\b${RegExp.escape(w)}\\b', unicode: true).hasMatch(lower),
          isFalse,
          reason: '$t / $w',
        );
      }
    }
  });

  test('P3 language parity', () {
    final pt = ReminderTexts.of(ReminderLang.ptBr).all;
    final en = ReminderTexts.of(ReminderLang.en).all;
    expect(pt, hasLength(5));
    expect(en, hasLength(5));
    expect(pt.every((t) => t.isNotEmpty) && en.every((t) => t.isNotEmpty), isTrue);
    expect(pt.first, en.first);
    for (var i = 1; i < 5; i++) {
      expect(pt[i], isNot(en[i]));
    }
  });

  test('P4 scheduler guard', () async {
    final container = ProviderContainer.test();
    final plugin = _RecordingPlugin();
    final scheduler = PluginReminderScheduler(
      container.read(Provider((ref) => ref)),
      plugin: plugin,
    );
    final bad = PlannedReminder(
      id: kReminderIdR8,
      at: tz.TZDateTime.utc(2027),
      repeat: ReminderRepeat.none,
      title: reminderTitle,
      body: 'Supino 80 kg',
      payload: 'freya:v1:week',
      passive: true,
    );
    await expectLater(scheduler.schedule(bad), throwsStateError);
    final outOfRange = PlannedReminder(
      id: 1,
      at: tz.TZDateTime.utc(2027),
      repeat: ReminderRepeat.none,
      title: reminderTitle,
      body: reminderWeeklySummaryEn,
      payload: 'freya:v1:week',
      passive: true,
    );
    await expectLater(scheduler.schedule(outOfRange), throwsStateError);
    await expectLater(scheduler.cancel(1), throwsArgumentError);
    expect(plugin.calls, isEmpty);
  });

  test('P5 payload grammar', () {
    final r = _randomPlans(7);
    expect(r.payloads, isNotEmpty);
    final kinds = <String>{};
    for (final p in r.payloads) {
      expect(p, matches(kReminderPayloadPattern));
      final t = freyaTargetFromPayload(p)!;
      expect(freyaPayload(t), p);
      kinds.add(t.kind);
    }
    expect(kinds, containsAll(['routine', 'week', 'sync']));
    expect(freyaPayload(const FreyaRemindersSettingsTarget()), matches(kReminderPayloadPattern));
  });

  test('P6 module exposes the list', () {
    expect(const RemindersModule().lockScreenTexts, reminderLockScreenTexts);
    expect(const RemindersModule().lockScreenTexts, hasLength(9));
  });

  test('P7 policy accepts ours', () {
    debugFreyaModules = null;
    expect(activeFreyaModules.whereType<RemindersModule>(), hasLength(1));
    for (final t in reminderLockScreenTexts) {
      expect(lockScreenPolicy.reminderTextAllowed(t), isTrue, reason: t);
      expect(isAllowedReminderText(t), isTrue, reason: t);
    }
    expect(lockScreenPolicy.reminderTextAllowed('Supino 80 kg'), isFalse);
  }, skip: !FreyaFeatures.reminders);

  test('P8 strings are top-level', () {
    final src = File('lib/lamaral/reminders/strings.dart').readAsStringSync();
    expect(RegExp(r'\bclass\b').hasMatch(src), isFalse);
  });
}
