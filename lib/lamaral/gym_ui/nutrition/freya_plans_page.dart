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
// The list of plans: each one's name, dates and what the body weight did.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/ingredients_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/widgets/forms/plan.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';

import 'freya_nutrition.dart';
import 'freya_plan_weight.dart';

class FreyaPlansPage extends ConsumerWidget {
  const FreyaPlansPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    void add() => freyaOpenForm(context, i18n.newNutritionalPlan, const PlanForm(), list: true);
    final state = ref.watch(nutritionProvider);
    final plans = state.value?.plans;
    return FreyaPage(
      title: t.nutrition,
      actions: [
        FreyaBarButton(
          icon: Icons.search_rounded,
          label: t.foods,
          onPressed: () => unawaited(Navigator.pushNamed(context, IngredientsScreen.routeName)),
        ),
        FreyaBarButton(icon: Icons.add_rounded, label: i18n.newNutritionalPlan, onPressed: add),
      ],
      children: [
        if (plans == null && state.hasError)
          FreyaNutritionError(ref)
        else if (plans == null)
          FreyaLoadingCard(title: t.nutrition, heights: const [24, 18])
        else if (plans.isEmpty)
          FreyaNoteCard(
            sign: Icons.restaurant_rounded,
            title: t.noPlan,
            button: t.plan,
            buttonLabel: i18n.newNutritionalPlan,
            icon: Icons.add_rounded,
            primary: true,
            onPressed: add,
          )
        else
          for (final plan in plans) _PlanCard(plan),
      ],
    );
  }
}

/// "Não carregou" and a button to try again.
class FreyaNutritionError extends StatelessWidget {
  const FreyaNutritionError(this.ref, {super.key});

  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    return FreyaNoteCard(
      sign: Icons.restaurant_rounded,
      title: t.notLoaded,
      titleLabel: t.notLoadedNamed(t.nutrition),
      button: t.tryAgain,
      icon: Icons.refresh_rounded,
      iconOnly: true,
      onPressed: () => ref.invalidate(nutritionProvider),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard(this.plan);

  final NutritionalPlan plan;

  @override
  Widget build(BuildContext context) {
    void open() => unawaited(
      Navigator.pushNamed(context, NutritionalPlanScreen.routeName, arguments: plan.id),
    );
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 12, 14),
      children: [
        FreyaLinkRow(title: plan.getLabel(context), header: true, onTap: open),
        // Opens the plan too; for VoiceOver the title is the button
        GestureDetector(
          onTap: open,
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          child: Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              FreyaPlanDates(plan),
              FreyaWeightFact(start: plan.startDate, end: plan.endDate),
            ],
          ),
        ),
      ],
    );
  }
}

/// "desde 9 dez", "1 set – 30 nov".
class FreyaPlanDates extends StatelessWidget {
  const FreyaPlanDates(this.plan, {super.key});

  final NutritionalPlan plan;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final from = freyaPlanDay(context, plan.startDate);
    final end = plan.endDate;
    return FreyaFact(
      end == null ? t.sinceDate(from) : '$from – ${freyaPlanDay(context, end)}',
      icon: Icons.edit_calendar_rounded,
      label: end == null
          ? t.sinceDate(freyaDiaryDay(context, plan.startDate, spoken: true))
          : t.fromTo(
              freyaDiaryDay(context, plan.startDate, spoken: true),
              freyaDiaryDay(context, end, spoken: true),
            ),
    );
  }
}
