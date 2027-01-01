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
// What the nutrition pages share: the page itself, a nutrient with its bar, a food with its numbers.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/material.dart';
import 'package:wger/core/wide_screen_wrapper.dart';
import 'package:wger/features/nutrition/models/ingredient.dart';
import 'package:wger/features/nutrition/models/meal.dart';
import 'package:wger/features/nutrition/models/nutritional_goals.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/models/nutritional_values.dart';
import 'package:wger/features/nutrition/screens/log_meal_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_diary_screen.dart';
import 'package:wger/features/nutrition/widgets/helpers.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

import 'freya_diary_page.dart';
import 'freya_log_meal_page.dart';
import 'freya_plan_page.dart';
import 'freya_plans_page.dart';

// --- the hooks in upstream's screens (90_gym_ui.py U11); null keeps upstream's ---------------------------------------

Widget? freyaPlansPage() => const FreyaPlansPage();
Widget? freyaPlanPage(Object? planId) => planId is String ? FreyaPlanPage(planId) : null;
Widget? freyaDiaryPage(Object? arguments) =>
    arguments is NutritionalDiaryArguments ? FreyaDiaryPage(arguments.plan, arguments.date) : null;
Widget? freyaChooseMealPage(Object? plan) =>
    plan is NutritionalPlan ? FreyaChooseMealPage(plan) : null;
Widget? freyaLogMealPage(Object? arguments) => arguments is LogMealArguments
    ? FreyaLogMealPage(arguments.meal, popTwice: arguments.popTwice)
    : null;

// --- the page --------------------------------------------------------------------------------------------------------

/// A title, its buttons and cards below each other; [bottom] stays in reach of the thumb.
class FreyaNutritionPage extends StatelessWidget {
  const FreyaNutritionPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.bottom,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final bottom = this.bottom;
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [...actions, const SizedBox(width: 4)]),
      body: SafeArea(
        top: false,
        bottom: false,
        child: WidescreenWrapper(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              bottom == null ? 24 + MediaQuery.paddingOf(context).bottom : 8,
            ),
            children: children,
          ),
        ),
      ),
      // Here a toast stays above it
      bottomNavigationBar: bottom == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                // A button alone would take all the height it may have
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: MATERIAL_MD_BREAKPOINT),
                      child: bottom,
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// A button of the title bar.
class FreyaBarButton extends StatelessWidget {
  const FreyaBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: FreyaIcon(icon, size: 24, max: 1.3),
  );
}

void freyaOpenForm(BuildContext context, String title, Widget form, {bool list = false}) =>
    unawaited(
      Navigator.pushNamed(
        context,
        FormScreen.routeName,
        arguments: FormScreenArguments(title, hasListView: list, form),
      ),
    );

// --- numbers ---------------------------------------------------------------------------------------------------------

/// "1.070"; with [decimals] also "0,6".
String freyaAmount(BuildContext context, num value, {int decimals = 0}) => NumberFormat(
  decimals == 0 ? '#,##0' : '#,##0.${'#' * decimals}',
  formatLocale(context).toString(),
).format(value);

/// "100 g", "2 × fatia".
String freyaPortion(BuildContext context, num amount, String? unit) {
  final shown = freyaAmount(context, amount, decimals: 2);
  return unit == null ? '$shown\u00A0${FreyaTexts.grams}' : '$shown\u00A0× $unit';
}

/// "29 dez", with the year unless it is this one.
String freyaPlanDay(BuildContext context, DateTime day) {
  final short = freyaShortDate(context, day);
  return day.year == clock.now().year ? short : '$short ${day.year}';
}

/// "Ter, 29 dez", with the year unless it is this one; [spoken]: in full.
String freyaDiaryDay(BuildContext context, DateTime day, {bool spoken = false}) {
  final text = spoken ? freyaSpokenDate(context, day) : freyaLongDate(context, day);
  return day.year == clock.now().year ? text : '$text ${day.year}';
}

