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

// The Dashboard's food, weight, measurements and trophies cards. Numbers, rules and forms are upstream's; each card
// shows one or two of them and opens upstream's screen for the rest.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/charts/data.dart';
import 'package:wger/features/measurements/charts/range.dart';
import 'package:wger/features/measurements/charts/series.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/screens/measurement_categories_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/measurements/widgets/forms/category.dart';
import 'package:wger/features/measurements/widgets/helpers.dart';
import 'package:wger/features/measurements/widgets/weight_form.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/features/nutrition/screens/log_meals_screen.dart';
import 'package:wger/features/nutrition/screens/nutritional_plan_screen.dart';
import 'package:wger/features/nutrition/widgets/forms/ingredient.dart';
import 'package:wger/features/nutrition/widgets/forms/plan.dart';
import 'package:wger/features/trophies/providers/trophy_notifier.dart';
import 'package:wger/features/trophies/screens/trophy_screen.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../freya_gym.dart';
import 'freya_dash_parts.dart';
import 'freya_today_card.dart';

void _openForm(BuildContext context, String title, Widget form, {bool list = false}) => unawaited(
  Navigator.pushNamed(
    context,
    FormScreen.routeName,
    arguments: FormScreenArguments(title, hasListView: list, form),
  ),
);

/// Energy and protein of today; carbohydrates, fat and fibre are behind the title.
class FreyaFoodCard extends ConsumerWidget {
  const FreyaFoodCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final i18n = AppLocalizations.of(context);
    final state = ref.watch(nutritionProvider);
    if (state.hasError && !state.hasValue) {
      return FreyaNoteCard(
        sign: Icons.restaurant_rounded,
        title: FreyaTexts.of(context).notLoaded,
        titleLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).nutrition),
        button: FreyaTexts.of(context).tryAgain,
        icon: Icons.refresh_rounded,
        iconOnly: true,
        onPressed: () => ref.invalidate(nutritionProvider),
      );
    }
    if (!state.hasValue) {
      return FreyaLoadingCard(title: FreyaTexts.of(context).nutrition, heights: const [20, 20, 56]);
    }
    final plan = state.value!.currentPlan;
    if (plan == null) {
      return FreyaNoteCard(
        sign: Icons.restaurant_rounded,
        title: FreyaTexts.of(context).noPlan,
        button: FreyaTexts.of(context).plan,
        buttonLabel: i18n.newNutritionalPlan,
        icon: Icons.add_rounded,
        onPressed: () => _openForm(context, i18n.newNutritionalPlan, const PlanForm(), list: true),
      );
    }

    final goals = plan.nutritionalGoals;
    final eaten = plan.loggedNutritionalValuesToday;
    final number = NumberFormat('#,##0', formatLocale(context).toString());
    // A goal of 0 is no goal.
    double? goal(double? g) => g == null || g <= 0 ? null : g;
    final energy = goal(goals.energy);

    final buttons = [
      FreyaSecondaryButton(
        icon: Icons.add_rounded,
        label: FreyaTexts.of(context).meal,
        onPressed: () => unawaited(
          Navigator.of(context).pushNamed(LogMealsScreen.routeName, arguments: plan),
        ),
      ),
      FreyaSecondaryButton(
        icon: Icons.add_rounded,
        label: FreyaTexts.of(context).food,
        onPressed: () =>
            _openForm(context, i18n.logIngredient, getIngredientLogForm(plan), list: true),
      ),
    ];
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        FreyaLinkRow(
          header: true,
          icon: Icons.restaurant_rounded,
          titleLabel: '${FreyaTexts.of(context).nutrition}, ${FreyaTexts.of(context).energy}',
          title: '',
          note: FreyaTexts.kcal(
            energy == null
                ? number.format(eaten.energy)
                : '${number.format(eaten.energy)} /\u00A0${number.format(energy)}',
          ),
          noteLabel: energy == null
              ? null
              : FreyaTexts.of(context).amountOf(
                  number.format(eaten.energy),
                  FreyaTexts.kcal(number.format(energy)),
                ),
          noteStyle: Theme.of(context).textTheme.titleMedium,
          onTap: () => unawaited(
            Navigator.of(context).pushNamed(NutritionalPlanScreen.routeName, arguments: plan.id),
          ),
        ),
        if (energy != null) FreyaBar(value: eaten.energy / energy),
        const SizedBox(height: 12),
        _Nutrient(
          FreyaTexts.of(context).protein,
          eaten.protein,
          goal(goals.protein),
          FreyaTexts.grams,
          number,
        ),
        const SizedBox(height: 16),
        if (freyaBigText(context)) ...[
          buttons[0],
          const SizedBox(height: 10),
          buttons[1],
        ] else
          Row(
            children: [
              Expanded(child: buttons[0]),
              const SizedBox(width: 10),
              Expanded(child: buttons[1]),
            ],
          ),
      ],
    );
  }
}

