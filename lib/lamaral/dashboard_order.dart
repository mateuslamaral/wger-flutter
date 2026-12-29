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

// Freya (lamaral fork) — hook H12 (tool/lamaral/patches/20_hooks.py)

import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/app_settings_notifier.dart';

final _logger = Logger('Freya.dashboardOrder');

/// Set once the order below has been applied on this install; from then on only the user moves cards.
const freyaDashboardOrderAppliedKey = 'freyaDashboardOrderV1';

/// Freya's Dashboard order (Mateus, 2026-12-29): today's workout (the routines card) first, trophies last, the
/// other cards in between in their current order.
List<DashboardWidget> freyaDashboardOrder(Iterable<DashboardWidget> widgets) => [
  ...widgets.where((w) => w == DashboardWidget.routines),
  ...widgets.where((w) => w != DashboardWidget.routines && w != DashboardWidget.trophies),
  ...widgets.where((w) => w == DashboardWidget.trophies),
];

/// [items] in [freyaDashboardOrder], each keeping its visibility.
List<DashboardItem> freyaOrderDashboardItems(List<DashboardItem> items) => [
  for (final w in freyaDashboardOrder(items.map((i) => i.widget)))
    items.firstWhere((i) => i.widget == w),
];

/// Applies Freya's order once to an arrangement saved before it existed, then never again.
///
/// A fresh install already gets it as the default. An arrangement the user saved earlier (any reorder or hidden
/// card) is moved once: workout first, trophies last, the rest and every hidden card as they were. It is written
/// back so the settings list shows the same order. After that the flag is set and any order the user makes by hand
/// is kept. [stored] is the settings' single read of the prefs, flag included (hook H12).
Future<List<DashboardItem>> freyaApplyDashboardOrderOnce(
  SharedPreferencesAsync prefs,
  Map<String, Object?> stored,
  List<DashboardItem> items,
) async {
  if (stored[freyaDashboardOrderAppliedKey] == true) {
    return items;
  }
  var out = items;
  try {
    if (stored[PREFS_DASHBOARD_CONFIG] != null) {
      final moved = freyaOrderDashboardItems(items);
      await prefs.setString(
        PREFS_DASHBOARD_CONFIG,
        jsonEncode([for (final i in moved) i.toJson()]),
      );
      // Written: from here the screen shows what is stored, even if the flag below fails.
      out = moved;
      _logger.info('Dashboard order moved once: ${out.map((i) => i.widget.value).join(', ')}');
    }
    await prefs.setBool(freyaDashboardOrderAppliedKey, true);
  } catch (e, s) {
    // The Dashboard must open whatever happens to this one-off step; without the flag it runs again on the next
    // start (the workout first and trophies last once more, nothing else moves).
    _logger.warning('Could not apply the Dashboard order', e, s);
  }
  return out;
}
