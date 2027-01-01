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
// The page behind a measurement: its newest value and chart, its parts if it is a group, then every entry. The charts
// and the numbers they draw are upstream's.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/widgets/confirm_delete_dialog.dart';
import 'package:wger/core/widgets/object_gone_redirect.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/charts/colors.dart';
import 'package:wger/features/measurements/charts/data.dart';
import 'package:wger/features/measurements/charts/range.dart';
import 'package:wger/features/measurements/charts/series.dart';
import 'package:wger/features/measurements/models/measurement_calculation.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/chart_range_setting.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/widgets/forms/category.dart';
import 'package:wger/features/measurements/widgets/helpers.dart';
import 'package:wger/features/measurements/widgets/weight_form.dart';
import 'package:wger/features/nutrition/models/nutritional_plan.dart';
import 'package:wger/features/nutrition/providers/nutrition_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_body.dart';
import 'freya_body_page.dart';

/// The weight: the same page, in the profile's unit and with the weight's own form.
class FreyaWeightPage extends ConsumerWidget {
  const FreyaWeightPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final states = [ref.watch(bodyWeightCategoryOnlyProvider), ref.watch(userProfileProvider)];
    final category = ref.watch(bodyWeightCategoryOnlyProvider).value;
    final profile = ref.watch(userProfileProvider).value;
    if (category == null || profile == null) {
      return FreyaPage(
        title: t.weight,
        children: [
          if (states.any((s) => s.hasError && !s.hasValue))
            FreyaNoteCard(
              title: t.notLoaded,
              button: t.tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: () => ref
                ..invalidate(bodyWeightCategoryOnlyProvider)
                ..invalidate(userProfileProvider),
            )
          else
            FreyaLoadingCard(title: t.weight, heights: const [40, 180]),
        ],
      );
    }
    return _Entries(
      category,
      title: t.weight,
      unit: freyaWeightUnit(context, isMetric: profile.isMetric),
      logLabel: t.logWeight,
      form: ([entry]) => WeightForm(category, entry),
    );
  }
}

enum _CategoryAction { edit, delete }

class FreyaEntriesPage extends ConsumerWidget {
  const FreyaEntriesPage(this.categoryId, {super.key});

  final String categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final state = ref.watch(measurementCategoryProvider(categoryId));
    final category = state.value;
    if (category == null) {
      // Deleted here or on another device
      if (state.hasValue) {
        return objectGoneRedirect(context);
      }
      return FreyaPage(
        title: t.measurement,
        children: [
          if (state.hasError)
            FreyaNoteCard(
              title: t.notLoaded,
              button: t.tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: () => ref.invalidate(measurementCategoryProvider(categoryId)),
            )
          else
            FreyaLoadingCard(title: t.measurement, heights: const [40, 180]),
        ],
      );
    }
    return _Entries(
      category,
      title: category.displayName(context),
      unit: freyaUnitOf(category),
      logLabel: t.log(category.displayName(context)),
      menu: freyaMenu<_CategoryAction>(
        label: t.more,
        items: [
          if (category.isEditable) (_CategoryAction.edit, Icons.edit_rounded, t.editMeasurement),
          (_CategoryAction.delete, Icons.delete_outline_rounded, t.deleteMeasurement),
        ],
        onSelected: (action) => switch (action) {
          _CategoryAction.edit => freyaOpenForm(
            context,
            t.editMeasurement,
            MeasurementCategoryForm(category),
            list: true,
          ),
          _CategoryAction.delete => unawaited(
            showConfirmDeleteDialog(
              context,
              itemName: category.displayName(context),
              onConfirm: () => ref.read(measurementProvider.notifier).deleteCategory(category.id!),
              onDeleted: () => Navigator.of(context).pop(),
            ),
          ),
        },
      ),
      form: ([entry]) => freyaEntryForm(category, entry),
    );
  }
}

