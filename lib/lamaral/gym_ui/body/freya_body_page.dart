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

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/unit_conversion.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_notifier.dart';
import 'package:wger/features/measurements/screens/measurement_category_sort_screen.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/measurements/widgets/metric_picker.dart';
import 'package:wger/features/measurements/widgets/weight_form.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_body.dart';
import 'freya_entries_page.dart';

/// The body tab: the weight with its chart, then every other measurement as on the Dashboard.
class FreyaBodyPage extends ConsumerWidget {
  const FreyaBodyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final state = ref.watch(measurementCategoriesProvider);
    final latest = ref.watch(latestMeasurementEntriesProvider);
    final all = [
      // As upstream: a group's parts are inside it, weight has its own card
      ...?state.value?.where((c) => c.parentId == null && !c.isOfficialBodyWeight),
    ];
    return FreyaPage(
      title: t.body,
      actions: [
        if (all.length > 1)
          FreyaBarButton(
            icon: Icons.swap_vert_rounded,
            label: t.reorder,
            onPressed: () => unawaited(
              Navigator.of(context).pushNamed(MeasurementCategorySortScreen.routeName),
            ),
          ),
      ],
      children: [
        const FreyaPeriodBar(),
        const _WeightCard(),
        if ((state.hasError && !state.hasValue) || (latest.hasError && !latest.hasValue))
          FreyaNoteCard(
            sign: Icons.straighten_rounded,
            title: t.notLoaded,
            titleLabel: t.notLoadedNamed(t.measurements),
            button: t.tryAgain,
            icon: Icons.refresh_rounded,
            iconOnly: true,
            onPressed: () => ref
              ..invalidate(measurementCategoriesProvider)
              ..invalidate(latestMeasurementEntriesProvider),
          )
        else if (!state.hasValue)
          FreyaLoadingCard(title: t.measurements, heights: const [40, 40, 40])
        else if (all.isNotEmpty)
          _MeasurementsCard(all),
        if (state.hasValue)
          FreyaSecondaryButton(
            icon: Icons.add_rounded,
            label: t.newMeasurement,
            onPressed: () => unawaited(showMetricPicker(context)),
          ),
      ],
    );
  }
}

class _MeasurementsCard extends StatelessWidget {
  const _MeasurementsCard(this.categories);

  final List<MeasurementCategory> categories;

  @override
  Widget build(BuildContext context) {
    return FreyaDashCard(
      children: [
        for (final (i, category) in categories.indexed) ...[
          if (i > 0) Divider(height: 25, thickness: 1, color: FreyaColors.of(context).separator),
          FreyaMeasurementRow(
            category,
            key: ValueKey(category.id),
            onOpen: () => unawaited(
              Navigator.pushNamed(
                context,
                MeasurementEntriesScreen.routeName,
                arguments: category.id,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The weight in the profile's unit, with its full chart. Nothing until both came with the first sync.
class _WeightCard extends ConsumerWidget {
  const _WeightCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final categoryState = ref.watch(bodyWeightCategoryOnlyProvider);
    final profileState = ref.watch(userProfileProvider);
    for (final s in <AsyncValue<Object?>>[categoryState, profileState]) {
      if (s.hasError && !s.hasValue) {
        return FreyaNoteCard(
          sign: Icons.monitor_weight_outlined,
          title: t.notLoaded,
          titleLabel: t.notLoadedNamed(t.weight),
          button: t.tryAgain,
          icon: Icons.refresh_rounded,
          iconOnly: true,
          onPressed: () => ref
            ..invalidate(bodyWeightCategoryOnlyProvider)
            ..invalidate(userProfileProvider),
        );
      }
    }
    final category = categoryState.value;
    final profile = profileState.value;
    if (category == null || profile == null) {
      return FreyaLoadingCard(title: t.weight, heights: const [40, 180]);
    }
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      children: [
        FreyaLinkRow(
          header: true,
          title: t.weight,
          onTap: () => unawaited(Navigator.pushNamed(context, WeightScreen.routeName)),
        ),
        FreyaSeriesChart(
          category,
          unit: freyaWeightUnit(context, isMetric: profile.isMetric),
          legend: false,
          trailing: FreyaSquareButton(
            icon: Icons.add_rounded,
            tooltip: t.logWeight,
            onPressed: () => freyaOpenForm(context, t.logWeight, WeightForm(category)),
          ),
        ),
      ],
    );
  }
}

/// Weight is stored in kg or lb and shown in the profile's.
FreyaUnit freyaWeightUnit(BuildContext context, {required bool isMetric}) => (
  unit: weightDisplayUnit(isMetric),
  label: weightUnit(isMetric, context),
  decimals: 1,
);
