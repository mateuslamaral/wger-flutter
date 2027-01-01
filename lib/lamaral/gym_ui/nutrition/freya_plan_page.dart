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
// One plan: what was eaten today (or a week's average) against the goals, its meals, its days.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/widgets/confirm_delete_dialog.dart';
import 'package:wger/core/widgets/object_gone_redirect.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/nutrition/models/nutritional_goals.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';
import 'package:wger/features/nutrition/widgets/forms/ingredient.dart';
import 'package:wger/features/nutrition/widgets/forms/meal.dart';
import 'package:wger/features/nutrition/widgets/forms/plan.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_meal_card.dart';
import 'freya_nutrition.dart';
import 'freya_plan_weight.dart';
import 'freya_plans_page.dart';

enum _PlanAction { addMeal, edit, delete }

class FreyaPlanPage extends ConsumerWidget {
  const FreyaPlanPage(this.planId, {super.key});

  final String planId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final async = ref.watch(nutritionProvider);
    final state = async.value;
    if (state == null) {
      return FreyaPage(
        title: t.nutrition,
        children: [
          if (async.hasError)
            FreyaNutritionError(ref)
          else
            FreyaLoadingCard(title: t.nutrition, heights: const [28, 20, 20, 20, 56]),
        ],
      );
    }
    final plan = state.findByIdOrNull(planId);
    // Deleted, here or on another device: a page without its plan would write to nothing
    if (plan == null) {
      return objectGoneRedirect(context);
    }
    // Also what was logged for a meal that is no longer there
    final meals = {for (final m in plan.meals) m.id};
    final others = plan
        .pseudoMealOthers(t.outsideMeals)
        .copyWith(
          diaryEntries: [
            for (final l in plan.diaryEntries)
              if (!meals.contains(l.mealId)) l,
          ],
        );
    return FreyaPage(
      title: plan.getLabel(context),
      actions: [_menu(context, ref, plan)],
      children: [
        _EatenCard(plan),
        if (plan.meals.isEmpty && !plan.onlyLogging)
          FreyaNoteCard(
            sign: Icons.restaurant_rounded,
            title: t.noMeals,
            button: t.meal,
            buttonLabel: t.addMeal,
            icon: Icons.add_rounded,
            onPressed: () => _addMeal(context, plan),
          ),
        for (final meal in plan.meals) FreyaMealCard(meal, key: ValueKey(meal.id)),
        if (others.diaryEntriesToday.isNotEmpty)
          FreyaMealCard(others, key: const ValueKey('others')),
        _DaysCard(plan),
        FreyaPlanWeightCard(start: plan.startDate, end: plan.endDate),
        _GoalsCard(plan),
      ],
    );
  }

  static void _addMeal(BuildContext context, NutritionalPlan plan) =>
      freyaOpenForm(context, FreyaTexts.of(context).addMeal, MealForm(plan.id!));

  Widget _menu(BuildContext context, WidgetRef ref, NutritionalPlan plan) {
    final t = FreyaTexts.of(context);
    PopupMenuItem<_PlanAction> item(_PlanAction value, IconData icon, String label) =>
        PopupMenuItem(
          value: value,
          child: Row(
            children: [
              FreyaIcon(icon, size: 22),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ],
          ),
        );
    return PopupMenuButton<_PlanAction>(
      tooltip: t.more,
      icon: const FreyaIcon(Icons.more_horiz_rounded, size: 24, max: 1.3),
      onSelected: (action) => switch (action) {
        _PlanAction.addMeal => _addMeal(context, plan),
        _PlanAction.edit => freyaOpenForm(context, t.editPlan, PlanForm(plan), list: true),
        _PlanAction.delete => unawaited(
          showConfirmDeleteDialog(
            context,
            itemName: plan.getLabel(context),
            onConfirm: () => ref.read(nutritionProvider.notifier).deletePlan(plan.id!),
            // While the question is open, objectGoneRedirect leaves this page alone
            onDeleted: () => Navigator.of(context).pop(),
          ),
        ),
      },
      itemBuilder: (_) => [
        if (!plan.onlyLogging) item(_PlanAction.addMeal, Icons.add_rounded, t.addMeal),
        item(_PlanAction.edit, Icons.edit_rounded, t.editPlan),
        item(_PlanAction.delete, Icons.delete_outline_rounded, t.deletePlan),
      ],
    );
  }
}

