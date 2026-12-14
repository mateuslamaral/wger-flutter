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

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/reminders/engine.dart';
import 'package:wger/lamaral/reminders/scheduler.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/reminders_screen.dart';
import 'package:wger/lamaral/reminders/ui/tiles.dart';
import 'package:wger/lamaral/reminders/ui/weekly_summary_screen.dart';
import 'package:wger/lamaral/router.dart';
import 'package:wger/lamaral/shared/training_days.dart';

/// Local reminders R1/R5/R6/R8, training days, weekly summary and missed-day banner
/// (health runbooks/freya-reminders-PLAN.md). The only entry point the Freya runtime sees.
class RemindersModule extends FreyaFeatureModule {
  const RemindersModule();

  @override
  String get name => 'reminders';

  @override
  bool get enabled => FreyaFeatures.reminders;

  /// ref.listen only (never ref.watch): keeps the engine alive and publishes the training weekdays to the shared
  /// freyaTrainingWeekdaysProvider and the day they last changed to freyaTrainingDaysSinceProvider (null when none
  /// are set).
  @override
  void start(Ref ref) {
    ref.listen(remindersEngineProvider, (_, _) {});
    var starting = true;
    void publish(AsyncValue<ReminderSettings> next) {
      if (!next.hasValue) {
        return;
      }
      final days = next.value!.trainingDays;
      ref.read(freyaTrainingWeekdaysProvider.notifier).set(days.isEmpty ? null : days.weekdays);
      ref.read(freyaTrainingDaysSinceProvider.notifier).set(days.isEmpty ? null : days.since);
    }

    ref.listen<AsyncValue<ReminderSettings>>(reminderSettingsProvider, (_, next) {
      if (starting) {
        // Never modify another provider while the caller (freyaProvider) is still building.
        scheduleMicrotask(() {
          if (ref.mounted) {
            publish(ref.read(reminderSettingsProvider));
          }
        });
      } else {
        publish(next);
      }
    }, fireImmediately: true);
    starting = false;
  }

  /// Feature off: after the first foreground of this process, cancel pending ids 1000–1099 (R8 repeats).
  @override
  Future<void> janitor(Ref ref) => remindersJanitor(ref);

  @override
  void registerRoutes(FreyaRouter router) {
    router
      ..register('week', (ref, nav, t) => unawaited(nav.push(FreyaWeeklySummaryScreen.route())))
      ..register(
        'settings/reminders',
        (ref, nav, t) => unawaited(nav.push(FreyaRemindersScreen.route())),
      );
  }

  @override
  List<Widget> settingsTiles(BuildContext context) => const [
    FreyaRemindersTile(),
    FreyaTrainingDaysTile(),
  ];

  @override
  List<String> get lockScreenTexts => reminderLockScreenTexts;
}

/// Completes now if the app is in the foreground, else on the first resume. A background launch never completes it.
Future<void> freyaFirstResumed() {
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    return Future.value();
  }
  final done = Completer<void>();
  late final AppLifecycleListener listener;
  listener = AppLifecycleListener(
    onResume: () {
      if (!done.isCompleted) {
        done.complete();
      }
      listener.dispose();
    },
  );
  return done.future;
}

/// The janitor body; reads no prefs (they are inert without the feature).
Future<void> remindersJanitor(
  Ref ref, {
  ReminderScheduler? scheduler,
  bool? platformSupported,
  Future<void> Function()? foreground,
}) async {
  if (!(platformSupported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS))) {
    return;
  }
  await (foreground ?? freyaFirstResumed)();
  await cancelFreyaReminders(scheduler ?? PluginReminderScheduler(ref));
}
