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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.8

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/widget/settings_tile.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

/// The iOS 17 Home Screen widget "Freya: treino de hoje" (health runbooks/freya-widget-PLAN.md): today's plan day,
/// its exercises and the week's count, from one App Group file the app writes; the weight only on widgets whose
/// "Mostrar peso" is on (decision D3).
class WidgetModule extends FreyaFeatureModule {
  const WidgetModule();

  @override
  String get name => 'widget';

  @override
  bool get enabled => FreyaFeatures.widget;

  /// Keeps the sync alive for the app's lifetime (listen, never watch).
  @override
  void start(Ref ref) => ref.listen(freyaWidgetSyncProvider, (_, _) {});

  /// Feature off: delete the App Group file an earlier build left. With the feature off the Swift plugin is not
  /// compiled, so this normally ends in MissingPluginException (swallowed here): a documented best-effort limit
  /// (contract v3 convention 2), the file stays until a logout in a widget build or an uninstall.
  @override
  Future<void> janitor(Ref ref) async {
    try {
      await ref.read(freyaWidgetChannelProvider).clear();
    } catch (_) {
      // best effort; never throws
    }
  }

  // registerRoutes: none. routine / weight / week links use G's default handlers (week → the weekly summary when
  // reminders registers it, else home).

  @override
  List<Widget> settingsTiles(BuildContext context) => const [FreyaWidgetSettingsTile()];

  // lockScreenTexts: [] (contract v3 convention 5): that allow-list covers notification/lock-screen bodies the
  // feature's Dart code produces; the widget's texts are rendered by Swift. Their PT/EN list is mirrored in
  // widgetLockScreenTextsPt/En and pinned against the Swift source by test MOD4, without widening the reminders
  // allow-list.
  // createWorkoutSurface: none (the widget is not a gym-mode surface).
}