/// A meal may have no name.
String freyaMealName(BuildContext context, Meal meal) =>
    meal.name.trim().isEmpty ? FreyaTexts.of(context).meal : meal.name;

typedef FreyaNutrient = ({String label, double value, double? goal, String unit, int decimals});

/// Energy, protein, carbohydrates, fat and fibre with their goals. A goal of 0 is no goal.
List<FreyaNutrient> freyaMainNutrients(FreyaTexts t, NutritionalValues v, NutritionalGoals goals) {
  double? goal(double? g) => g == null || g <= 0 ? null : g;
  FreyaNutrient grams(String label, double value, double? g) =>
      (label: label, value: value, goal: goal(g), unit: FreyaTexts.grams, decimals: 0);
  return [
    (
      label: t.energy,
      value: v.energy,
      goal: goal(goals.energy),
      unit: FreyaTexts.kcalUnit,
      decimals: 0,
    ),
    grams(t.protein, v.protein, goals.protein),
    grams(t.carbs, v.carbohydrates, goals.carbohydrates),
    grams(t.fat, v.fat, goals.fat),
    grams(t.fibre, v.fiber, goals.fiber),
  ];
}

/// Sugar, saturated fat and sodium. Only a plan made of meals has a goal for them: the sum of what is planned.
List<FreyaNutrient> freyaOtherNutrients(FreyaTexts t, NutritionalValues v, NutritionalGoals goals) {
  FreyaNutrient grams(String label, double value, double? g, [int decimals = 0]) => (
    label: label,
    value: value,
    goal: g == null || g <= 0 ? null : g,
    unit: FreyaTexts.grams,
    decimals: decimals,
  );
  return [
    grams(t.sugar, v.carbohydratesSugar, goals.carbohydratesSugar),
    grams(t.saturatedFat, v.fatSaturated, goals.fatSaturated),
    grams(t.sodium, v.sodium, goals.sodium, 1),
  ];
}

/// "Proteína  88 / 160 g" and its bar. [big]: the first line of a card.
class FreyaNutrientRow extends StatelessWidget {
  const FreyaNutrientRow(this.nutrient, {super.key, this.big = false});

  final FreyaNutrient nutrient;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final (:label, :value, :goal, :unit, :decimals) = nutrient;
    final amount = freyaAmount(context, value, decimals: decimals);
    final of = goal == null ? null : '${freyaAmount(context, goal, decimals: decimals)}\u00A0$unit';
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Side by side while there is room, else one below the other.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              children: [
                Text(label, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(
                      text: amount,
                      style: big ? freyaNumberStyle(26, color: c.label) : text.titleMedium,
                      children: [
                        TextSpan(
                          text: of == null ? '\u00A0$unit' : ' /\u00A0$of',
                          style: big
                              ? text.titleMedium!.copyWith(color: c.secondaryLabel)
                              : text.titleMedium,
                        ),
                      ],
                    ),
                    semanticsLabel: of == null ? null : FreyaTexts.of(context).amountOf(amount, of),
                  ),
                ),
              ],
            ),
            if (goal != null) ...[
              const SizedBox(height: 6),
              // Over only where the numbers say so: 30,2 of 30 reads "30 / 30"
              FreyaGoalBar(
                value: value > goal && amount == freyaAmount(context, goal, decimals: decimals)
                    ? 1
                    : value / goal,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// How much of a goal: past it, the bar is all full and a gap marks where the goal was.
class FreyaGoalBar extends StatelessWidget {
  const FreyaGoalBar({super.key, required this.value});

  final double value;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return ExcludeSemantics(
      child: CustomPaint(
        size: const Size(double.infinity, 8),
        painter: _GoalBarPainter(
          value.isFinite && value > 0 ? value : 0,
          c.accentBright,
          c.fill,
          c.label,
        ),
      ),
    );
  }
}

class _GoalBarPainter extends CustomPainter {
  _GoalBarPainter(this.value, this.color, this.track, this.mark);

  final double value;
  final Color color;
  final Color track;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    RRect bar(double width) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, width, size.height), const Radius.circular(4));
    canvas.drawRRect(bar(size.width), Paint()..color = track);
    if (value <= 0) {
      return;
    }
    canvas
      ..save()
      ..clipRRect(bar(size.width))
      ..drawRRect(bar(size.width * (value > 1 ? 1 : value)), Paint()..color = color);
    if (value > 1) {
      final x = size.width / value;
      canvas
        ..drawRect(Rect.fromLTWH(x - 3, 0, 6, size.height), Paint()..color = track)
        ..drawRect(Rect.fromLTWH(x - 1, 0, 2, size.height), Paint()..color = mark);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GoalBarPainter old) =>
      old.value != value || old.color != color || old.track != track || old.mark != mark;
}

