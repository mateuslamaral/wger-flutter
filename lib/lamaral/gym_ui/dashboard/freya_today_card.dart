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

// The Dashboard's first two cards, in place of upstream's routines card: today's workout with the one button, and the
// week (the reminders' own report, with the missed-day notice inside). Plus the list behind "Outro treino".

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/features/routines/widgets/forms/routine.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/training_days_screen.dart';
import 'package:wger/lamaral/reminders/ui/weekly_summary_screen.dart';

import '../freya_begin.dart';
import 'freya_dash_parts.dart';
import 'freya_stored_workout.dart';
import 'freya_today.dart';

void _openGym(BuildContext context, GymModeArguments args) =>
    unawaited(Navigator.of(context).pushNamed(GymModeScreen.routeName, arguments: args));

class FreyaTodayCard extends ConsumerWidget {
  const FreyaTodayCard({super.key, this.at});

  /// When it was built; the page gives a new one every minute, so an open workout doesn't stay open for ever.
  final DateTime? at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routines = ref.watch(routinesRiverpodProvider);
    final online = ref.watch(networkStatusProvider);
    final today = ref.watch(freyaTodayProvider);
    final all = routines.value?.routines ?? const <Routine>[];
    final routine = freyaRoutineOf(all, today);
    // Loads the plan's days once, as upstream's card does: gated on isHydrated, skipped offline.
    final hydration = online && routine?.id != null && !routine!.isHydrated
        ? ref.watch(routineHydrationProvider(routine.id!))
        : null;
    final sessions = ref.watch(workoutSessionProvider);
    final stored = ref.watch(freyaStoredWorkoutProvider);
    final ended = ref.watch(freyaEndedWorkoutsProvider);

    Widget failed(VoidCallback retry) => FreyaNoteCard(
      sign: Icons.fitness_center_rounded,
      title: FreyaTexts.of(context).notLoaded,
      titleLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).todaysWorkout),
      button: FreyaTexts.of(context).tryAgain,
      icon: Icons.refresh_rounded,
      iconOnly: true,
      onPressed: retry,
    );
    if (routines.hasError && !routines.hasValue) {
      return failed(() => ref.invalidate(routinesRiverpodProvider));
    }
    if (!routines.hasValue) {
      return FreyaLoadingCard(title: FreyaTexts.of(context).todaysWorkout);
    }
    if (routine == null) {
      final i18n = AppLocalizations.of(context);
      return FreyaNoteCard(
        hero: true,
        title: FreyaTexts.of(context).noRoutine,
        button: FreyaTexts.of(context).routine,
        buttonLabel: i18n.newRoutine,
        icon: Icons.add_rounded,
        primary: true,
        onPressed: () => Navigator.pushNamed(
          context,
          FormScreen.routeName,
          arguments: FormScreenArguments(
            i18n.newRoutine,
            hasListView: true,
            RoutineForm(Routine.empty()),
          ),
        ),
      );
    }
    if (!routine.isHydrated) {
      if (!online) {
        return FreyaNoteCard(
          sign: Icons.cloud_off_rounded,
          title: routine.name,
          text: FreyaTexts.of(context).notDownloaded,
          button: FreyaTexts.of(context).tryAgain,
          icon: Icons.refresh_rounded,
          iconOnly: true,
          onPressed: () => unawaited(ref.read(networkStatusProvider.notifier).check()),
        );
      }
      return hydration?.hasError ?? false
          ? failed(() => ref.invalidate(routineHydrationProvider(routine.id!)))
          : FreyaLoadingCard(title: FreyaTexts.of(context).todaysWorkout);
    }
    // Without the sessions it can't tell whether today is done.
    if (sessions.hasError && !sessions.hasValue) {
      return failed(() => ref.invalidate(workoutSessionProvider));
    }
    // Once gym mode was opened its state says more than what is stored.
    final gym = ref.watch(gymStateProvider);
    if (!sessions.hasValue || (stored.isLoading && !gym.isInitialized) || ended.isLoading) {
      return FreyaLoadingCard(title: FreyaTexts.of(context).todaysWorkout);
    }

    return switch (freyaTodayOf(
      routine: routine,
      routines: all,
      stored: gym.isInitialized ? null : stored.value,
      ended: ended.value ?? const {},
      sessions: sessions.value!,
      gym: gym,
      now: at ?? clock.now(),
      today: today,
      zone: ref.watch(ownerTimeZoneProvider),
    )) {
      final FreyaTodayPlanned t => _Planned(routine, t),
      final FreyaTodayOpen t => _Open(t),
      final FreyaTodayDone t => _Done(routine, t, today),
      final FreyaTodayRest t => _Rest(routine, t, today),
    };
  }
}