/// "Proteína  96 / 150 g" and its bar; without a goal only the amount.
class _Nutrient extends StatelessWidget {
  const _Nutrient(this.label, this.value, this.goal, this.unit, this.number);

  final String label;
  final double value;
  final double? goal;
  final String unit;
  final NumberFormat number;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final amount = number.format(value);
    return MergeSemantics(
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
                child: Text(
                  goal == null
                      ? '$amount\u00A0$unit'
                      : '$amount /\u00A0${number.format(goal)}\u00A0$unit',
                  semanticsLabel: goal == null
                      ? null
                      : FreyaTexts.of(
                          context,
                        ).amountOf(amount, '${number.format(goal)}\u00A0$unit'),
                  style: text.titleMedium,
                ),
              ),
            ],
          ),
          if (goal != null) ...[
            const SizedBox(height: 6),
            FreyaBar(value: value / goal!),
          ],
        ],
      ),
    );
  }
}

/// A value with its name above, what it says below, its line and a "+". The left part opens the history.
class _Metric extends StatelessWidget {
  const _Metric({
    required this.name,
    required this.value,
    required this.unit,
    required this.note,
    this.noteLabel,
    this.valueLabel,
    required this.points,
    required this.onOpen,
    required this.onAdd,
  });

  final String name;
  final String value;
  final String unit;
  final String note;

  /// What VoiceOver says for a short [note], and for a [value] that isn't there.
  final String? noteLabel;
  final String? valueLabel;
  final List<num> points;
  final VoidCallback onOpen;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            child: InkWell(
              onTap: onOpen,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: Text(name, style: quiet)),
                              FreyaIcon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: c.secondaryLabel,
                              ),
                            ],
                          ),
                          // On one line: "118/76 mmHg" shrinks a little rather than break inside its unit.
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text.rich(
                              TextSpan(
                                text: value,
                                semanticsLabel: valueLabel,
                                style: freyaNumberStyle(26, color: c.label),
                                children: [
                                  if (unit.isNotEmpty)
                                    TextSpan(
                                      text: '\u00A0$unit',
                                      style: text.titleMedium!.copyWith(color: c.secondaryLabel),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (note.isNotEmpty) Text(note, semanticsLabel: noteLabel, style: quiet),
                        ],
                      ),
                    ),
                    if (points.length > 1 && !freyaBigText(context)) ...[
                      const SizedBox(width: 8),
                      FreyaSpark(points),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (onAdd != null) ...[
          const SizedBox(width: 12),
          FreyaSquareButton(
            icon: Icons.add_rounded,
            tooltip: FreyaTexts.of(context).log(name),
            onPressed: onAdd!,
          ),
        ],
      ],
    );
  }
}

/// The points of the last 30 days (the query reads further back, for the chart's average).
List<MeasurementChartEntry> _lastMonth(List<MeasurementChartEntry>? points) {
  final from = ChartRange.lastMonth.cutoff!;
  return [...?points?.where((p) => !p.date.isBefore(from))]..sortBy((p) => p.date);
}

