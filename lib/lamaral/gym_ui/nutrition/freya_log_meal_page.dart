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
// Logging a meal of the plan: first which one, then how much of it and when.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/widgets/datetime_input.dart';
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/models/meal_item.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

import 'freya_meal_card.dart';
import 'freya_nutrition.dart';

final _logger = Logger('FreyaLogMealPage');

/// Which meal: each one opens the page that logs it.
class FreyaChooseMealPage extends ConsumerWidget {
  const FreyaChooseMealPage(this.plan, {super.key});

  final NutritionalPlan plan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    // The fresh one: what was logged since is checked
    final plan = ref.watch(nutritionProvider).value?.findByIdOrNull(this.plan.id) ?? this.plan;
    void openPlan() => unawaited(
      Navigator.pushReplacementNamed(
        context,
        NutritionalPlanScreen.routeName,
        arguments: plan.id,
      ),
    );
    return FreyaPage(
      title: t.logMeal,
      children: [
        if (plan.meals.isEmpty)
          FreyaNoteCard(
            sign: Icons.restaurant_rounded,
            title: t.noMeals,
            button: t.viewPlan,
            onPressed: openPlan,
          )
        else ...[
          for (final meal in plan.meals) _MealChoice(meal),
          TextButton(onPressed: openPlan, child: FreyaLinkLabel(t.viewPlan)),
        ],
      ],
    );
  }
}

class _MealChoice extends StatelessWidget {
  const _MealChoice(this.meal);

  final Meal meal;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      container: true,
      button: true,
      child: FreyaChamferCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        onTap: () => unawaited(
          Navigator.pushNamed(
            context,
            LogMealScreen.routeName,
            arguments: LogMealArguments(meal, true),
          ),
        ),
        child: Row(
          children: [
            Expanded(child: FreyaMealTitle(meal)),
            const SizedBox(width: 8),
            FreyaIcon(
              Icons.chevron_right_rounded,
              size: 24,
              color: FreyaColors.of(context).secondaryLabel,
            ),
          ],
        ),
      ),
    ),
  );
}

class FreyaLogMealPage extends ConsumerStatefulWidget {
  const FreyaLogMealPage(this.meal, {super.key, this.popTwice = false});

  final Meal meal;

  /// Also leave the page below, where the meal was chosen.
  final bool popTwice;

  @override
  ConsumerState<FreyaLogMealPage> createState() => _FreyaLogMealPageState();
}

class _FreyaLogMealPageState extends ConsumerState<FreyaLogMealPage> {
  // As upstream
  static const _min = 5, _max = 150, _step = 5;

  int _percent = 100;
  bool _saving = false;

  /// How many foods are in the diary already: after a failure only the rest is tried again.
  int _saved = 0;
  DateTime _date = clock.now();
  TimeOfDay _time = TimeOfDay.fromDateTime(clock.now());

  /// The server takes 1 to 1000.
  static bool _fits(MealItem item) => item.amount >= 1 && item.amount <= 1000;

  /// The meal with [_percent] of each food, rounded to the two decimals the server keeps.
  Meal get _portion => widget.meal.copyWith(
    mealItems: [
      for (final item in widget.meal.mealItems)
        item.copyWith(amount: (item.amount * _percent).round() / 100),
    ],
  );

  void _set(num percent) => setState(() => _percent = percent.round().clamp(_min, _max));