/// A "…" with an icon before each of its choices.
Widget freyaMenu<T>({
  required String label,
  required List<(T, IconData, String)> items,
  required void Function(T) onSelected,
}) => PopupMenuButton<T>(
  tooltip: label,
  icon: const FreyaIcon(Icons.more_horiz_rounded, size: 24, max: 1.3),
  onSelected: onSelected,
  itemBuilder: (_) => [
    for (final (value, icon, text) in items)
      PopupMenuItem(
        value: value,
        child: Row(
          children: [
            FreyaIcon(icon, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
  ],
);

class _Entries extends ConsumerStatefulWidget {
  const _Entries(
    this.category, {
    required this.title,
    required this.unit,
    required this.logLabel,
    required this.form,
    this.menu,
  });

  final MeasurementCategory category;
  final String title;
  final FreyaUnit unit;
  final String logLabel;
  final Widget Function([MeasurementEntry? entry]) form;
  final Widget? menu;

  @override
  ConsumerState<_Entries> createState() => _EntriesState();
}

class _EntriesState extends ConsumerState<_Entries> {
  static const _pageSize = 50;

  /// Entries are read a page at a time: a history can run into five figures.
  int _limit = _pageSize;
  bool _hasMore = false;
  List<MeasurementEntry> _last = const [];

  bool _growNearEnd(ScrollMetrics metrics) {
    if (_hasMore && metrics.axis == Axis.vertical && metrics.extentAfter < 400) {
      _hasMore = false;
      setState(() => _limit += _pageSize);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final category = widget.category;
    final page = ref.watch(
      category.hasChildren
          ? measurementGroupEntriesPageProvider(category.id!, _limit)
          : measurementEntriesPageProvider(category.id!, _limit),
    );
    // The page before stays while a longer one loads, or the list would jump to the top
    final entries = _last = page.value ?? _last;
    _hasMore = page.hasValue && !page.isLoading && entries.length >= _limit;
    final latest = ref.watch(latestMeasurementEntriesProvider);
    final rows = category.hasChildren
        ? [for (final reading in groupReadings(category, entries)) _readingRow(reading)]
        : [for (final entry in entries) _entryRow(entry)];

    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _growNearEnd(n.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) => _growNearEnd(n.metrics),
        child: FreyaPage(
          title: widget.title,
          actions: [?widget.menu],
          bottom: category.isCalculated
              ? null
              : FreyaPrimaryButton(
                  icon: Icons.add_rounded,
                  label: t.logOne,
                  spoken: widget.logLabel,
                  onPressed: () => freyaOpenForm(context, widget.logLabel, widget.form()),
                ),
          children: [
            const FreyaPeriodBar(),
            FreyaDashCard(
              children: [
                if (category.isCalculated) ...[
                  _CalculatedFrom(category),
                  const SizedBox(height: 8),
                ],
                if (category.hasChildren)
                  _GroupChart(category)
                else
                  FreyaSeriesChart(category, unit: widget.unit),
              ],
            ),
            if (category.hasChildren) _PartsCard(category),
            if ((page.hasError && !page.hasValue && entries.isEmpty) ||
                (latest.hasError && !latest.hasValue))
              FreyaNoteCard(
                title: t.notLoaded,
                button: t.tryAgain,
                icon: Icons.refresh_rounded,
                iconOnly: true,
                onPressed: () => ref
                  ..invalidate(latestMeasurementEntriesProvider)
                  ..invalidate(
                    category.hasChildren
                        ? measurementGroupEntriesPageProvider(category.id!, _limit)
                        : measurementEntriesPageProvider(category.id!, _limit),
                  ),
              ),
            if (!page.hasValue && !page.hasError && entries.isEmpty)
              FreyaLoadingCard(title: widget.title, heights: const [40, 40, 40]),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _entryRow(MeasurementEntry entry) {
    final t = FreyaTexts.of(context);
    final category = widget.category;
    final shown = freyaWithUnit(
      widget.unit,
      freyaExact(
        context,
        widget.unit,
        entry.valueIn(widget.unit.unit, categoryUnit: category.unit),
      ),
    );
    final c = FreyaColors.of(context);
    return _EntryRow(
      key: ValueKey(entry.id),
      value: shown,
      date: entry.date,
      trailing: [
        if (entry.isImported && entry.isEditable) ...[
          const SizedBox(width: 12),
          FreyaIcon(
            Icons.monitor_heart_outlined,
            size: 20,
            color: c.secondaryLabel,
            semanticLabel: t.imported,
          ),
        ],
        // A calculated value belongs to what it is calculated from
        if (!entry.isEditable)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FreyaIcon(
              Icons.calculate_outlined,
              size: 20,
              color: c.secondaryLabel,
              semanticLabel: t.calculated,
            ),
          )
        else
          freyaMenu<_CategoryAction>(
            label: t.moreFor('$shown, ${freyaEntryDay(context, entry.date, spoken: true)}'),
            items: [
              (_CategoryAction.edit, Icons.edit_rounded, t.edit),
              (_CategoryAction.delete, Icons.delete_outline_rounded, t.delete),
            ],
            onSelected: (action) => switch (action) {
              _CategoryAction.edit => freyaOpenForm(context, t.edit, widget.form(entry)),
              _CategoryAction.delete => unawaited(
                showConfirmDeleteDialog(
                  context,
                  itemName: shown,
                  warning: entry.isImported
                      ? AppLocalizations.of(context).importedEntryOverwriteWarning
                      : null,
                  onConfirm: () => ref.read(measurementProvider.notifier).deleteEntry(entry.id!),
                ),
              ),
            },
          ),
      ],
    );
  }

  /// A group's reading is several entries: it is changed on the pages of its parts.
  Widget _readingRow((DateTime, Map<String, num>) reading) {
    final (date, values) = reading;
    final category = widget.category;
    final total = category.children.firstWhereOrNull((c) => c.metricType.isGroupTotal)?.id;
    String show(num v) => freyaExact(context, widget.unit, v);
    return _EntryRow(
      key: ValueKey(date),
      value: freyaWithUnit(widget.unit, quoteGroupReading(category, values, show)),
      date: date,
      // "118/76" says it all; a night's total doesn't
      detail: total == null && values.length < 3
          ? null
          : [
              for (final part in category.children)
                if (values[part.id] case final v? when part.id != total)
                  '${part.displayName(context)}\u00A0${show(v)}',
            ].join(' · '),
    );
  }
}

/// What the server calculates it from, in full: upstream's mark cuts the sentence at larger texts.
class _CalculatedFrom extends ConsumerWidget {
  const _CalculatedFrom(this.category);

  final MeasurementCategory category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = FreyaColors.of(context);
    final sourceId = category.dynamicParams?['category_id'];
    final source = (ref.watch(measurementCategoriesProvider).value ?? const <MeasurementCategory>[])
        .firstWhereOrNull((candidate) => candidate.id == sourceId);
    // A calculation from a newer server has no sentence here
    final from = calculationTypeOf(
      category.dynamicType,
    )?.localizedDescription(context, category: source?.displayName(context) ?? '');
    return MergeSemantics(
      child: Row(
        children: [
          FreyaIcon(
            Icons.calculate_outlined,
            size: 20,
            color: c.secondaryLabel,
            semanticLabel: FreyaTexts.of(context).calculated,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              from ?? FreyaTexts.of(context).calculated,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Ter, 29 dez", with the year unless it is this one.
String freyaEntryDay(BuildContext context, DateTime date, {bool spoken = false}) {
  if (date.year == clock.now().year) {
    return spoken ? freyaSpokenDate(context, date) : freyaLongDate(context, date);
  }
  final t = FreyaTexts.of(context);
  final text = DateFormat(
    spoken ? t.spokenDayYearPattern : t.dayYearPattern,
    formatLocale(context).toString(),
  ).format(date);
  return spoken ? text : freyaCapital(text.replaceAll('.', ''));
}

/// "82,1 kg   Ter, 29 dez" and what can be done with it.
class _EntryRow extends StatelessWidget {
  const _EntryRow({
    super.key,
    required this.value,
    required this.date,
    this.detail,
    this.trailing = const [],
  });

  final String value;
  final DateTime date;
  final String? detail;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final day = Text(
      freyaEntryDay(context, date),
      semanticsLabel: freyaEntryDay(context, date, spoken: true),
      style: quiet,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.separator)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Large texts: always below, or the days would jump from side to side with their width
                      if (freyaBigText(context)) ...[
                        Text(value, style: text.titleMedium),
                        day,
                      ] else
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          children: [
                            Text(value, style: text.titleMedium),
                            day,
                          ],
                        ),
                      if (detail != null) Text(detail!, style: quiet),
                    ],
                  ),
                ),
              ),
            ),
            ...trailing,
          ],
        ),
      ),
    );
  }
}

// --- the charts ------------------------------------------------------------------------------------------------------

/// Upstream's chart; its axis texts grow only as far as they fit. VoiceOver has the numbers beside and below it.
Widget _chartBox(Widget chart) => ExcludeSemantics(
  child: MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.3,
    child: SizedBox(height: 200, child: chart),
  ),
);

