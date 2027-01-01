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
// A meal of the plan: its energy today against what is planned, "+" to log it, and folded its foods.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/widgets/confirm_delete_dialog.dart';
import 'package:wger/features/nutrition/models/log.dart';
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/models/meal_item.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/widgets/forms/ingredient.dart';
import 'package:wger/features/nutrition/widgets/forms/meal.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_nutrition.dart';

/// "07:42", on a 12-hour phone "7:42 AM".
String freyaClock(BuildContext context, DateTime at) => TimeOfDay.fromDateTime(at).format(context);

/// A row that opens and closes what is below it.
class FreyaFoldRow extends StatelessWidget {
  const FreyaFoldRow({super.key, required this.open, required this.onTap, required this.child});

  final bool open;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    expanded: open,
    child: InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(child: child),
            const SizedBox(width: 8),
            FreyaIcon(
              open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 24,
              color: FreyaColors.of(context).secondaryLabel,
            ),
          ],
        ),
      ),
    ),
  );
}

/// A meal's name, a check once something of it was logged today, its time and energy.
class FreyaMealTitle extends StatelessWidget {
  const FreyaMealTitle(this.meal, {super.key});

  final Meal meal;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final t = FreyaTexts.of(context);
    final text = Theme.of(context).textTheme;
    final eaten = freyaAmount(context, meal.loggedNutritionalValuesToday.energy);
    final planned = meal.plannedNutritionalValues.energy;
    final of = planned <= 0 ? null : FreyaTexts.kcal(freyaAmount(context, planned));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(child: Text(freyaMealName(context, meal), style: text.titleMedium)),
            if (meal.isRealMeal && meal.diaryEntriesToday.isNotEmpty) ...[
              const SizedBox(width: 8),
              FreyaIcon(
                Icons.check_circle_rounded,
                size: 20,
                color: c.success,
                semanticLabel: t.loggedToday,
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 14,
          runSpacing: 2,
          children: [
            if (meal.time != null)
              FreyaFact(meal.time!.format(context), icon: Icons.schedule_rounded),
            // Shrinks a little rather than break inside its unit
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                of == null ? FreyaTexts.kcal(eaten) : '$eaten /\u00A0$of',
                semanticsLabel: of == null ? null : t.amountOf(eaten, of),
                style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class FreyaMealCard extends ConsumerStatefulWidget {
  const FreyaMealCard(this.meal, {super.key});

  /// One of the plan's, or the made-up one for what was logged outside the meals.
  final Meal meal;

  @override
  ConsumerState<FreyaMealCard> createState() => _FreyaMealCardState();
}

class _FreyaMealCardState extends ConsumerState<FreyaMealCard> {
  bool _open = false;
  bool _edit = false;

  Meal get meal => widget.meal;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final planned = meal.plannedNutritionalValues.energy;
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      children: [
        Row(
          children: [
            Expanded(
              child: FreyaFoldRow(
                open: _open,
                onTap: () => setState(() {
                  _open = !_open;
                  _edit = false;
                }),
                child: FreyaMealTitle(meal),
              ),
            ),
            // While the plan is edited a "+" would read as adding to it
            if (meal.isRealMeal && !_edit) ...[
              const SizedBox(width: 12),
              FreyaSquareButton(
                icon: Icons.add_rounded,
                tooltip: t.log(freyaMealName(context, meal)),
                onPressed: () => unawaited(
                  Navigator.pushNamed(
                    context,
                    LogMealScreen.routeName,
                    arguments: LogMealArguments(meal, false),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (planned > 0) ...[
          const SizedBox(height: 10),
          FreyaGoalBar(
            value: freyaGoalShare(context, meal.loggedNutritionalValuesToday.energy, planned),
          ),
        ],
        if (_open) ..._inside(context),
      ],
    );
  }

  List<Widget> _inside(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final logs = meal.diaryEntriesToday;
    return [
      const SizedBox(height: 4),
      const FreyaCardLine(),
      if (meal.isRealMeal) ...[
        if (meal.mealItems.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(t.noFood, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: FreyaMacros(meal.plannedNutritionalValues),
          ),
        for (final item in meal.mealItems)
          FreyaFoodRow(
            food: item.ingredient,
            portion: freyaPortion(context, item.amount, item.weightUnitObj?.name),
            values: item.nutritionalValues,
            trailing: _edit ? _bin(item) : null,
          ),
        if (_edit)
          ..._editRows(context)
        else if (logs.isNotEmpty) ...[
          const FreyaCardLine(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Semantics(header: true, child: Text(t.loggedToday, style: text.titleSmall)),
          ),
        ],
      ],
      if (!_edit)
        for (final log in logs) FreyaLogRow(log),
      if (meal.isRealMeal)
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: FreyaSquareButton(
              icon: _edit ? Icons.check_rounded : Icons.edit_rounded,
              tooltip: _edit ? t.done : t.editNamed(freyaMealName(context, meal)),
              onPressed: () => setState(() => _edit = !_edit),
            ),
          ),
        ),
    ];
  }

  Widget _bin(MealItem item) {
    final name = item.ingredient?.name ?? '…';
    final nutrition = ref.read(nutritionProvider.notifier);
    return FreyaBinButton(
      label: FreyaTexts.of(context).deleteNamed(name),
      onPressed: () => unawaited(
        showConfirmDeleteDialog(
          context,
          itemName: name,
          onConfirm: () => nutrition.deleteMealItem(item),
        ),
      ),
    );
  }

  List<Widget> _editRows(BuildContext context) {
    final t = FreyaTexts.of(context);
    // Taken now: with the question still open, a sync may take the card away
    final nutrition = ref.read(nutritionProvider.notifier);
    Widget row(IconData icon, String label, VoidCallback onTap) => Semantics(
      container: true,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FreyaFact(
              label,
              icon: icon,
              size: 22,
              style: Theme.of(context).textTheme.bodyLarge,
            ),
          ),
        ),
      ),
    );
    return [
      const FreyaCardLine(),
      row(Icons.add_rounded, t.addFood, () {
        final recent =
            ref.read(nutritionProvider).value?.recentMealItemsInPlan(meal.planId) ?? const [];
        freyaOpenForm(context, t.addFood, getMealItemForm(meal, recent), list: true);
      }),
      row(
        Icons.edit_rounded,
        t.nameAndTime,
        () => freyaOpenForm(context, t.nameAndTime, MealForm(meal.planId, meal)),
      ),
      row(
        Icons.delete_outline_rounded,
        t.deleteMeal,
        () => unawaited(
          showConfirmDeleteDialog(
            context,
            itemName: freyaMealName(context, meal),
            onConfirm: () => nutrition.deleteMeal(meal),
          ),
        ),
      ),
    ];
  }
}

/// Something logged: the food with its time. [delete] adds the bin.
class FreyaLogRow extends ConsumerWidget {
  const FreyaLogRow(this.log, {super.key, this.delete = false, this.withTime = true});

  final LogItem log;
  final bool delete;
  final bool withTime;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = log.ingredient?.name ?? '…';
    final nutrition = ref.read(nutritionProvider.notifier);
    return FreyaFoodRow(
      food: log.ingredient,
      portion: freyaPortion(context, log.amount, log.weightUnitObj?.name),
      values: log.nutritionalValues,
      time: withTime ? freyaClock(context, log.datetime) : null,
      comment: log.comment,
      trailing: delete
          ? FreyaBinButton(
              label: FreyaTexts.of(context).deleteNamed(name),
              onPressed: () => unawaited(
                showConfirmDeleteDialog(
                  context,
                  itemName: name,
                  onConfirm: () => nutrition.deleteLog(log.id!),
                ),
              ),
            )
          : null,
    );
  }
}
