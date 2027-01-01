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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md
// One day of a plan's diary: its sums against the goals, then what was eaten, meal by meal.

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/models/nutritional_values.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import 'freya_meal_card.dart';
import 'freya_nutrition.dart';

class FreyaDiaryPage extends ConsumerWidget {
  const FreyaDiaryPage(this.plan, this.date, {super.key});

  /// As it was when the page was opened: [build] takes the fresh one, so that a deleted entry goes.
  final NutritionalPlan plan;
  final DateTime date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final plan = ref.watch(nutritionProvider).value?.findByIdOrNull(this.plan.id) ?? this.plan;
    final logs = plan.getLogsForDate(date).sorted((a, b) => a.datetime.compareTo(b.datetime));
    final eaten = plan.getValuesForDate(date);
    final goals = plan.nutritionalGoals;
    // In the order they were first eaten
    final meals = {for (final m in plan.meals) m.id: freyaMealName(context, m)};
    final groups = groupBy(logs, (LogItem l) => meals.containsKey(l.mealId) ? l.mealId : null);
    return FreyaPage(
      title: freyaDiaryDay(context, date),
      children: [
        if (eaten == null)
          FreyaNoteCard(sign: Icons.restaurant_rounded, title: t.nothingLogged)
        else
          FreyaDashCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            children: [
              for (final (i, n) in freyaMainNutrients(t, eaten, goals).indexed)
                FreyaNutrientRow(n, big: i == 0),
              for (final n in freyaOtherNutrients(t, eaten, goals)) FreyaNutrientRow(n),
            ],
          ),
        for (final MapEntry(key: mealId, value: entries) in groups.entries)
          _GroupCard(meals[mealId] ?? t.outsideMeals, entries),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard(this.name, this.logs);

  final String name;
  final List<LogItem> logs;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final sum = logs.fold(NutritionalValues(), (a, l) => a + l.nutritionalValues);
    final times = {for (final l in logs) freyaClock(context, l.datetime)};
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
      children: [
        Semantics(header: true, child: Text(name, style: text.titleMedium)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 14,
          children: [
            // All at once: said here, not in every row
            if (times.length == 1) FreyaFact(times.single, icon: Icons.schedule_rounded),
            Text(
              FreyaTexts.kcal(freyaAmount(context, sum.energy)),
              style: text.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
            ),
          ],
        ),
        const Padding(padding: EdgeInsets.only(right: 8), child: FreyaCardLine()),
        for (final log in logs)
          FreyaLogRow(log, key: ValueKey(log.id), delete: true, withTime: times.length > 1),
      ],
    );
  }
}