Widget _noData(BuildContext context) => SizedBox(
  height: 80,
  child: Center(
    child: Text(
      AppLocalizations.of(context).noDataAvailable,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
    ),
  ),
);

Widget _notDrawn(BuildContext context) => SizedBox(
  height: 80,
  child: Center(child: Text(FreyaTexts.of(context).notLoaded)),
);

/// The newest value, what the period did to it, [trailing] beside them, the chart and the names of its lines.
class FreyaSeriesChart extends ConsumerWidget {
  const FreyaSeriesChart(
    this.category, {
    super.key,
    required this.unit,
    this.legend = true,
    this.trailing,
  });

  final MeasurementCategory category;
  final FreyaUnit unit;
  final bool legend;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(chartRangeSettingProvider);
    final plans = legend && category.metricType.correlatesWithNutrition
        ? ref.watch(nutritionProvider).value?.plans ?? const <NutritionalPlan>[]
        : const <NutritionalPlan>[];
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: FreyaHeadline(category, unit: unit, size: 34)),
            ?trailing,
          ],
        ),
        const SizedBox(height: 12),
        MeasurementChartArea<List<MeasurementChartEntry>>(
          identity: category.id!,
          watch: (ref) => chartPointsFor(ref, category, range, targetUnit: unit.unit),
          loading: const SizedBox(height: 200),
          onError: (context, _) => [_notDrawn(context)],
          builder: (context, all) => _drawn(context, all, range, plans),
        ),
      ],
    );
  }

  List<Widget> _drawn(
    BuildContext context,
    List<MeasurementChartEntry> all,
    ChartRange range,
    List<NutritionalPlan> plans,
  ) {
    final t = FreyaTexts.of(context);
    final settings = category.chartSettings;
    final (:entries, :average) = chartSeriesFor(all, range, settings);
    final kind = resolveChartTypeForData(category.metricType, category.chartType, entries);
    final lines = kind == ChartType.line && !category.metricType.isSummedPerDay;
    final period = settings.trend.emaPeriod;
    final scheme = Theme.of(context).colorScheme;
    final shownPlans = lines ? plans : const <NutritionalPlan>[];
    final l10n = AppLocalizations.of(context);
    final name = category.displayName(context);
    // What the bars of these two are can't be seen
    final caption = switch (kind) {
      ChartType.delta => l10n.chartWeeklyChangeTitle(name),
      ChartType.distribution => l10n.chartDistributionTitle(name),
      _ => null,
    };
    return [
      if (caption != null && entries.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SizedBox(
            width: double.infinity,
            child: Text(
              caption,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
            ),
          ),
        ),
      if (entries.isEmpty)
        _noData(context)
      else
        _chartBox(
          buildChartForMetricType(
            category.metricType,
            entries,
            settings.averageWindow == null ? const [] : average,
            unit.label,
            chartType: category.chartType,
            settings: settings,
            planPeriods: [
              for (final plan in shownPlans)
                (
                  range: DateTimeRange(start: plan.startDate, end: plan.endDate ?? clock.now()),
                  name: plan.getLabel(context),
                ),
            ],
            distribution: MeasurementDistributionChart(
              category: category,
              range: range,
              unitLabel: unit.label,
              targetUnit: unit.unit,
            ),
          ),
        ),
      if (legend && lines && entries.isNotEmpty)
        _Legend([
          (scheme.primary, t.values, null),
          if (settings.averageWindow case final days?)
            (scheme.tertiary, t.averageOf(days), t.spokenAverageOf(days)),
          if (period != null) (scheme.secondary, t.trend, null),
          if (shownPlans.isNotEmpty) (planBandColor(context), t.plan, null),
        ]),
    ];
  }
}

