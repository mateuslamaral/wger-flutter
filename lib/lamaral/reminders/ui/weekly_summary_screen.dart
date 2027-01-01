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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/routines/freya_week_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/training_days_screen.dart';

/// How many weeks back the summary goes.
const kFreyaWeekHistory = 12;

/// The week a summary opens on: the current one, except on Monday → the week that just ended.
DateTime defaultSummaryWeek(DateTime today) {
  final ws = weekStartOf(today);
  return dateOnly(today).weekday == DateTime.monday ? addDays(ws, -7) : ws;
}

DateFormat _md(BuildContext context) {
  final tag = Localizations.maybeLocaleOf(context)?.toString();
  try {
    return DateFormat.MMMd(tag);
  } catch (_) {
    return DateFormat.MMMd();
  }
}

/// "Resumo da semana" (router kind `week`, R8 tap, banner): computed on open, live while sessions sync in.
class FreyaWeeklySummaryScreen extends ConsumerStatefulWidget {
  const FreyaWeeklySummaryScreen({this.initialWeekStart, this.adjust, super.key});

  final DateTime? initialWeekStart;

  /// Changes the week shown, so that it says the same as the card it was opened from.
  final WeekReport Function(WidgetRef ref, WeekReport report)? adjust;

  static Route<void> route({
    DateTime? weekStart,
    WeekReport Function(WidgetRef ref, WeekReport report)? adjust,
  }) => MaterialPageRoute<void>(
    builder: (_) => FreyaWeeklySummaryScreen(initialWeekStart: weekStart, adjust: adjust),
  );

  @override
  ConsumerState<FreyaWeeklySummaryScreen> createState() => _FreyaWeeklySummaryScreenState();
}

class _FreyaWeeklySummaryScreenState extends ConsumerState<FreyaWeeklySummaryScreen> {
  DateTime? _weekStart;

  @override
  Widget build(BuildContext context) {
    final l = reminderLangOf(context);
    final theme = Theme.of(context);
    final today = ref.watch(freyaTodayProvider);
    final current = weekStartOf(today);
    final ws = _weekStart ??= weekStartOf(widget.initialWeekStart ?? defaultSummaryWeek(today));
    final oldest = addDays(current, -7 * kFreyaWeekHistory);
    final report = ref.watch(weekReportProvider(ws));
    final synced = ref.watch(freyaFirstSyncProvider);
    final earlier = ws.isAfter(oldest)
        ? () => setState(() => _weekStart = addDays(ws, -7))
        : null;
    final later = ws.isBefore(current) ? () => setState(() => _weekStart = addDays(ws, 7)) : null;
    // Freya's theme is on only with her look (gym_ui)
    if (theme.extension<FreyaColors>() != null) {
      return FreyaWeekPage(
        weekStart: ws,
        report: report.whenData((value) => (widget.adjust ?? freyaWeekNow)(ref, value)),
        onPrevious: earlier,
        onNext: later,
      );
    }
    final md = _md(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(weekTitle(l)),
        actions: [
          IconButton(
            key: const ValueKey('freya-week-prev'),
            tooltip: weekPrev(l),
            icon: const Icon(Icons.chevron_left),
            onPressed: earlier,
          ),
          IconButton(
            key: const ValueKey('freya-week-next'),
            tooltip: weekNext(l),
            icon: const Icon(Icons.chevron_right),
            onPressed: later,
          ),
        ],
      ),
      body: switch (report) {
        AsyncData(:final value) => _WeekBody(
          report: widget.adjust?.call(ref, value) ?? value,
          lang: l,
          synced: synced,
          md: md,
          theme: theme,
        ),
        AsyncError() => Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              weekLoadError(l),
              key: const ValueKey('freya-week-error'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _WeekBody extends ConsumerWidget {
  const _WeekBody({
    required this.report,
    required this.lang,
    required this.synced,
    required this.md,
    required this.theme,
  });

  final WeekReport report;
  final ReminderLang lang;
  final bool synced;
  final DateFormat md;
  final ThemeData theme;

  bool _waiting(DayReport d) => d.status == DayStatus.missed && !synced;

  String _status(DayReport d) {
    if (_waiting(d)) {
      return weekStatus(lang, DayStatus.none);
    }
    if (d.status == DayStatus.extra && !report.missedLogicOn) {
      return weekStatusWorkout(lang);
    }
    if (d.status == DayStatus.trained) {
      return '${weekStatus(lang, DayStatus.trained)} ✓';
    }
    return weekStatus(lang, d.status);
  }

  String _semantics(DayReport d) {
    if (_waiting(d)) {
      return weekWaitingSyncShort(lang);
    }
    if (d.status == DayStatus.extra && !report.missedLogicOn) {
      return weekStatusWorkout(lang);
    }
    return weekStatusSemantics(lang, d.status);
  }

  Routine? _programOfWeek(List<Routine> routines) {
    for (final d in report.days.reversed) {
      final r = activeRoutineOn(routines, d.day);
      if (r != null) {
        return r;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = lang;
    final program = report.anyProgram
        ? _programOfWeek(ref.watch(routinesRiverpodProvider).value?.routines ?? const [])
        : null;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            '${md.format(report.weekStart)} – ${md.format(addDays(report.weekStart, 6))}',
            style: theme.textTheme.titleMedium,
          ),
        ),
        Card(
          margin: const EdgeInsets.all(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  report.missedLogicOn
                      ? weekHeadline(l, report.trained, report.expected)
                      : weekHeadlineNoDays(l, report.sessions),
                  key: const ValueKey('freya-week-headline'),
                  style: theme.textTheme.titleLarge,
                ),
                if (!synced) Text(weekWaitingSync(l), style: theme.textTheme.bodySmall),
                if (!report.trainingDaysSet) ...[
                  const SizedBox(height: 8),
                  Text(weekSetDaysHint(l)),
                  const SizedBox(height: 8),
                  FilledButton.tonal(
                    key: const ValueKey('freya-week-set-days'),
                    onPressed: () =>
                        unawaited(Navigator.of(context).push(FreyaTrainingDaysScreen.route())),
                    child: Text(weekSetDays(l)),
                  ),
                ],
              ],
            ),
          ),
        ),
        for (final d in report.days)
          ListTile(
            key: ValueKey('freya-week-day-${d.day.weekday}'),
            leading: Text(weekdayShort(l, d.day.weekday)),
            title: Text(md.format(d.day)),
            trailing: Semantics(
              label: _semantics(d),
              child: ExcludeSemantics(child: Chip(label: Text(_status(d)))),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: program?.id == null
              ? Text(weekNoProgram(l))
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => unawaited(
                      Navigator.of(
                        context,
                      ).pushNamed(RoutineScreen.routeName, arguments: program!.id),
                    ),
                    child: Text(weekOpenProgram(l)),
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(remindersNotMedical(l), style: theme.textTheme.bodySmall),
        ),
      ],
    );
  }
}
