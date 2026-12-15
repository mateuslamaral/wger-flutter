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

// Freya (lamaral fork): the dashboard's week hero, direction A "neon runic" (health design/freya/direction-A-spec.md).
// A chamfered card with the week's progress ring (the screen's one glow) and the seven days. Shown only when the
// user has chosen training days; tapping it opens the weekly summary (the same screen as the banner's "Ver semana").

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/weekly_summary_screen.dart';
import 'package:wger/lamaral/theme/freya_theme.dart';
import 'package:wger/lamaral/theme/freya_widgets.dart';

class FreyaWeekHero extends ConsumerWidget {
  const FreyaWeekHero({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Same gates as the banner: nothing (and no prefs read) with the feature off or no training days.
    if (!ref.watch(remindersFeatureOnProvider)) {
      return const SizedBox.shrink();
    }
    final settings = ref.watch(reminderSettingsProvider).value;
    if (settings == null || settings.trainingDays.isEmpty) {
      return const SizedBox.shrink();
    }
    final weekStart = weekStartOf(ref.watch(freyaTodayProvider));
    final report = ref.watch(weekReportProvider(weekStart)).value;
    if (report == null || report.expected == 0) {
      return const SizedBox.shrink();
    }
    final l = reminderLangOf(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final done = math.min(report.trained, report.expected);
    final progress = done / report.expected;
    final complete = done >= report.expected;
    final bigText = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
    final ringSize = 96 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.25);

    final ring = SizedBox.square(
      dimension: ringSize,
      child: CustomPaint(
        painter: _WeekRingPainter(
          progress: progress,
          color: complete ? c.success : c.accentBright,
          track: c.separator.withValues(alpha: 0.8),
          glow: FreyaGlow.enabled(context) ? (complete ? c.success : c.glow) : null,
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                '$done/${report.expected}',
                style: freyaNumberStyle(26, color: c.label),
              ),
            ),
          ),
        ),
      ),
    );

    final labels = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          weekTitle(l).toUpperCase(),
          style: text.bodySmall!.copyWith(
            color: c.secondaryLabel,
            letterSpacing: 0.6,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(weekHeadline(l, done, report.expected), style: text.titleMedium),
      ],
    );

    final days = Row(
      children: [
        for (final d in report.days) ...[
          Expanded(
            child: _Day(day: d, l: l),
          ),
        ],
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Semantics(
        button: true,
        label: '${weekTitle(l)}: ${weekHeadline(l, done, report.expected)}',
        excludeSemantics: true,
        child: FreyaChamferCard(
          key: const ValueKey('freya-week-hero'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          onTap: () => unawaited(
            Navigator.of(context).push(FreyaWeeklySummaryScreen.route(weekStart: weekStart)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (bigText)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [ring, const SizedBox(height: 12), labels],
                )
              else
                Row(
                  children: [
                    ring,
                    const SizedBox(width: 16),
                    Expanded(child: labels),
                    Icon(Icons.chevron_right_rounded, color: c.secondaryLabel),
                  ],
                ),
              const SizedBox(height: 14),
              days,
            ],
          ),
        ),
      ),
    );
  }
}

/// One weekday: its letter over a rune diamond (filled = trained, crimson outline = today, grey = planned/missed).
class _Day extends StatelessWidget {
  const _Day({required this.day, required this.l});

  final DayReport day;
  final ReminderLang l;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final trained = day.status == DayStatus.trained || day.status == DayStatus.extra;
    final today = day.status == DayStatus.today;
    final Color? fill = trained ? c.success : null;
    final Color border = trained
        ? c.success
        : today
        ? c.accentBright
        : day.expected
        ? c.secondaryLabel
        : c.separator;
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            weekdayShort(l, day.day.weekday),
            style: Theme.of(context).textTheme.labelMedium!.copyWith(
              color: today ? c.label : c.secondaryLabel,
              fontWeight: today ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Transform.rotate(
          angle: math.pi / 4,
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: const BorderRadius.all(Radius.circular(2)),
              border: Border.all(color: border, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

class _WeekRingPainter extends CustomPainter {
  _WeekRingPainter({
    required this.progress,
    required this.color,
    required this.track,
    required this.glow,
  });

  final double progress;
  final Color color;
  final Color track;
  final Color? glow;

  static const _stroke = 9.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(_stroke / 2 + 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, base..color = track);
    if (progress <= 0) {
      return;
    }
    const start = -math.pi / 2;
    final sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
    final g = glow;
    if (g != null) {
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke + 4
          ..strokeCap = StrokeCap.round
          ..color = g.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
      );
    }
    canvas.drawArc(rect, start, sweep, false, base..color = color);
  }

  @override
  bool shouldRepaint(_WeekRingPainter old) =>
      old.progress != progress || old.color != color || old.track != track || old.glow != glow;
}