class FreyaWeightCard extends ConsumerWidget {
  const FreyaWeightCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoryState = ref.watch(bodyWeightCategoryOnlyProvider);
    final profileState = ref.watch(userProfileProvider);
    final latestState = ref.watch(latestMeasurementEntriesProvider);
    for (final s in <AsyncValue<Object?>>[categoryState, profileState, latestState]) {
      if (s.hasError && !s.hasValue) {
        return FreyaNoteCard(
          sign: Icons.monitor_weight_outlined,
          title: FreyaTexts.of(context).notLoaded,
          titleLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).weight),
          button: FreyaTexts.of(context).tryAgain,
          icon: Icons.refresh_rounded,
          iconOnly: true,
          onPressed: () => ref
            ..invalidate(bodyWeightCategoryOnlyProvider)
            ..invalidate(userProfileProvider)
            ..invalidate(latestMeasurementEntriesProvider),
        );
      }
    }
    final category = categoryState.value;
    final profile = profileState.value;
    // Both rows come with the first sync.
    if (category == null || profile == null || !latestState.hasValue) {
      return FreyaLoadingCard(title: FreyaTexts.of(context).weight, heights: const [40]);
    }
    void add() => _openForm(context, AppLocalizations.of(context).newEntry, WeightForm(category));
    final latest = latestState.value![category.id];
    if (latest == null) {
      return FreyaNoteCard(
        title: FreyaTexts.of(context).weight,
        iconOnly: true,
        button: FreyaTexts.of(context).logWeight,
        icon: Icons.add_rounded,
        onPressed: add,
      );
    }

    final unit = weightDisplayUnit(profile.isMetric);
    final label = weightUnit(profile.isMetric, context);
    final points = _lastMonth(
      chartPointsFor(ref, category, ChartRange.lastMonth, targetUnit: unit).value,
    );
    String show(num v) => measurementValue(context, v, unit, decimals: 1);
    final t = FreyaTexts.of(context);
    var note = freyaShortAgo(context, latest.date);
    var noteLabel = freyaAgo(context, latest.date);
    if (points.length > 1) {
      DateTime cut(DateTime d) => DateTime.utc(d.year, d.month, d.day);
      final days = cut(points.last.date).difference(cut(points.first.date)).inDays;
      final change = points.last.value - points.first.value;
      final shown = show(change.abs());
      if (days > 0) {
        final span = FreyaTexts.shortDays(days);
        final same = shown == show(0);
        final changed = '${change < 0 ? '−' : '+'}$shown\u00A0$label';
        note = same ? '=   $span' : '$changed   $span';
        noteLabel = same ? t.noChangeInDays(days) : '$changed ${t.inDays(days)}';
      }
    }
    return FreyaDashCard(
      children: [
        _Metric(
          name: FreyaTexts.of(context).weight,
          value: show(latest.valueIn(unit, categoryUnit: category.unit)),
          unit: label,
          note: note,
          noteLabel: noteLabel,
          points: [for (final p in points) p.value],
          onOpen: () => unawaited(Navigator.pushNamed(context, WeightScreen.routeName)),
          onAdd: add,
        ),
      ],
    );
  }
}

/// More would push the calendar and the trophies out of reach (Apple Health alone adds a dozen).
const _maxMeasurements = 3;