/// Today or the average of seven days against the goals, and the two ways to log something.
class _EatenCard extends StatefulWidget {
  const _EatenCard(this.plan);

  final NutritionalPlan plan;

  @override
  State<_EatenCard> createState() => _EatenCardState();
}

class _EatenCardState extends State<_EatenCard> {
  bool _week = false;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final plan = widget.plan;
    final eaten = _week ? plan.loggedNutritionalValues7DayAvg : plan.loggedNutritionalValuesToday;
    final canLogMeal = !plan.onlyLogging && plan.meals.isNotEmpty;
    void logFood() => freyaOpenForm(context, t.logFood, getIngredientLogForm(plan), list: true);
    final buttons = [
      if (canLogMeal) ...[
        FreyaPrimaryButton(
          icon: Icons.add_rounded,
          label: t.meal,
          spoken: t.logMeal,
          onPressed: () => unawaited(
            Navigator.pushNamed(context, LogMealsScreen.routeName, arguments: plan),
          ),
        ),
        FreyaSecondaryButton(
          icon: Icons.add_rounded,
          label: t.food,
          spoken: t.logFood,
          onPressed: logFood,
        ),
      ] else
        FreyaPrimaryButton(
          icon: Icons.add_rounded,
          label: t.food,
          spoken: t.logFood,
          onPressed: logFood,
        ),
    ];
    return FreyaDashCard(
      children: [
        FreyaPlanDates(plan),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text(t.todayTab)),
            ButtonSegment(
              value: true,
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(t.sevenDays, semanticsLabel: t.sevenDayAverage),
              ),
            ),
          ],
          selected: {_week},
          onSelectionChanged: (s) => setState(() => _week = s.first),
        ),
        const SizedBox(height: 14),
        for (final (i, n) in freyaMainNutrients(t, eaten, plan.nutritionalGoals).indexed)
          FreyaNutrientRow(n, big: i == 0),
        const SizedBox(height: 6),
        if (freyaBigText(context))
          for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(height: 10), b]
        else
          Row(
            children: [
              for (final (i, b) in buttons.indexed) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: b),
              ],
            ],
          ),
      ],
    );
  }
}

/// The days with something logged, newest first: their energy against the goal. A day opens its diary.
class _DaysCard extends StatefulWidget {
  const _DaysCard(this.plan);

  final NutritionalPlan plan;

  @override
  State<_DaysCard> createState() => _DaysCardState();
}

class _DaysCardState extends State<_DaysCard> {
  static const _few = 7;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final days = widget.plan.logEntriesValues.entries.sorted((a, b) => b.key.compareTo(a.key));
    if (days.isEmpty) {
      return const SizedBox.shrink();
    }
    final g = widget.plan.nutritionalGoals.energy;
    final goal = g == null || g <= 0 ? null : g;
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
      children: [
        Semantics(
          header: true,
          child: FreyaFact(
            t.diary,
            icon: Icons.history_rounded,
            size: 24,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        const SizedBox(height: 8),
        for (final MapEntry(key: day, value: eaten) in _all ? days : days.take(_few)) ...[
          FreyaLinkRow(
            title: day == today ? freyaCapital(t.today) : freyaDiaryDay(context, day),
            titleLabel: day == today ? null : freyaDiaryDay(context, day, spoken: true),
            style: Theme.of(context).textTheme.bodyLarge,
            note: FreyaTexts.kcal(freyaAmount(context, eaten.energy)),
            noteLabel: goal == null
                ? null
                : t.amountOf(
                    freyaAmount(context, eaten.energy),
                    FreyaTexts.kcal(freyaAmount(context, goal)),
                  ),
            noteStyle: Theme.of(context).textTheme.titleSmall,
            onTap: () => unawaited(
              Navigator.pushNamed(
                context,
                NutritionalDiaryScreen.routeName,
                arguments: NutritionalDiaryArguments(widget.plan, day),
              ),
            ),
          ),
          if (goal != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, right: 28),
              child: FreyaGoalBar(value: freyaGoalShare(context, eaten.energy, goal)),
            ),
        ],
        if (!_all && days.length > _few)
          TextButton(
            onPressed: () => setState(() => _all = true),
            child: Text(t.seeAllDays(days.length)),
          ),
      ],
    );
  }
}

