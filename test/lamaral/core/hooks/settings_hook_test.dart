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

// Hook H6 on the patched tree. Pumping SettingsPage needs most of the app's providers (auth, user,
// PowerSync, health), so placement is pinned in the patched source; the section's rendering is covered
// by ../settings_section_test.dart (recorded fallback, groundwork plan G6).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('H6: the Freya section follows Apple Health in the Data block', () {
    final lines = File('lib/features/account/widgets/settings.dart').readAsLinesSync();
    final health = lines.indexWhere((l) => l.trim() == 'const HealthSyncSettingsTile(),');
    expect(health, greaterThan(0));
    expect(lines[health + 1].trim(), startsWith('const FreyaSettingsSection(),'));
    expect(
      lines.where((l) => l.contains("import 'package:wger/lamaral/settings_section.dart';")),
      hasLength(1),
    );
  });
}