/// The workout's name, large.
class _Hero extends StatelessWidget {
  const _Hero(this.name, {this.label});

  final String name;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Text(
      name,
      semanticsLabel: label,
      style: freyaHeroStyle(context),
      textScaler: freyaTitleScaler(context),
    );
  }
}

String _nextLabel(BuildContext context, DayData next, DateTime today) => FreyaTexts.of(
  context,
).nextWorkout('${next.day!.name}, ${freyaDayFrom(context, next.date, today, spoken: true)}');

TextStyle _quiet(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel);

class _Planned extends StatelessWidget {
  const _Planned(this.routine, this.today);

  final Routine routine;
  final FreyaTodayPlanned today;

  @override
  Widget build(BuildContext context) {
    final day = today.data.day!;
    final size = freyaDaySize(routine, today.data);
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      children: [
        // The name opens the exercise list (gym mode's own start page).
        Semantics(
          container: true,
          button: true,
          child: InkWell(
            key: const ValueKey('freya-today-details'),
            onTap: () =>
                _openGym(context, GymModeArguments(routine.id!, day.id!, today.data.iteration)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Hero(day.nameWithType),
                      const SizedBox(height: 4),
                      FreyaFacts(size.sets, last: today.last),
                    ],
                  ),
                ),
                FreyaIcon(
                  Icons.chevron_right_rounded,
                  color: FreyaColors.of(context).secondaryLabel,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            FreyaIconTile(
              icon: Icons.swap_horiz_rounded,
              label: FreyaTexts.of(context).anotherWorkout,
              onPressed: () =>
                  unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route(except: day.id))),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FreyaPrimaryButton(
                key: const ValueKey('freya-today-begin'),
                icon: Icons.play_arrow_rounded,
                iconOnly: true,
                label: FreyaTexts.of(context).start,
                onPressed: () => _openGym(
                  context,
                  FreyaBeginWorkout(routine.id!, day.id!, today.data.iteration),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

class _Open extends StatelessWidget {
  const _Open(this.today);

  final FreyaTodayOpen today;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final t = FreyaTexts.of(context);
    final total = today.total;
    final sets = FreyaFact(
      total == null ? '${today.done}' : '${today.done}/$total',
      sets: true,
      label: total == null
          ? FreyaTexts.of(context).setsLogged(today.done)
          : FreyaTexts.of(context).setsDone(today.done, total),
      style: Theme.of(context).textTheme.titleMedium,
    );
    final start = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(today.start.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final since = FreyaFact(
      start,
      icon: Icons.schedule_rounded,
      label: t.since(start),
      style: _quiet(context),
    );
    return FreyaDashCard(
      children: [
        _Hero(
          today.name ?? t.workout,
          label: t.openWorkout(today.name ?? t.workout),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [sets, since],
        ),
        if (total != null) ...[
          const SizedBox(height: 8),
          FreyaBar(value: today.done / total, color: c.success),
        ],
        const SizedBox(height: 14),
        if (today.open case final open?)
          FreyaPrimaryButton(
            key: const ValueKey('freya-today-continue'),
            icon: Icons.play_arrow_rounded,
            // Begun elsewhere, gym mode has none of its sets: it opens the list and restarts nothing.
            iconOnly: today.resumes,
            label: today.resumes ? FreyaTexts.of(context).resume : FreyaTexts.of(context).open,
            onPressed: () => _openGym(
              context,
              today.resumes
                  ? FreyaContinueWorkout(open.routineId, open.dayId, open.iteration)
                  : GymModeArguments(open.routineId, open.dayId, open.iteration),
            ),
          )
        else
          FreyaSecondaryButton(
            icon: Icons.swap_horiz_rounded,
            iconOnly: true,
            label: FreyaTexts.of(context).chooseWorkout,
            onPressed: () => unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route())),
          ),
      ],
    );
  }
}

class _Done extends StatelessWidget {
  const _Done(this.routine, this.today, this.date);

  final Routine routine;
  final FreyaTodayDone today;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final t = FreyaTexts.of(context);
    final next = today.next;
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      children: [
        Row(
          children: [
            ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.card,
                  border: Border.all(color: c.success, width: 4),
                  boxShadow: freyaGlowShadows(context, color: c.success, strength: 0.5),
                ),
                child: SizedBox.square(
                  dimension: 60,
                  child: FreyaIcon(Icons.check_rounded, color: c.success, size: 32),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Hero(
                      today.name ?? t.workout,
                      label: t.doneToday(today.name ?? t.workout),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 18,
                      children: [
                        if (today.sets > 0)
                          FreyaFact('${today.sets}', sets: true, label: t.sets(today.sets)),
                        if (today.duration != null)
                          FreyaFact(
                            freyaDurationText(today.duration!),
                            icon: Icons.schedule_rounded,
                            label: t.spokenDuration(today.duration!),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Divider(height: 1, thickness: 1, color: c.separator),
        FreyaLinkRow(
          icon: next == null ? Icons.swap_horiz_rounded : Icons.arrow_forward_rounded,
          titleLabel: next == null ? t.anotherWorkout : _nextLabel(context, next, date),
          title: next == null
              ? ''
              : '${next.day!.name} · ${freyaDayFrom(context, next.date, date)}',
          style: Theme.of(context).textTheme.bodyLarge,
          onTap: () => unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route())),
        ),
      ],
    );
  }
}

class _Rest extends StatelessWidget {
  const _Rest(this.routine, this.today, this.date);

  final Routine routine;
  final FreyaTodayRest today;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final next = today.next;
    return FreyaDashCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      children: [
        Row(
          children: [
            if (today.planned) ...[
              FreyaIcon(
                Icons.bedtime_outlined,
                size: 30,
                color: FreyaColors.of(context).secondaryLabel,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: _Hero(
                today.planned ? t.restDay : t.noWorkout,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FreyaLinkRow(
          icon: next == null ? Icons.swap_horiz_rounded : Icons.arrow_forward_rounded,
          titleLabel: next == null ? t.chooseWorkout : _nextLabel(context, next, date),
          title: next == null
              ? ''
              : '${next.day!.name} · ${freyaDayFrom(context, next.date, date)}',
          style: Theme.of(context).textTheme.bodyLarge,
          onTap: () => unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route())),
        ),
      ],
    );
  }
}

/// A flat bar, [value] of 1 filled. The numbers beside it say the same, so VoiceOver skips it.
class FreyaBar extends StatelessWidget {
  const FreyaBar({super.key, required this.value, this.color});

  final double value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(4)),
        child: LinearProgressIndicator(
          minHeight: 8,
          value: value.isFinite ? value.clamp(0, 1).toDouble() : 0,
          color: color ?? c.accentBright,
          backgroundColor: c.fill,
        ),
      ),
    );
  }
}

/// The reminders' week counts every session. One still open isn't a day trained yet: for the card and the summary
/// behind it.
WeekReport freyaWeekNow(WidgetRef ref, WeekReport report, [DateTime? at]) {
  final today = ref.watch(freyaTodayProvider);
  final zone = ref.watch(ownerTimeZoneProvider);
  final ended = ref.watch(freyaEndedWorkoutsProvider).value ?? const {};
  final sessions = ref.watch(workoutSessionProvider).value ?? const [];
  final now = at ?? clock.now();
  final running = sessions
      .where((s) => dateOnly(s.localDayIn(zone)) == today && freyaIsOpen(s, now, ended))
      .length;
  DayReport day(DayReport d) {
    if (d.day != today || running == 0) {
      return d;
    }
    final done = d.sessions - running;
    return DayReport(
      day: d.day,
      status: done > 0 ? d.status : (d.expected ? DayStatus.today : DayStatus.none),
      expected: d.expected,
      sessions: done,
    );
  }

  return WeekReport(
    weekStart: report.weekStart,
    days: [for (final d in report.days) day(d)],
    missedLogicOn: report.missedLogicOn,
    anyProgram: report.anyProgram,
    expected: report.expected,
    trainingDaysSet: report.trainingDaysSet,
  );
}

/// What the week shows for [d].
DayStatus freyaDayStatus(WeekReport report, DayReport d, {required bool synced}) =>
    switch (d.status) {
      // Before this open's first sync a workout may only be missing here.
      DayStatus.missed when !synced => DayStatus.none,
      DayStatus.extra when !report.missedLogicOn => DayStatus.trained,
      final s => s,
    };

/// This week, a mark per day. The training days come from the reminders' settings; without them it only counts.
class FreyaWeekCard extends ConsumerWidget {
  const FreyaWeekCard({super.key, this.at});