// --- a food ----------------------------------------------------------------------------------------------------------

/// "P 10 g   C 44 g   G 4 g".
class FreyaMacros extends StatelessWidget {
  const FreyaMacros(this.values, {super.key});

  final NutritionalValues values;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final style = Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel);
    final [p, c, f] = [
      for (final v in [values.protein, values.carbohydrates, values.fat]) freyaAmount(context, v),
    ];
    return Semantics(
      label: t.macrosSpoken(p, c, f),
      excludeSemantics: true,
      child: Wrap(
        spacing: 12,
        children: [
          for (final (letter, grams) in [
            (FreyaTexts.proteinShort, p),
            (FreyaTexts.carbsShort, c),
            (t.fatShort, f),
          ])
            Text('$letter\u00A0$grams\u00A0${FreyaTexts.grams}', style: style),
        ],
      ),
    );
  }
}

/// A food: how much of it, its energy and macros, and what can be done with it at the end. [time] only where it isn't
/// said above.
class FreyaFoodRow extends StatelessWidget {
  const FreyaFoodRow({
    super.key,
    required this.food,
    required this.portion,
    required this.values,
    this.time,
    this.comment,
    this.trailing,
  });

  /// Null for a moment after it was added: it comes with the next sync.
  final Ingredient? food;
  final String portion;
  final NutritionalValues values;
  final String? time;
  final String? comment;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final big = freyaBigText(context);
    final name = Text(food?.name ?? '…', style: text.bodyLarge);
    final energy = Text(
      FreyaTexts.kcal(freyaAmount(context, values.energy)),
      style: text.titleSmall,
    );
    return Row(
      children: [
        Expanded(
          child: _FoodDetails(
            food: food,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (big)
                  name
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(child: name),
                      const SizedBox(width: 12),
                      energy,
                    ],
                  ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 12,
                  children: [
                    if (time != null) Text(time!, style: quiet),
                    Text(portion, style: quiet),
                    if (big) energy,
                    FreyaMacros(values),
                  ],
                ),
                if (comment?.isNotEmpty ?? false) Text(comment!, style: quiet),
              ],
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 4), trailing!],
      ],
    );
  }
}

/// A tap on a food opens all about it, as its picture does in upstream.
class _FoodDetails extends ConsumerWidget {
  const _FoodDetails({required this.food, required this.child});

  final Ingredient? food;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final food = this.food;
    final row = Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: child);
    return food == null
        ? MergeSemantics(child: row)
        : MergeSemantics(
            child: Semantics(
              button: true,
              child: InkWell(onTap: () => showIngredientDetails(context, ref, food), child: row),
            ),
          );
  }
}

/// The bin at the end of a row.
class FreyaBinButton extends StatelessWidget {
  const FreyaBinButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: FreyaIcon(
      Icons.delete_outline_rounded,
      size: 22,
      max: 1.5,
      color: FreyaColors.of(context).secondaryLabel,
    ),
  );
}

/// The line between parts of a card.
class FreyaCardLine extends StatelessWidget {
  const FreyaCardLine({super.key, this.space = 17});

  final double space;

  @override
  Widget build(BuildContext context) =>
      Divider(height: space, thickness: 1, color: FreyaColors.of(context).separator);
}
