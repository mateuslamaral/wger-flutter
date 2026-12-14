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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/reminders_screen.dart';
import 'package:wger/lamaral/reminders/ui/training_days_screen.dart';

/// Settings → Freya → "Lembretes".
class FreyaRemindersTile extends ConsumerWidget {
  const FreyaRemindersTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = reminderLangOf(context);
    final n = ref.watch(reminderSettingsProvider).value?.enabledCount ?? 0;
    return ListTile(
      key: const ValueKey('freya-reminders-tile'),
      leading: const Icon(Icons.notifications_active_outlined),
      title: Text(remindersTitle(l)),
      subtitle: Text(n == 0 ? remindersTileOff(l) : remindersTileOn(l, n)),
      onTap: () => unawaited(Navigator.of(context).push(FreyaRemindersScreen.route())),
    );
  }
}

/// "Seg, Qua, Sex" in ISO order.
String trainingDaysLabel(ReminderLang l, Set<int> days) =>
    (days.toList()..sort()).map((d) => weekdayShort(l, d)).join(', ');

/// Settings → Freya → "Dias de treino".
class FreyaTrainingDaysTile extends ConsumerWidget {
  const FreyaTrainingDaysTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = reminderLangOf(context);
    final days = ref.watch(reminderSettingsProvider).value?.trainingDays.weekdays ?? const {};
    return ListTile(
      key: const ValueKey('freya-training-days-tile'),
      leading: const Icon(Icons.event_repeat),
      title: Text(trainingDaysTitle(l)),
      subtitle: Text(days.isEmpty ? trainingDaysNone(l) : trainingDaysLabel(l, days)),
      onTap: () => unawaited(Navigator.of(context).push(FreyaTrainingDaysScreen.route())),
    );
  }
}
