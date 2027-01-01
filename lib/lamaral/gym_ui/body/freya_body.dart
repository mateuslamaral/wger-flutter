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
// What the body's pages share: the period, a measurement with its little chart, what changed in the period.

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/features/measurements/charts/calendar.dart';
import 'package:wger/features/measurements/charts/data.dart';
import 'package:wger/features/measurements/charts/range.dart';
import 'package:wger/features/measurements/charts/series.dart';
import 'package:wger/features/measurements/charts/spark.dart';
import 'package:wger/features/measurements/models/measurement_bucket.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/chart_range_setting.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/widgets/charts/spark_charts.dart';
import 'package:wger/features/measurements/widgets/forms/entry.dart';
import 'package:wger/features/measurements/widgets/forms/group_entry.dart';
import 'package:wger/features/measurements/widgets/helpers.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_body_page.dart';
import 'freya_entries_page.dart';

// --- the hooks in upstream's screens (90_gym_ui.py U12); null keeps upstream's ---------------------------------------

Widget? freyaBodyPage() => const FreyaBodyPage();
Widget? freyaWeightPage() => const FreyaWeightPage();
Widget? freyaEntriesPage(Object? categoryId) =>
    categoryId is String ? FreyaEntriesPage(categoryId) : null;

// --- the period ------------------------------------------------------------------------------------------------------

