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
// The weekly summary: how many of the planned workouts are done, and each day with the same signs as the Dashboard.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/training_days_screen.dart';

class FreyaWeekPage extends ConsumerWidget {
  const FreyaWeekPage({
    super.key,
    required this.weekStart,
    required this.report,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime weekStart;
  final AsyncValue<WeekReport> report;

  /// Null at either end of what the summary goes back to.
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final end = addDays(weekStart, 6);
    final loaded = report.value;
    return FreyaPage(
      title: t.weekSummary,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              FreyaBarButton(
                icon: Icons.chevron_left_rounded,
                label: weekPrev(t.reminders),
                onPressed: onPrevious,
              ),
              Expanded(
                child: Text(
                  '${freyaShortDate(context, weekStart)} – ${freyaShortDate(context, end)}',
                  semanticsLabel: t.fromTo(
                    freyaSpokenDate(context, weekStart),
                    freyaSpokenDate(context, end),
                  ),
                  textAlign: TextAlign.center,
                  style: text.titleMedium,
                ),
              ),
              FreyaBarButton(
                icon: Icons.chevron_right_rounded,
                label: weekNext(t.reminders),
                onPressed: onNext,
              ),
            ],
          ),
        ),
        if (loaded != null)
          ..._week(context, ref, loaded)
        else if (report.hasError)
          FreyaNoteCard(
            sign: Icons.fitness_center_rounded,
            title: t.notLoaded,
            titleLabel: t.notLoadedNamed(t.week),
            button: t.tryAgain,
            icon: Icons.refresh_rounded,
            iconOnly: true,
            onPressed: () => ref
              ..invalidate(reminderSettingsProvider)
              ..invalidate(routinesRiverpodProvider)
              ..invalidate(workoutSessionProvider),
          )
        else
          FreyaLoadingCard(title: t.week, heights: const [40, 200]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            remindersNotMedical(t.reminders),
            style: text.bodySmall!.copyWith(color: c.secondaryLabel),
          ),
        ),
      ],
    );
  }

  List<Widget> _week(BuildContext context, WidgetRef ref, WeekReport report) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final today = ref.watch(freyaTodayProvider);
    final synced = ref.watch(freyaFirstSyncProvider);
    final routines = ref.watch(routinesRiverpodProvider).value?.routines ?? const [];
    final routine = report.days.reversed
        .map((d) => activeRoutineOn(routines, d.day))
        .nonNulls
        .firstOrNull;
    // No routine that week: nothing was expected
    final planned = report.missedLogicOn && report.expected > 0;
    return [
      FreyaDashCard(
        children: [
          FreyaFact(
            planned ? '${report.trained}/${report.expected}' : '${report.sessions}',
            icon: Icons.fitness_center_rounded,
            size: 30,
            label: planned
                ? t.workoutsDone(report.trained, report.expected)
                : t.workouts(report.sessions),
            style: freyaHeroStyle(context),
            color: c.label,
          ),
          if (planned) ...[
            const SizedBox(height: 12),
            FreyaBar(value: report.trained / report.expected),
          ],
          if (!synced) ...[
            const SizedBox(height: 12),
            FreyaFact(
              weekWaitingSync(t.reminders),
              icon: Icons.cloud_download_outlined,
            ),
          ],
          if (!report.trainingDaysSet) ...[
            const SizedBox(height: 14),
            FreyaSecondaryButton(
              icon: Icons.edit_calendar_rounded,
              label: t.trainingDays,
              spoken: t.setTrainingDays,
              onPressed: () =>
                  unawaited(Navigator.of(context).push(FreyaTrainingDaysScreen.route())),
            ),
          ],
        ],
      ),
      FreyaDashCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: [
          for (final (i, d) in report.days.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.separator),
            _DayRow(
              d.day,
              freyaDayStatus(report, d, synced: synced),
              isToday: d.day == today,
              waiting: !synced && d.status == DayStatus.missed,
            ),
          ],
        ],
      ),
      if (routine?.id case final id?)
        FreyaDashCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          children: [
            FreyaLinkRow(
              icon: Icons.list_alt_rounded,
              title: routine!.name,
              titleLabel: '${t.viewRoutine}, ${routine.name}',
              onTap: () => unawaited(
                Navigator.of(context).pushNamed(RoutineScreen.routeName, arguments: id),
              ),
            ),
          ],
        )
      else
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            t.noRoutineInWeek,
            style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
          ),
        ),
    ];
  }
}

class _DayRow extends StatelessWidget {
  const _DayRow(this.day, this.status, {required this.isToday, required this.waiting});

  final DateTime day;
  final DayStatus status;
  final bool isToday;

  /// Planned and not seen here: its workout may still be on its way.
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final word = switch (status) {
      DayStatus.trained => t.doneMark,
      DayStatus.extra => FreyaTexts.extraMark,
      DayStatus.missed => t.missedMark,
      DayStatus.today => freyaCapital(t.today),
      DayStatus.planned => t.plannedMark,
      DayStatus.none => isToday ? freyaCapital(t.today) : '',
    };
    return Semantics(
      container: true,
      label: [
        DateFormat(t.spokenDayPattern, formatLocale(context).toString()).format(day),
        if (isToday && status != DayStatus.today) t.today,
        if (status == DayStatus.extra)
          t.extraWorkout
        else if (waiting)
          weekWaitingSyncShort(t.reminders)
        else
          weekStatusSemantics(t.reminders, status).toLowerCase(),
      ].join(', '),
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  children: [
                    Text(
                      freyaLongDate(context, day),
                      style: text.bodyLarge!.copyWith(
                        fontWeight: isToday ? FontWeight.w700 : null,
                      ),
                    ),
                    if (word.isNotEmpty)
                      Text(word, style: text.bodyLarge!.copyWith(color: c.secondaryLabel)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(width: 32, child: Center(child: FreyaDayMark(status))),
          ],
        ),
      ),
    );
  }
}
