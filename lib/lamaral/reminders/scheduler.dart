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

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/notifications/workout_notification_service.dart';
import 'package:wger/lamaral/reminders/ids.dart';
import 'package:wger/lamaral/reminders/rules.dart';
import 'package:wger/lamaral/reminders/texts.dart';

@immutable
class PendingReminder {
  const PendingReminder(this.id, [this.payload]);

  final int id;
  final String? payload;
}

/// The platform side of the reminders (freya-reminders-PLAN.md §4.1, §10).
abstract interface class ReminderScheduler {
  /// Awaits upstream's memoised service.initialize(labels) (which also chains Freya's tap handler, H5).
  Future<void> ensureReady();

  /// iOS checkPermissions().isEnabled; null where unknown.
  Future<bool?> permissionEnabled();

  /// Upstream requestPermissions(labels), then re-check.
  Future<bool> requestPermission();

  Future<void> openSystemSettings();

  /// Pending requests inside 1000–1099.
  Future<List<PendingReminder>> pending();

  Future<void> cancel(int id);

  /// zonedSchedule; a request with the same id replaces the pending one (iOS same identifier). Throws
  /// StateError when a text is not allow-listed or the id is out of range.
  Future<void> schedule(PlannedReminder r);
}

/// flutter_local_notifications through upstream's service (one plugin initialize per process).
class PluginReminderScheduler implements ReminderScheduler {
  PluginReminderScheduler(
    this._ref, {
    FlutterLocalNotificationsPlugin? plugin,
    bool Function(String text)? allowText,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _allowText = allowText ?? isAllowedReminderText;

  final Ref _ref;
  final FlutterLocalNotificationsPlugin _plugin;
  final bool Function(String text) _allowText;

  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  WorkoutNotificationLabels get _labels => _ref.read(workoutNotificationControllerProvider).labels;

  @override
  Future<void> ensureReady() => _ref.read(workoutNotificationServiceProvider).initialize(_labels);

  @override
  Future<bool?> permissionEnabled() async => (await _ios?.checkPermissions())?.isEnabled;

  @override
  Future<bool> requestPermission() async {
    await _ref.read(workoutNotificationServiceProvider).requestPermissions(_labels);
    return await permissionEnabled() ?? true;
  }

  @override
  Future<void> openSystemSettings() async {
    await _ios?.openAppNotificationSettings();
  }

  @override
  Future<List<PendingReminder>> pending() async => [
    for (final r in await _plugin.pendingNotificationRequests())
      if (isReminderId(r.id)) PendingReminder(r.id, r.payload),
  ];

  @override
  Future<void> cancel(int id) async {
    if (!isReminderId(id)) {
      throw ArgumentError.value(id, 'id', 'outside the reminders range');
    }
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> schedule(PlannedReminder r) async {
    if (!isReminderId(r.id)) {
      throw StateError('reminder id ${r.id} outside the reminders range');
    }
    if (!_allowText(r.title) || !_allowText(r.body)) {
      throw StateError('reminder ${r.id}: text not in the lock-screen allow-list');
    }
    await _plugin.zonedSchedule(
      id: r.id,
      scheduledDate: r.at,
      title: r.title,
      body: r.body,
      payload: r.payload,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: r.repeat == ReminderRepeat.weekly
          ? DateTimeComponents.dayOfWeekAndTime
          : null,
      notificationDetails: NotificationDetails(
        android: const AndroidNotificationDetails('freya_reminders', 'Freya'),
        iOS: DarwinNotificationDetails(
          threadIdentifier: kReminderThread,
          interruptionLevel: r.passive ? InterruptionLevel.passive : InterruptionLevel.active,
          presentSound: !r.passive,
          presentBanner: true,
          presentList: true,
        ),
      ),
    );
  }
}

final reminderSchedulerProvider = Provider<ReminderScheduler>(PluginReminderScheduler.new);