  /// When it was built; the page gives a new one every minute, so an open workout doesn't stay open for ever.
  final DateTime? at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = ref.watch(freyaTodayProvider);
    final weekStart = weekStartOf(today);
    final week = ref.watch(weekReportProvider(weekStart));
    final loaded = week.value;
    if (loaded == null) {
      return week.hasError
          ? FreyaNoteCard(
              sign: Icons.fitness_center_rounded,
              title: FreyaTexts.of(context).notLoaded,
              titleLabel: FreyaTexts.of(context).notLoadedNamed(FreyaTexts.of(context).week),
              button: FreyaTexts.of(context).tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: () => ref
                ..invalidate(reminderSettingsProvider)
                ..invalidate(routinesRiverpodProvider)
                ..invalidate(workoutSessionProvider),
            )
          : FreyaLoadingCard(title: FreyaTexts.of(context).week, heights: const [40]);
    }
    final report = freyaWeekNow(ref, loaded, at);
    final reminders = ref.watch(remindersFeatureOnProvider);
    final synced = ref.watch(freyaFirstSyncProvider);
    final c = FreyaColors.of(context);
    final setDays = reminders && !report.trainingDaysSet;
    // No routine this week: nothing was expected
    final planned = report.missedLogicOn && report.expected > 0;

    return FreyaDashCard(
      padding: EdgeInsets.fromLTRB(16, 6, 16, setDays ? 6 : 16),
      children: [
        FreyaLinkRow(
          key: const ValueKey('freya-week-open'),
          header: true,
          icon: Icons.fitness_center_rounded,
          title: planned ? '${report.trained}/${report.expected}' : '${report.sessions}',
          titleLabel: planned
              ? FreyaTexts.of(context).ofThisWeek(report.trained, report.expected)
              : FreyaTexts.of(context).thisWeek(report.sessions),
          onTap: () => unawaited(
            Navigator.of(
              context,
            ).push(FreyaWeeklySummaryScreen.route(weekStart: weekStart, adjust: freyaWeekNow)),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final d in report.days)
              Expanded(
                child: _WeekDay(
                  day: d,
                  isToday: d.day == today,
                  status: freyaDayStatus(report, d, synced: synced),
                ),
              ),
          ],
        ),
        if (setDays) ...[
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: c.separator),
          FreyaLinkRow(
            icon: Icons.edit_calendar_rounded,
            titleLabel: FreyaTexts.of(context).setTrainingDays,
            title: FreyaTexts.of(context).trainingDays,
            style: Theme.of(context).textTheme.bodyLarge,
            onTap: () => unawaited(Navigator.of(context).push(FreyaTrainingDaysScreen.route())),
          ),
        ],
      ],
    );
  }
}