/// The first measurements in the user's own order; the title opens all of them.
class FreyaMeasurementsCard extends ConsumerWidget {
  const FreyaMeasurementsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(measurementCategoriesProvider);
    if (state.hasError && !state.hasValue) {
      return FreyaNoteCard(
        sign: Icons.straighten_rounded,
        title: FreyaTexts.of(context).notLoaded,
        titleLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).measurements),
        button: FreyaTexts.of(context).tryAgain,
        icon: Icons.refresh_rounded,
        iconOnly: true,
        onPressed: () => ref.invalidate(measurementCategoriesProvider),
      );
    }
    if (!state.hasValue) {
      return FreyaLoadingCard(title: FreyaTexts.of(context).measurements, heights: const [40]);
    }
    // As upstream: a group's parts are inside it, weight has its own card.
    final all = state.value!.where((c) => c.parentId == null && !c.isOfficialBodyWeight).toList();
    if (all.isEmpty) {
      return FreyaNoteCard(
        sign: Icons.straighten_rounded,
        title: '–',
        titleLabel: FreyaTexts.of(context).noMeasurements,
        iconOnly: true,
        button: FreyaTexts.of(context).newMeasurement,
        icon: Icons.add_rounded,
        onPressed: () => _openForm(
          context,
          AppLocalizations.of(context).newEntry,
          const MeasurementCategoryForm(),
          list: true,
        ),
      );
    }
    final latest = ref.watch(latestMeasurementEntriesProvider).value ?? const {};
    final c = FreyaColors.of(context);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        FreyaLinkRow(
          header: true,
          icon: Icons.straighten_rounded,
          titleLabel: FreyaTexts.of(context).measurements,
          title: '',
          note: all.length > _maxMeasurements ? '${all.length}' : null,
          noteLabel: FreyaTexts.of(context).seeAll(all.length),
          onTap: () =>
              unawaited(Navigator.pushNamed(context, MeasurementCategoriesScreen.routeName)),
        ),
        if (freyaBigText(context)) const SizedBox(height: 8),
        for (final (i, category) in all.take(_maxMeasurements).indexed) ...[
          if (i > 0) Divider(height: 25, thickness: 1, color: c.separator),
          _measurement(context, ref, category, latest),
        ],
      ],
    );
  }

  Widget _measurement(
    BuildContext context,
    WidgetRef ref,
    MeasurementCategory category,
    Map<String, MeasurementEntry> latest,
  ) {
    String format(num v) => measurementValue(
      context,
      v,
      category.unit,
      decimals: category.metricType.displayDecimals,
    );
    final entries = [
      for (final c in category.hasChildren ? category.children : [category]) ?latest[c.id],
    ];
    final List<num> points;
    String value = '—';
    if (category.hasChildren) {
      final values = {
        for (final child in category.children)
          if (latest[child.id] case final MeasurementEntry e)
            child.id!: e.valueIn(child.unit, categoryUnit: child.unit),
      };
      if (values.isNotEmpty) {
        value = quoteGroupReading(category, values, format);
      }
      final parts = groupPointsFor(ref, category, ChartRange.lastMonth).value ?? const {};
      points = [
        ...?category.children
            .map((child) => parts[child.id])
            .firstWhereOrNull((p) => p != null && p.isNotEmpty)
            ?.map((p) => p.value),
      ];
    } else {
      if (entries.isNotEmpty) {
        value = format(entries.first.valueIn(category.unit, categoryUnit: category.unit));
      }
      points = [
        for (final p in _lastMonth(chartPointsFor(ref, category, ChartRange.lastMonth).value))
          p.value,
      ];
    }
    final newest = entries.map((e) => e.date).maxOrNull;
    return _Metric(
      name: category.displayName(context),
      value: value,
      valueLabel: value == '—' ? FreyaTexts.of(context).noMeasurements : null,
      unit: value == '—' ? '' : measurementUnit(category.unit),
      note: switch (newest) {
        null => '',
        final d when DateUtils.isSameDay(d, clock.now()) => '',
        final d => freyaShortAgo(context, d),
      },
      noteLabel: newest == null ? null : freyaAgo(context, newest),
      points: points,
      onOpen: () => unawaited(
        Navigator.pushNamed(
          context,
          MeasurementEntriesScreen.routeName,
          arguments: category.id,
        ),
      ),
      // The server fills the calculated ones and refuses entries.
      onAdd: category.isCalculated
          ? null
          : () => unawaited(openMeasurementEntryForm(context, category)),
    );
  }
}

/// How many trophies there are and the newest. Personal records are not counted, as upstream.
class FreyaTrophiesCard extends ConsumerWidget {
  const FreyaTrophiesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trophies = ref.watch(trophyStateProvider).nonPrTrophies;
    final online = ref.watch(networkStatusProvider);
    if (trophies.isEmpty) {
      return FreyaNoteCard(
        sign: Icons.emoji_events_outlined,
        title: '–',
        // Offline there may be some.
        titleLabel: online ? FreyaTexts.of(context).noTrophies : FreyaTexts.of(context).trophies,
        trailing: online
            ? null
            : FreyaIcon(
                Icons.cloud_off_rounded,
                semanticLabel: FreyaTexts.of(context).offline,
              ),
      );
    }
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final newest = trophies.reduce((a, b) => b.earnedAt.isAfter(a.earnedAt) ? b : a);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        FreyaLinkRow(
          header: true,
          icon: Icons.emoji_events_outlined,
          titleLabel: FreyaTexts.of(context).trophies,
          title: '',
          note: '${trophies.length}',
          noteLabel: FreyaTexts.of(context).earned(trophies.length),
          onTap: () => unawaited(Navigator.of(context).pushNamed(TrophyScreen.routeName)),
        ),
        const SizedBox(height: 4),
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(newest.trophy.name, style: text.titleMedium),
                    Text(
                      freyaShortDate(context, newest.earnedAt),
                      semanticsLabel: freyaSpokenDate(context, newest.earnedAt),
                      style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