/// The names of a chart's lines, as many beside each other as fit.
class _Legend extends StatelessWidget {
  const _Legend(this.lines);

  final List<(Color, String, String?)> lines;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(top: 10),
    alignment: AlignmentDirectional.centerStart,
    child: Wrap(
      spacing: 16,
      runSpacing: 4,
      children: [
        for (final (color, name, spoken) in lines)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Dot(color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  name,
                  semanticsLabel: spoken,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
                ),
              ),
            ],
          ),
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      // The plan's band is too faint for a dot of its own
      border: color.a > 0 && color.a < 1
          ? Border.all(color: FreyaColors.of(context).accentBright, width: 1.5)
          : null,
    ),
    child: const SizedBox.square(dimension: 10),
  );
}

/// A group's newest reading and the chart that shows its parts together.
class _GroupChart extends ConsumerWidget {
  const _GroupChart(this.group);

  final MeasurementCategory group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(chartRangeSettingProvider);
    return Column(
      children: [
        FreyaHeadline(group, size: 34),
        const SizedBox(height: 12),
        MeasurementChartArea<Map<String, List<MeasurementChartEntry>>>(
          identity: group.id!,
          watch: (ref) => groupPointsFor(ref, group, range),
          loading: const SizedBox(height: 200),
          onError: (context, _) => [_notDrawn(context)],
          builder: (context, points) => [
            if (groupHasData(points))
              _chartBox(buildGroupChart(context, group, points))
            else
              _noData(context),
          ],
        ),
      ],
    );
  }
}

