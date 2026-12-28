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

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/feature_roster.dart';

void main() {
  test('roster matches features.conf', () {
    final conf = <String, bool>{};
    for (final raw in File('tool/lamaral/features.conf').readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        continue;
      }
      final parts = line.split('=');
      conf[parts[0].trim()] = parts[1].trim() == 'on';
    }
    expect(FreyaFeatures.byName, conf);
  });

  test('named consts agree with byName', () {
    expect(FreyaFeatures.reminders, FreyaFeatures.byName['reminders']);
    expect(FreyaFeatures.liveActivity, FreyaFeatures.byName['live_activity']);
    expect(FreyaFeatures.widget, FreyaFeatures.byName['widget']);
    expect(FreyaFeatures.passkeys, FreyaFeatures.byName['passkeys']);
    expect(FreyaFeatures.appLock, FreyaFeatures.byName['app_lock']);
    expect(FreyaFeatures.gymUi, FreyaFeatures.byName['gym_ui']);
  });
}