/// The goals themselves, folded: the share of the energy and the grams per kilo of body weight.
class _GoalsCard extends ConsumerStatefulWidget {
  const _GoalsCard(this.plan);

  final NutritionalPlan plan;

  @override
  ConsumerState<_GoalsCard> createState() => _GoalsCardState();
}

class _GoalsCardState extends ConsumerState<_GoalsCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final goals = widget.plan.nutritionalGoals;
    final share = goals.energyPercentage();
    final category = ref.watch(bodyWeightCategoryOnlyProvider).value;
    final weight = category == null
        ? null
        : ref.watch(latestMeasurementEntriesProvider).value?[category.id];
    final perKilo = weight == null
        ? null
        : goals / weight.valueIn(FreyaTexts.kg, categoryUnit: category!.unit);
    (String, double?, double?, double?) row(String label, double? Function(NutritionalGoals) get) =>
        (label, get(goals), get(share), perKilo == null ? null : get(perKilo));
    final rows = [
      row(t.energy, (g) => g.energy),
      row(t.protein, (g) => g.protein),
      row(t.carbs, (g) => g.carbohydrates),
      row(t.sugar, (g) => g.carbohydratesSugar),
      row(t.fat, (g) => g.fat),
      row(t.saturatedFat, (g) => g.fatSaturated),
      row(t.fibre, (g) => g.fiber),
      row(t.sodium, (g) => g.sodium),
    ].where((r) => (r.$2 ?? 0) > 0);
    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      children: [
        FreyaFoldRow(
          open: _open,
          onTap: () => setState(() => _open = !_open),
          child: FreyaFact(
            t.goals,
            icon: Icons.sports_score_rounded,
            size: 24,
            style: text.titleMedium,
          ),
        ),
        if (_open)
          for (final (label, goal, percent, kilo) in rows) ...[
            const FreyaCardLine(),
            MergeSemantics(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 2,
                children: [
                  Text(label, style: text.bodyLarge),
                  Text(
                    label == t.energy
                        ? FreyaTexts.kcal(freyaAmount(context, goal!))
                        : freyaPortion(context, _round(goal!, label == t.sodium ? 1 : 0), null),
                    style: text.titleMedium,
                  ),
                  if (percent != null || (kilo != null && label != t.energy))
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        spacing: 18,
                        children: [
                          if (percent != null)
                            Text(
                              '${freyaAmount(context, percent)}\u00A0%',
                              semanticsLabel: t.energyShare(freyaAmount(context, percent)),
                              style: quiet,
                            ),
                          if (kilo != null && label != t.energy)
                            Text(
                              FreyaTexts.perKilo(freyaAmount(context, kilo, decimals: 1)),
                              semanticsLabel: t.perKiloSpoken(
                                freyaAmount(context, kilo, decimals: 1),
                              ),
                              style: quiet,
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        if (_open) const SizedBox(height: 10),
      ],
    );
  }

  static num _round(double v, int decimals) => num.parse(v.toStringAsFixed(decimals));
}