  Future<void> _save(Meal meal) async {
    setState(() => _saving = true);
    final navigator = Navigator.of(context);
    final said = AppLocalizations.of(context).mealLogged;
    try {
      final nutrition = ref.read(nutritionProvider.notifier);
      final at = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
      for (final item in meal.mealItems.skip(_saved)) {
        await nutrition.logMealToDiary(meal.copyWith(mealItems: [item]), at);
        _saved++;
      }
    } catch (e, s) {
      _logger.warning('Could not log the meal', e, s);
      if (mounted) {
        setState(() => _saving = false);
        showFreyaToast(context, FreyaTexts.of(context).notSaved, worked: false);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    showFreyaToast(context, said, worked: true);
    navigator.pop();
    if (widget.popTwice) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final meal = _portion;
    final name = freyaMealName(context, meal);
    if (meal.mealItems.isEmpty) {
      return FreyaPage(
        title: name,
        children: [FreyaNoteCard(sign: Icons.restaurant_rounded, title: t.noFood)],
      );
    }
    final sum = meal.plannedNutritionalValues;
    final date = DateInputWidget(
      key: const ValueKey('field-date'),
      value: _date,
      labelText: t.date,
      firstDate: clock.now().subtract(const Duration(days: 3000)),
      lastDate: clock.now(),
      onChanged: (date) => _date = date,
    );
    final time = TimeInputWidget(
      key: const ValueKey('field-time'),
      value: _time,
      labelText: t.time,
      onChanged: (time) => _time = time,
    );
    final theme = Theme.of(context);
    // The label inside the field: here it lies on the page, where half in and half out looks broken
    final border = UnderlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    );
    Widget field(Widget child) => Theme(
      data: theme.copyWith(
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          border: border,
          enabledBorder: border,
          focusedBorder: border,
          contentPadding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        ),
      ),
      child: child,
    );
    return FreyaPage(
      title: name,
      bottom: FreyaPrimaryButton(
        icon: Icons.check_rounded,
        label: t.logIt,
        spoken: t.log(name),
        onPressed: _saving || !meal.mealItems.every(_fits) ? null : () => unawaited(_save(meal)),
      ),
      children: [
        FreyaDashCard(
          children: [
            MergeSemantics(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 12,
                runSpacing: 4,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text.rich(
                      TextSpan(
                        text: freyaAmount(context, sum.energy),
                        style: freyaNumberStyle(40, color: c.label),
                        children: [
                          TextSpan(
                            text: '\u00A0${FreyaTexts.kcalUnit}',
                            style: text.titleMedium!.copyWith(color: c.secondaryLabel),
                          ),
                        ],
                      ),
                    ),
                  ),
                  FreyaMacros(sum),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(t.portion, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
                Text('$_percent\u00A0%', style: text.titleMedium),
              ],
            ),
            Row(
              children: [
                if (_saved == 0)
                  FreyaSquareButton(
                    icon: Icons.remove_rounded,
                    tooltip: t.lower(t.portion),
                    onPressed: () => _set(_percent - _step),
                  ),
                Expanded(
                  child: Slider.adaptive(
                    min: _min.toDouble(),
                    max: _max.toDouble(),
                    divisions: (_max - _min) ~/ _step,
                    value: _percent.toDouble(),
                    semanticFormatterCallback: (v) => '${t.portion}: ${v.round()} %',
                    // Half in the diary: the rest goes in at the same portion
                    onChanged: _saved > 0 ? null : _set,
                  ),
                ),
                if (_saved == 0)
                  FreyaSquareButton(
                    icon: Icons.add_rounded,
                    tooltip: t.raise(t.portion),
                    onPressed: () => _set(_percent + _step),
                  ),
              ],
            ),
          ],
        ),
        FreyaDashCard(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          children: [
            for (final (i, item) in meal.mealItems.indexed) ...[
              if (i > 0) const FreyaCardLine(space: 9),
              FreyaFoodRow(
                food: item.ingredient,
                portion: freyaPortion(context, item.amount, item.weightUnitObj?.name),
                values: item.nutritionalValues,
              ),
              if (!_fits(item))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    AppLocalizations.of(context).formMinMaxValues(1, 1000),
                    style: text.bodyMedium!.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        if (freyaBigText(context)) ...[
          field(date),
          const SizedBox(height: 10),
          field(time),
        ] else
          Row(
            children: [
              Expanded(child: field(date)),
              const SizedBox(width: 10),
              Expanded(child: field(time)),
            ],
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}
