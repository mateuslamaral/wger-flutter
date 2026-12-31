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
import 'package:wger/core/consts.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/elapsed_time.dart';
import 'package:wger/features/routines/widgets/gym_mode/workout_menu.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';
import 'package:wger/lamaral/watch/link_state.dart';
import 'package:wger/lamaral/watch/strings.dart' show watchFollowing, watchSessionOpen;

import 'freya_end_page.dart';
import 'freya_log_page.dart';
import 'freya_rest_page.dart';
import 'freya_start_page.dart';

/// Freya's page for [slotPage], or null to keep upstream's (exercise overview, ...).
Widget? freyaGymPage(PageController controller, SlotPageEntry slotPage) => switch (slotPage.type) {
  SlotPageType.log => FreyaLogPage(controller, slotPage.key),
  SlotPageType.timer => FreyaRestPage(controller, slotPage.key),
  _ => null,
};

/// Freya's page before the workout, or null to keep upstream's.
Widget? freyaGymStartPage() => const FreyaStartPage();

/// Freya's one page for the end of the workout (upstream has two), or null to keep upstream's.
Widget? freyaGymEndPage() => const FreyaEndPage();

/// Where "end workout" goes: the end page. Upstream jumps to its summary, which clears the workout on arrival.
int freyaGymEndPageIndex(GymModeState gym) => gym.pageIndexOf('session') ?? gym.totalPages - 1;

/// Text so large (past 1.35x) that things side by side go one below the other.
bool freyaBigText(BuildContext context) => MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;

/// "62,5" / "10": a number the PT-BR way, without trailing zeros.
/// The repetition unit's name, or null for plain repetitions (shown as "reps" / "Repetições").
String? freyaRepUnit(RepetitionUnit? unit) =>
    unit == null || unit.id == REP_UNIT_REPETITIONS_ID ? null : unit.name;

String freyaNum(BuildContext context, num value) =>
    NumberFormat('#,##0.##', Localizations.localeOf(context).toString()).format(value);

/// "10 × 60 kg" from reps/weight; null when there are no reps. [repUnit] is the repetition unit's name when it is
/// not plain repetitions (e.g. "Seconds" for a plank); null = "reps".
String? freyaSetText(
  BuildContext context,
  num? reps,
  num? weight,
  String? unit, {
  String? repUnit,
}) {
  if (reps == null) {
    return null;
  }
  final r = repUnit == null ? freyaNum(context, reps) : '${freyaNum(context, reps)}\u00A0$repUnit';
  if (weight == null || weight == 0) {
    return repUnit == null ? FreyaTexts.reps(reps, r) : r;
  }
  // Non-breaking spaces: "10 × 60 kg" never wraps inside.
  return '$r\u00A0×\u00A0${freyaNum(context, weight)}\u00A0${unit ?? FreyaTexts.kg}';
}

/// Gym-mode top bar (direction A): the workout clock as an elapsed chip at the left, square menu and close
/// buttons at the right. [title] is read by VoiceOver only (the page's name, e.g. "Descanso").
class FreyaGymTopBar extends ConsumerStatefulWidget {
  const FreyaGymTopBar({super.key, this.title});

  final String? title;

  @override
  ConsumerState<FreyaGymTopBar> createState() => _FreyaGymTopBarState();
}

class _FreyaGymTopBarState extends ConsumerState<FreyaGymTopBar> {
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
    final elapsed = clock.now().difference(gymState.workoutStart);
    final shown = elapsed.isNegative ? Duration.zero : elapsed;
    // The watch link: following, or running its own workout; nothing otherwise (no link, starting, Phone alone).
    final pt = FreyaTexts.of(context).pt;
    final c = FreyaColors.of(context);
    final (status, statusColor, statusLabel) = switch (ref.watch(freyaLinkStateProvider)) {
      FreyaLinkState.following => (Icons.watch_rounded, c.accentBright, watchFollowing(pt)),
      FreyaLinkState.watchBusy => (
        Icons.watch_off_outlined,
        c.secondaryLabel,
        watchSessionOpen(pt),
      ),
      _ => (null, null, null),
    };
    final bar = FreyaTopBar(
      elapsed: gymState.showWorkoutDuration ? ElapsedWorkoutTimer.format(shown) : null,
      elapsedLabel: FreyaTexts.of(context).elapsed(shown.inMinutes),
      status: status,
      statusColor: statusColor,
      statusLabel: statusLabel,
      actions: [
        FreyaSquareButton(
          icon: Icons.more_horiz_rounded,
          tooltip: FreyaTexts.of(context).menu,
          onPressed: () => showDialog<void>(
            context: context,
            builder: (ctx) => const WorkoutMenuDialog(),
          ),
        ),
        FreyaSquareButton(
          icon: Icons.close_rounded,
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
    final title = widget.title;
    return title == null ? bar : Semantics(header: true, label: title, child: bar);
  }
}

/// The page's title; menu and close as on the other gym pages. Close leaves the
/// workout open, so it can be taken up again.
class FreyaGymHeader extends StatelessWidget {
  const FreyaGymHeader({
    super.key,
    required this.title,
    this.canEnd = false,
  });

  final String title;

  /// Whether the menu offers to end the workout.
  final bool canEnd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            // Display-sized already: past 1.6x it would push the page's content away (as the log page's header).
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.6,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: Text(title, style: text.headlineSmall)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          FreyaSquareButton(
            icon: Icons.more_horiz_rounded,
            tooltip: FreyaTexts.of(context).menu,
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => WorkoutMenuDialog(showEndWorkoutButton: canEnd),
            ),
          ),
          const SizedBox(width: 8),
          FreyaSquareButton(
            icon: Icons.close_rounded,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

/// Below this height (an iPhone with the keyboard open) the title and the buttons scroll with the page.
const _lowHeight = 560.0;

/// The frame of the pages before and after the workout: [header] on top, [children] scrolling, [buttons] at the bottom.
/// With little height left (the keyboard is open) the header and the buttons scroll along, so a field has room; with
/// [pinButtons] the buttons stay (a page without fields, low because the phone lies on its side).
class FreyaGymFrame extends StatelessWidget {
  const FreyaGymFrame({
    super.key,
    required this.scrollKey,
    required this.header,
    required this.children,
    required this.buttons,
    this.pinButtons = false,
  });

  final Key scrollKey;
  final Widget header;
  final List<Widget> children;
  final Widget buttons;
  final bool pinButtons;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final low = box.maxHeight < _lowHeight;
      return Column(
        children: [
          if (!low) header,
          // Keyed, like the children that hold fields: they keep their state and focus when the layout changes.
          Expanded(
            key: const ValueKey('freya-gym-body'),
            child: SingleChildScrollView(
              key: scrollKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (low) header,
                  ...children,
                  if (low && !pinButtons) FreyaToastFloor(child: buttons),
                ],
              ),
            ),
          ),
          if (!low || pinButtons) FreyaToastFloor(child: buttons),
        ],
      );
    },
  );
}
