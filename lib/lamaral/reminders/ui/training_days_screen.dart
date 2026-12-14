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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/tiles.dart';

/// "Dias de treino": 7 chips, Monday first; every tap is saved at once (freya-reminders-PLAN.md §8.2).
class FreyaTrainingDaysScreen extends ConsumerWidget {
  const FreyaTrainingDaysScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute<void>(builder: (_) => const FreyaTrainingDaysScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = reminderLangOf(context);
    final theme = Theme.of(context);
    final days = ref.watch(reminderSettingsProvider).value?.trainingDays.weekdays ?? const <int>{};
    final notifier = ref.read(reminderSettingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(trainingDaysTitle(l))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(trainingDaysIntro(l), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          TrainingDaysPicker(
            selected: days,
            lang: l,
            onChanged: notifier.setTrainingWeekdays,
          ),
          const SizedBox(height: 16),
          Text(
            days.isEmpty
                ? trainingDaysNone(l)
                : '${trainingDaysLabel(l, days)} · ${trainingDaysSince(l)}',
            key: const ValueKey('freya-days-status'),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('freya-days-clear'),
              onPressed: days.isEmpty ? null : () => notifier.setTrainingWeekdays(const {}),
              child: Text(trainingDaysClear(l)),
            ),
          ),
          const SizedBox(height: 24),
          Text(remindersNotMedical(l), style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class TrainingDaysPicker extends StatelessWidget {
  const TrainingDaysPicker({
    required this.selected,
    required this.onChanged,
    required this.lang,
    super.key,
  });

  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;
  final ReminderLang lang;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var d = DateTime.monday; d <= DateTime.sunday; d++)
          FilterChip(
            key: ValueKey('freya-day-$d'),
            // VoiceOver reads the long name ("segunda-feira"), the chip shows the short one
            label: Semantics(
              label: weekdayLong(lang, d),
              child: ExcludeSemantics(child: Text(weekdayShort(lang, d))),
            ),
            selected: selected.contains(d),
            onSelected: (on) => onChanged(on ? {...selected, d} : ({...selected}..remove(d))),
          ),
      ],
    );
  }
}