/// A group's parts with their newest values; each opens its own page, where its entries can be changed.
class _PartsCard extends ConsumerWidget {
  const _PartsCard(this.group);

  final MeasurementCategory group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(latestMeasurementEntriesProvider);
    final latest = state.value ?? const {};
    final points = groupPointsFor(ref, group, ref.watch(chartRangeSettingProvider)).value;
    final summed = group.metricType.isSummedPerDay;
    final stacked = summed ? stackableComponents(group) : group.children;
    // Two values drawn as one bar have one colour; without a pair they are two lines
    final asBar =
        !summed && stacked.length == 2 && groupRangeEntries(points ?? const {}).isNotEmpty;
    return FreyaDashCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      children: [
        for (final child in group.children)
          Row(
            children: [
              // Ties a part to its colour
              if (points != null && !asBar) ...[
                _Dot(
                  switch (stacked.indexWhere((c) => c.id == child.id)) {
                    < 0 => Colors.transparent,
                    final i => componentColor(context, i),
                  },
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: FreyaLinkRow(
                  title: child.displayName(context),
                  style: Theme.of(context).textTheme.bodyLarge,
                  note: switch (freyaLatest(context, child, latest).value) {
                    null => '—',
                    final v => freyaWithUnit(freyaUnitOf(child), v),
                  },
                  noteLabel: latest[child.id] == null
                      ? freyaNoValue(context, state, child.displayName(context))
                      : null,
                  noteStyle: Theme.of(context).textTheme.titleMedium,
                  onTap: () => unawaited(
                    Navigator.pushNamed(
                      context,
                      MeasurementEntriesScreen.routeName,
                      arguments: child.id,
                    ),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
