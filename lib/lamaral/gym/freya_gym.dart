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

// Freya gym UI (feature freya_gym_ui), health runbooks/freya-visual-redesign-PLAN.md §3.1/§3.2.
// The one hook in upstream gym_mode.dart (_getContent) asks freyaGymPage() first; null = upstream page.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/elapsed_time.dart';
import 'package:wger/features/routines/widgets/gym_mode/workout_menu.dart';
import 'package:wger/lamaral/theme/freya_theme.dart';

import 'freya_log_page.dart';
import 'freya_rest_page.dart';

/// Freya's page for [slotPage], or null to keep upstream's (exercise overview, ...).
Widget? freyaGymPage(PageController controller, SlotPageEntry slotPage) => switch (slotPage.type) {
  SlotPageType.log => FreyaLogPage(controller, slotPage.key),
  SlotPageType.timer => FreyaRestPage(controller, slotPage.key),
  _ => null,
};

/// "62,5" / "10": a number the PT-BR way, without trailing zeros.
String freyaNum(BuildContext context, num value) =>
    NumberFormat('#,##0.##', Localizations.localeOf(context).toString()).format(value);

/// "10 × 60 kg" from reps/weight; null when there are no reps.
String? freyaSetText(BuildContext context, num? reps, num? weight, String? unit) {
  if (reps == null) {
    return null;
  }
  final r = freyaNum(context, reps);
  if (weight == null || weight == 0) {
    return '$r\u00A0rep.';
  }
  // Non-breaking spaces: "10 × 60 kg" never wraps inside.
  return '$r\u00A0×\u00A0${freyaNum(context, weight)}\u00A0${unit ?? 'kg'}';
}

/// Gym-mode top bar: close, a centred [title] over "Treino m:ss", the workout menu.
class FreyaGymTopBar extends StatelessWidget {
  const FreyaGymTopBar({super.key, this.title});

  final String? title;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: Icon(Icons.close_rounded, color: c.secondaryLabel),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: Column(
              children: [
                if (title != null)
                  Text(
                    title!,
                    style: text.titleMedium,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                const _WorkoutClock(),
              ],
            ),
          ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).showMenuTooltip,
            icon: Icon(Icons.more_horiz_rounded, color: c.secondaryLabel),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => const WorkoutMenuDialog(),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Treino 32:10": the workout clock, small, in the top bar.
class _WorkoutClock extends ConsumerStatefulWidget {
  const _WorkoutClock();

  @override
  ConsumerState<_WorkoutClock> createState() => _WorkoutClockState();
}

class _WorkoutClockState extends ConsumerState<_WorkoutClock> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final gymState = ref.watch(gymStateProvider);
    if (!gymState.showWorkoutDuration) {
      return const SizedBox.shrink();
    }
    final elapsed = clock.now().difference(gymState.workoutStart);
    final c = FreyaColors.of(context);
    final style = Theme.of(context).textTheme.bodySmall!.copyWith(color: c.secondaryLabel);
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'Treino '),
          TextSpan(
            text: ElapsedWorkoutTimer.format(elapsed.isNegative ? Duration.zero : elapsed),
            style: freyaNumberStyle(
              style.fontSize!,
              color: c.secondaryLabel,
              weight: FontWeight.w500,
            ),
          ),
        ],
      ),
      style: style,
    );
  }
}