/// How far back the charts go: one setting for the overview and the pages behind it, as upstream.
class FreyaPeriodBar extends ConsumerWidget {
  const FreyaPeriodBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final range = ref.watch(chartRangeSettingProvider);
    Widget button(ChartRange r, String label, String spoken) {
      final on = r == range;
      return Semantics(
        container: true,
        button: true,
        selected: on,
        inMutuallyExclusiveGroup: true,
        label: '${t.period}, $spoken',
        excludeSemantics: true,
        onTap: () => ref.read(chartRangeSettingProvider.notifier).set(r),
        child: Material(
          color: on ? c.progress : Colors.transparent,
          borderRadius: const BorderRadius.all(Radius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => ref.read(chartRangeSettingProvider.notifier).set(r),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: freyaBigText(context) ? 10 : 3,
                  vertical: 6,
                ),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  // "3 meses" is a little wider than its fifth of a small iPhone
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.titleSmall!.copyWith(
                        color: on ? c.onProgress : c.label,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final buttons = [
      button(ChartRange.lastWeek, FreyaTexts.shortDays(7), t.spokenOneWeek),
      button(ChartRange.lastMonth, t.oneMonth, t.spokenOneMonth),
      button(ChartRange.last3Months, t.threeMonths, t.spokenThreeMonths),
      button(ChartRange.lastYear, t.oneYear, t.spokenOneYear),
      button(ChartRange.all, t.allTime, t.allTime),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.fill,
          borderRadius: const BorderRadius.all(Radius.circular(10)),
        ),
        // One row while the words fit, else as many rows as they need.
        child: freyaBigText(context)
            ? Wrap(alignment: WrapAlignment.spaceAround, spacing: 8, children: buttons)
            : Row(children: [for (final b in buttons) Expanded(child: b)]),
      ),
    );
  }
}

// --- numbers ---------------------------------------------------------------------------------------------------------

/// How values are shown: "82,1 kg". Weight is stored in the unit it was entered in; the profile decides the one shown.
typedef FreyaUnit = ({String unit, String label, int? decimals});

FreyaUnit freyaUnitOf(MeasurementCategory category) => (
  unit: category.unit,
  label: measurementUnit(category.unit),
  // A ratio like 0,48 is nothing at one decimal
  decimals: category.dynamicType == 'WHTR' ? 2 : category.metricType.displayDecimals,
);

String freyaValue(BuildContext context, FreyaUnit u, num value) =>
    measurementValue(context, value, u.unit, decimals: u.decimals);

/// A stored value as it was entered: the list of entries rounds nothing, unlike the value "at a glance".
String freyaExact(BuildContext context, FreyaUnit u, num value) =>
    measurementValue(context, value, u.unit);

String freyaWithUnit(FreyaUnit u, String value) =>
    u.label.isEmpty ? value : '$value\u00A0${u.label}';

/// What a period did to a measurement: "−0,6 kg" in "29 d", or the average of what is added up per day (steps, sleep).
({String shown, String span, String spoken})? freyaPeriodNote(
  BuildContext context,
  FreyaUnit u,
  List<MeasurementChartEntry> points, {
  required bool summed,
}) {
  final t = FreyaTexts.of(context);
  if (summed) {
    if (points.isEmpty) {
      return null;
    }
    final average = t.average(
      freyaWithUnit(u, freyaValue(context, u, points.map((p) => p.value).average)),
    );
    return (shown: average, span: '', spoken: average);
  }
  if (points.length < 2) {
    return null;
  }
  final sorted = points.sortedBy((p) => p.date);
  final days = daysBetween(sorted.first.date, sorted.last.date);
  if (days == 0) {
    return null;
  }
  final change = sorted.last.value - sorted.first.value;
  final shown = freyaValue(context, u, change.abs());
  final span = FreyaTexts.shortDays(days);
  if (shown == freyaValue(context, u, 0)) {
    return (shown: '=', span: span, spoken: t.noChangeInDays(days));
  }
  final changed = '${change < 0 ? '−' : '+'}${freyaWithUnit(u, shown)}';
  return (shown: changed, span: span, spoken: '$changed ${t.inDays(days)}');
}

/// The newest value, and when it was measured; a group's is put together as upstream does ("118/76").
({String? value, DateTime? date}) freyaLatest(
  BuildContext context,
  MeasurementCategory category,
  Map<String, MeasurementEntry> latest, {
  FreyaUnit? unit,
}) {
  final u = unit ?? freyaUnitOf(category);
  if (!category.hasChildren) {
    final entry = latest[category.id];
    return entry == null
        ? (value: null, date: null)
        : (
            value: freyaValue(context, u, entry.valueIn(u.unit, categoryUnit: category.unit)),
            date: entry.date,
          );
  }
  final entries = {
    for (final child in category.children)
      if (latest[child.id] case final MeasurementEntry e) child: e,
  };
  return entries.isEmpty
      ? (value: null, date: null)
      : (
          value: quoteGroupReading(
            category,
            {
              for (final MapEntry(key: child, value: e) in entries.entries)
                child.id!: e.valueIn(child.unit, categoryUnit: child.unit),
            },
            (v) => freyaValue(context, u, v),
          ),
          date: entries.values.map((e) => e.date).max,
        );
}

/// What the period's change or average is made of: one value per day, whatever the chart below it draws. Empty for a
/// group like blood pressure: the change of two values at once is no one number.
AsyncValue<List<MeasurementChartEntry>> freyaPeriodPoints(
  WidgetRef ref,
  MeasurementCategory category,
  ChartRange range, {
  required String unit,
}) {
  const level = MeasurementBucketLevel.day;
  final summed = category.metricType.isSummedPerDay;
  if (!category.hasChildren) {
    return ref
        .watch(measurementChartBucketsProvider(category.id!, range.countCutoff, null, level))
        .whenData(
          (buckets) => chartEntriesForBuckets(
            buckets,
            targetUnit: unit,
            categoryUnit: category.unit,
            summed: summed,
          ),
        );
  }
  if (!summed) {
    return const AsyncData([]);
  }
  return ref
      .watch(measurementGroupBucketsProvider(category.id!, range.countCutoff, level))
      .whenData((buckets) {
        final points = groupComponentPoints(category, buckets);
        final total = category.children.firstWhereOrNull((c) => c.metricType.isGroupTotal)?.id;
        if (points[total] case final List<MeasurementChartEntry> totals when totals.isNotEmpty) {
          return totals;
        }
        // The time awake is no part of the sleep
        final asleep = stackableComponents(
          category,
        ).where((c) => c.metricType != MetricType.sleepAwake).toList();
        return [
          for (final day in groupStackedEntries(asleep, points))
            MeasurementChartEntry(day.total, day.date),
        ];
      });
}

/// What VoiceOver says for a value that isn't there.
String freyaNoValue(BuildContext context, AsyncValue<Object?> latest, String name) {
  final t = FreyaTexts.of(context);
  return latest.hasValue
      ? t.noEntries
      : latest.hasError
      ? t.notLoaded
      : t.loading(name);
}

/// The newest value in large, what the period did to it, and how old it is unless it is from today.
class FreyaHeadline extends ConsumerWidget {
  const FreyaHeadline(this.category, {super.key, this.unit, this.size = 26, this.span = true});

