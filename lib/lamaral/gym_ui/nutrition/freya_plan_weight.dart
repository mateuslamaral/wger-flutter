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
// The body weight over a plan: how much it changed, as upstream's list counts it, without calling a gain bad.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/charts/data.dart';
import 'package:wger/features/measurements/measurements.dart';
import 'package:wger/features/measurements/models/measurement_bucket.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

/// The change of the averaged weight from [start] to [end], shown ("+1,0 kg"), and the average's points. Null while it
/// isn't loaded and with too few readings.
({String change, List<num> points})? freyaWeightOver(
  BuildContext context,
  WidgetRef ref,
  DateTime start,
  DateTime? end,
) {
  final category = ref.watch(bodyWeightCategoryOnlyProvider).value;
  final profile = ref.watch(userProfileProvider).value;
  if (category == null || profile == null) {
    return null;
  }
  // All of it: the values at the edges come from the readings around them
  final buckets = ref
      .watch(
        measurementChartBucketsProvider(category.id!, null, null, MeasurementBucketLevel.day),
      )
      .value;
  if (buckets == null) {
    return null;
  }
  final average = movingAverage(
    chartEntriesForBuckets(
      buckets,
      targetUnit: weightDisplayUnit(profile.isMetric),
      categoryUnit: category.unit,
    ),
    days: category.chartSettings.averageWindow ?? ChartSettings.fallbackWindow,
  ).whereDateWithInterpolation(start, end);
  if (average.length < 2) {
    return null;
  }
  final change = average.last.value - average.first.value;
  final number = localizedNumberFormat(context)
    ..minimumFractionDigits = 1
    ..maximumFractionDigits = 1;
  final shown = number.format(change.abs());
  final sign = shown == number.format(0)
      ? ''
      : change < 0
      ? '−'
      : '+';
  return (
    change: '$sign$shown\u00A0${weightUnit(profile.isMetric, context)}',
    points: [for (final p in average) p.value],
  );
}

/// "Peso +1,0 kg" and its line; opens the weight page. Nothing without readings.
class FreyaPlanWeightCard extends ConsumerWidget {
  const FreyaPlanWeightCard({super.key, required this.start, this.end});

  final DateTime start;
  final DateTime? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weight = freyaWeightOver(context, ref, start, end);
    if (weight == null) {
      return const SizedBox.shrink();
    }
    final t = FreyaTexts.of(context);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      children: [
        FreyaLinkRow(
          title: '',
          icon: Icons.monitor_weight_outlined,
          titleLabel: t.weight,
          note: weight.change,
          noteLabel: t.weightChange(weight.change),
          noteStyle: Theme.of(context).textTheme.titleMedium,
          onTap: () => unawaited(Navigator.pushNamed(context, WeightScreen.routeName)),
        ),
        SizedBox(height: 48, child: FreyaSpark(weight.points)),
      ],
    );
  }
}

/// "⚖ +1,0 kg" in a plan's card.
class FreyaWeightFact extends ConsumerWidget {
  const FreyaWeightFact({super.key, required this.start, this.end});

  final DateTime start;
  final DateTime? end;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final weight = freyaWeightOver(context, ref, start, end);
    return weight == null
        ? const SizedBox.shrink()
        : FreyaFact(
            weight.change,
            icon: Icons.monitor_weight_outlined,
            label: FreyaTexts.of(context).weightChange(weight.change),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).label),
          );
  }
}