/// A day of the week's sign: done, extra, missed, today (still to do), planned, nothing.
class FreyaDayMark extends StatelessWidget {
  const FreyaDayMark(this.status, {super.key});

  final DayStatus status;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final side = freyaIconSize(context, 13, max: 1.5);
    Widget diamond({required bool filled}) => Transform.rotate(
      angle: 0.7854,
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: filled ? c.accentBright : null,
          border: Border.all(color: filled ? c.accentBright : c.secondaryLabel, width: 1.5),
        ),
      ),
    );
    return switch (status) {
      DayStatus.trained => FreyaIcon(
        max: 1.3,
        Icons.check_rounded,
        color: c.success,
        size: 24,
      ),
      DayStatus.extra => FreyaIcon(
        max: 1.3,
        Icons.add_rounded,
        color: c.success,
        size: 24,
      ),
      DayStatus.missed => FreyaIcon(
        max: 1.3,
        Icons.close_rounded,
        color: c.secondaryLabel,
        size: 20,
      ),
      DayStatus.today => diamond(filled: true),
      DayStatus.planned => diamond(filled: false),
      DayStatus.none => Container(
        width: 5,
        height: 5,
        decoration: BoxDecoration(color: c.secondaryLabel, shape: BoxShape.circle),
      ),
    };
  }
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({required this.day, required this.isToday, required this.status});

  final DayReport day;
  final bool isToday;
  final DayStatus status;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final long = weekdayLong(t.reminders, day.day.weekday);
    return Semantics(
      container: true,
      label: [
        long,
        if (isToday && status != DayStatus.today) t.today,
        if (status == DayStatus.extra)
          t.extraWorkout
        else
          weekStatusSemantics(t.reminders, status).toLowerCase(),
      ].join(', '),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Center(
              child: FreyaDayMark(status),
            ),
          ),
          Container(
            padding: const EdgeInsets.only(bottom: 2),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: isToday ? c.accentBright : Colors.transparent, width: 2),
              ),
            ),
            child: Text(
              DateFormat('EEEEE', formatLocale(context).toString()).format(day.day),
              maxLines: 1,
              style: Theme.of(context).textTheme.bodySmall!.copyWith(
                fontSize: 13,
                color: isToday ? c.label : c.secondaryLabel,
                fontWeight: isToday ? FontWeight.w700 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The routine's workouts: a tap on one shows its exercises, the play button begins it.
class FreyaWorkoutsScreen extends ConsumerWidget {
  const FreyaWorkoutsScreen({super.key, this.except});

  /// The day already on offer on the Dashboard.
  final int? except;

  static Route<void> route({int? except}) =>
      MaterialPageRoute<void>(builder: (_) => FreyaWorkoutsScreen(except: except));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final today = ref.watch(freyaTodayProvider);
    final routine = freyaRoutineOf(
      ref.watch(routinesRiverpodProvider).value?.routines ?? const [],
      today,
    );
    final days = <DayData>[
      ...?routine?.dayDataCurrentIterationFiltered.where(
        (d) => isTrainingDay(d) && d.day!.id != except,
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          routine?.name ?? '',
                          style: freyaHeroStyle(context),
                          textScaler: freyaTitleScaler(context),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (routine != null) ...[
                  FreyaSquareButton(
                    icon: Icons.list_alt_rounded,
                    tooltip: FreyaTexts.of(context).viewRoutine,
                    onPressed: () => unawaited(
                      Navigator.of(
                        context,
                      ).pushNamed(RoutineScreen.routeName, arguments: routine.id),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                FreyaSquareButton(
                  icon: Icons.close_rounded,
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (days.isEmpty)
              FreyaNoteCard(
                title: FreyaTexts.of(context).noOtherWorkout,
              )
            else
              FreyaDashCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                children: [
                  for (final (i, d) in days.indexed) ...[
                    if (i > 0) Divider(height: 1, thickness: 1, color: c.separator),
                    _workout(context, text, routine!, d, today),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _workout(
    BuildContext context,
    TextTheme text,
    Routine routine,
    DayData d,
    DateTime today,
  ) {
    final size = freyaDaySize(routine, d);
    final day = d.day!;
    // In place of this list: closing gym mode leads back to the Dashboard.
    void open(GymModeArguments args) => unawaited(
      Navigator.of(context).pushReplacementNamed(GymModeScreen.routeName, arguments: args),
    );
    return Row(
      children: [
        Expanded(
          child: Semantics(
            container: true,
            button: true,
            child: InkWell(
              onTap: () => open(GymModeArguments(routine.id!, day.id!, d.iteration)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(day.nameWithType, style: text.titleMedium),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 18,
                      children: [
                        FreyaFact(
                          '${size.sets}',
                          sets: true,
                          label: FreyaTexts.of(context).sets(size.sets),
                        ),
                        if (!dateOnly(d.date).isBefore(today))
                          Text(
                            freyaDayFrom(context, d.date, today),
                            semanticsLabel: freyaDayFrom(context, d.date, today, spoken: true),
                            style: _quiet(context),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        FreyaSquareButton(
          icon: Icons.play_arrow_rounded,
          tooltip: FreyaTexts.of(context).startNamed(day.name),
          onPressed: () => open(FreyaBeginWorkout(routine.id!, day.id!, d.iteration)),
        ),
      ],
    );
  }
}