  final MeasurementCategory category;

  /// The category's own if null
  final FreyaUnit? unit;
  final double size;

  /// Off in a list: "−1,5 cm   14 d" beside "12 d" old is two spans, and the period stands above the list
  final bool span;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(chartRangeSettingProvider);
    final latest = ref.watch(latestMeasurementEntriesProvider);
    final u = unit ?? freyaUnitOf(category);
    return MeasurementChartArea<List<MeasurementChartEntry>>(
      identity: category.id!,
      watch: (ref) => freyaPeriodPoints(ref, category, range, unit: u.unit),
      builder: (context, points) => [_drawn(context, u, latest, points)],
      loading: _drawn(context, u, latest, const []),
      onError: (context, _) => [_drawn(context, u, latest, const [])],
    );
  }

  Widget _drawn(
    BuildContext context,
    FreyaUnit u,
    AsyncValue<Map<String, MeasurementEntry>> latest,
    List<MeasurementChartEntry> points,
  ) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final summed = category.metricType.isSummedPerDay;
    final entries = latest.value ?? const {};
    final (:value, :date) = freyaLatest(context, category, entries, unit: u);
    final newest = entries[category.id];
    final note = freyaPeriodNote(context, u, [
      for (final p in points)
        // A day's point is its average: the change is to the value shown
        if (!summed && newest != null && DateUtils.isSameDay(p.date, newest.date))
          MeasurementChartEntry(newest.valueIn(u.unit, categoryUnit: category.unit), p.date)
        else
          p,
    ], summed: summed);
    final old = date != null && !DateUtils.isSameDay(date, clock.now());
    return SizedBox(
      width: double.infinity,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // On one line: "118/76 mmHg" shrinks a little rather than break inside its unit.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text.rich(
              TextSpan(
                text: value ?? '—',
                semanticsLabel: value == null
                    ? freyaNoValue(context, latest, category.displayName(context))
                    : null,
                style: freyaNumberStyle(size, color: c.label),
                children: [
                  if (value != null && u.label.isNotEmpty)
                    TextSpan(
                      text: '\u00A0${u.label}',
                      style: text.titleMedium!.copyWith(color: c.secondaryLabel),
                    ),
                ],
              ),
            ),
          ),
          if (note != null || old)
            Wrap(
              spacing: 14,
              children: [
                if (note != null)
                  Text(
                    span && note.span.isNotEmpty ? '${note.shown}   ${note.span}' : note.shown,
                    semanticsLabel: note.spoken,
                    style: quiet,
                  ),
                if (old)
                  FreyaFact(
                    freyaShortAgo(context, date),
                    icon: Icons.history_rounded,
                    label: freyaAgo(context, date),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The form a value of [category] is logged or changed in.
Widget freyaEntryForm(MeasurementCategory category, [MeasurementEntry? entry]) =>
    // A group holds no entries itself: one reading is a value per part, entered in one go
    category.hasChildren
    ? GroupMeasurementEntryForm(category)
    : MeasurementEntryForm(category.id!, entry);

// --- a measurement of the overview -----------------------------------------------------------------------------------

/// A measurement as on the Dashboard: name, value, note, its chart in small and a "+". The left part opens its page.
class FreyaMeasurementRow extends ConsumerWidget {
  const FreyaMeasurementRow(
    this.category, {
    super.key,
    required this.onOpen,
  });

  final MeasurementCategory category;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final range = ref.watch(chartRangeSettingProvider);
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final name = category.displayName(context);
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
                              Flexible(
                                child: Text(
                                  name,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
                                ),
                              ),
                              if (category.isCalculated) ...[
                                const SizedBox(width: 6),
                                FreyaIcon(
                                  Icons.calculate_outlined,
                                  size: 18,
                                  color: c.secondaryLabel,
                                  semanticLabel: t.calculated,
                                ),
                              ],
                              FreyaIcon(
                                Icons.chevron_right_rounded,
                                size: 20,
                                color: c.secondaryLabel,
                              ),
                            ],
                          ),
                          FreyaHeadline(category, span: false),
                        ],
                      ),
                    ),
                    if (!freyaBigText(context)) ...[
                      const SizedBox(width: 8),
                      ExcludeSemantics(
                        child: SizedBox(
                          width: 104,
                          child: MeasurementChartArea<Widget>(
                            identity: category.id!,
                            watch: (ref) =>
                                category.hasChildren ? _group(ref, range) : _leaf(ref, range),
                            builder: (context, spark) => [SizedBox(height: 44, child: spark)],
                            loading: const SizedBox(height: 44),
                            // Its value and its page don't need the chart
                            onError: (context, _) => const [SizedBox(height: 44)],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        // The server fills the calculated ones and refuses entries: their place stays free, so the charts line up
        if (category.isCalculated)
          const SizedBox(width: 48)
        else
          FreyaSquareButton(
            icon: Icons.add_rounded,
            tooltip: t.log(name),
            onPressed: () => freyaOpenForm(context, t.log(name), freyaEntryForm(category)),
          ),
      ],
    );
  }

  /// The chart in small, as upstream's tile picks it for the type and the user's own choice of chart.
  AsyncValue<Widget> _leaf(WidgetRef ref, ChartRange range) {
    final summed = category.metricType.isSummedPerDay;
    final kind = sparkKindFor(category.metricType, category.chartType);
    final window = sparkWindowFor(kind, cutoff: range.countCutoff);
    final level = kind == SparkKind.delta
        ? MeasurementBucketLevel.week
        : MeasurementBucketLevel.day;
    return ref
        .watch(measurementChartBucketsProvider(category.id!, window.start, null, level))
        .whenData((buckets) {
          final points = chartEntriesForBuckets(
            buckets,
            targetUnit: category.unit,
            categoryUnit: category.unit,
            summed: summed,
          );
          return points.isEmpty ? const SizedBox() : _spark(kind, window, points);
        });
  }

  Widget _spark(SparkKind kind, SparkWindow window, List<MeasurementChartEntry> points) {
    switch (kind) {
      case SparkKind.heatmap:
        return SparkHeatmap(points, weeks: window.slotCount!);
      case SparkKind.delta:
        return SparkBarChart(
          sparkDeltaBars(
            weeklyDeltas(points, summed: category.metricType.isSummedPerDay),
            start: window.start!,
            slotCount: window.slotCount!,
          ),
        );
      case SparkKind.bars:
        return SparkBarChart(
          sparkBars(
            window.weekly ? sparkWeeklyPoints(points) : points,
            start: window.start!,
            slotCount: window.slotCount!,
            slotDays: window.weekly ? 7 : 1,
          ),
        );
      case SparkKind.line:
        final start = window.start ?? dayOf(points.map((p) => p.date).min);
        return SparkLineChart(
          points,
          start: start,
          days: window.days ?? daysBetween(start, clock.now()) + 1,
          dots: sparkIsSparse(points),
        );
    }
  }

  AsyncValue<Widget> _group(WidgetRef ref, ChartRange range) {
    final window = sparkWindowFor(SparkKind.bars, cutoff: range.countCutoff);
    final start = window.start!, slots = window.slotCount!, slotDays = window.weekly ? 7 : 1;
    return ref
        .watch(
          measurementGroupBucketsProvider(category.id!, window.start, MeasurementBucketLevel.day),
        )
        .whenData((buckets) {
          final points = groupComponentPoints(category, buckets);
          if (category.metricType.isSummedPerDay) {
            final stacked = groupStackedEntries(stackableComponents(category), points);
            return stacked.isEmpty
                ? const SizedBox()
                : SparkBarChart(
                    sparkStackedBars(
                      window.weekly ? sparkWeeklyStacks(stacked) : stacked,
                      start: start,
                      slotCount: slots,
                      slotDays: slotDays,
                    ),
                  );
          }
          final ranges = category.children.length == 2
              ? groupRangeEntries(points)
              : const <MeasurementChartEntry>[];
          if (ranges.isNotEmpty) {
            return SparkBarChart(
              sparkFloatingBars(
                window.weekly ? sparkWeeklyPoints(ranges) : ranges,
                start: start,
                slotCount: slots,
                slotDays: slotDays,
              ),
            );
          }
          final first = category.children
              .map((child) => points[child.id])
              .firstWhereOrNull((p) => p != null && p.isNotEmpty);
          return first == null
              ? const SizedBox()
              : SparkLineChart(first, start: start, days: window.days!);
        });
  }
}
