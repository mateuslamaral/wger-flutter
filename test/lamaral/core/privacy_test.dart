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

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/lamaral.dart';

import 'helpers.dart';

void main() {
  const policy = LockScreenPolicy();
  tearDown(() => debugFreyaModules = null);

  test('weight only where the policy table allows', () {
    const table = {
      FreyaSurface.reminderNotification: [false, false],
      FreyaSurface.activityLockScreen: [false, false],
      FreyaSurface.activityCompact: [false, false],
      FreyaSurface.activityMinimal: [false, false],
      FreyaSurface.activityWatch: [false, false],
      FreyaSurface.activityExpanded: [true, true],
      FreyaSurface.upstreamRestAlarm: [true, true],
      FreyaSurface.widgetHomeScreen: [false, true],
      FreyaSurface.widgetLocked: [false, true],
      FreyaSurface.watchFace: [false, false],
      FreyaSurface.watchApp: [true, true],
      FreyaSurface.watchAppDimmed: [false, false],
      FreyaSurface.shortcutsIntentResult: [false, false],
    };
    expect(table.keys.toSet(), FreyaSurface.values.toSet());
    for (final e in table.entries) {
      expect(policy.showsWeight(e.key), e.value[0], reason: '${e.key} optIn false');
      expect(
        policy.showsWeight(e.key, widgetWeightOptIn: true),
        e.value[1],
        reason: '${e.key} optIn true',
      );
    }
  });

  test('reminders show no names or numbers', () {
    expect(policy.showsExerciseName(FreyaSurface.reminderNotification), isFalse);
    expect(policy.showsNumbers(FreyaSurface.reminderNotification), isFalse);
    const noNames = {
      FreyaSurface.reminderNotification,
      FreyaSurface.watchFace,
      FreyaSurface.watchAppDimmed,
      FreyaSurface.shortcutsIntentResult,
    };
    const noNumbers = {FreyaSurface.reminderNotification, FreyaSurface.shortcutsIntentResult};
    for (final s in FreyaSurface.values) {
      expect(policy.showsExerciseName(s), !noNames.contains(s), reason: '$s');
      expect(policy.showsNumbers(s), !noNumbers.contains(s), reason: '$s');
    }
  });

  test('locked widget and watch face are privacy-sensitive', () {
    for (final s in FreyaSurface.values) {
      expect(
        policy.requiresPrivacySensitive(s),
        s == FreyaSurface.widgetLocked || s == FreyaSurface.watchFace,
        reason: '$s',
      );
    }
  });

  test('allow-list = union of lockScreenTexts', () {
    debugFreyaModules = [
      RecordingModule('a', texts: ['Hora do treino']),
      RecordingModule('b', texts: ['Bom treino']),
    ];
    expect(policy.reminderTextAllowed('Hora do treino'), isTrue);
    expect(policy.reminderTextAllowed('Bom treino'), isTrue);
    expect(policy.reminderTextAllowed('anything'), isFalse);
  });

  test('numeric text rejected even if listed', () {
    debugFreyaModules = [
      RecordingModule('a', texts: ['Treino 3']),
    ];
    expect(policy.reminderTextAllowed('Treino 3'), isFalse);
  });

  test('disabled modules contribute nothing', () {
    debugFreyaModules = [
      RecordingModule('a', enabled: false, texts: ['Hora do treino']),
    ];
    expect(policy.reminderTextAllowed('Hora do treino'), isFalse);
  });

  test('no modules → nothing allowed', () {
    expect(policy.reminderTextAllowed('Hora do treino'), isFalse);
    expect(lockScreenPolicy.reminderTextAllowed(''), isFalse);
  });
}
