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
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/training_days_screen.dart';
import 'package:wger/lamaral/reminders/ui/weekly_summary_screen.dart';

import '../freya_begin.dart';
import '../freya_gym.dart';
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
      title: 'Treino de hoje',
      text: 'Não foi possível carregar.',
      button: 'Tentar de novo',
      onPressed: retry,
    );
    if (routines.hasError && !routines.hasValue) {
      return failed(() => ref.invalidate(routinesRiverpodProvider));
    }
    if (!routines.hasValue) {
      return const FreyaLoadingCard(title: 'Treino de hoje');
    }
    if (routine == null) {
      final i18n = AppLocalizations.of(context);
      return FreyaNoteCard(
        caption: 'Hoje',
        title: 'Nenhuma rotina ativa',
        text: 'Crie uma rotina para ver aqui o treino de cada dia.',
        button: 'Nova rotina',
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
          caption: 'Sua rotina',
          title: routine.name,
          text: 'Sem internet. O treino de hoje ainda não foi baixado para o iPhone.',
          button: 'Tentar de novo',
          onPressed: () => unawaited(ref.read(networkStatusProvider.notifier).check()),
        );
      }
      return hydration?.hasError ?? false
          ? failed(() => ref.invalidate(routineHydrationProvider(routine.id!)))
          : const FreyaLoadingCard(title: 'Treino de hoje');
    }
    // Without the sessions it can't tell whether today is done.
    if (sessions.hasError && !sessions.hasValue) {
      return failed(() => ref.invalidate(workoutSessionProvider));
    }
    // Once gym mode was opened its state says more than what is stored.
    final gym = ref.watch(gymStateProvider);
    if (!sessions.hasValue || (stored.isLoading && !gym.isInitialized) || ended.isLoading) {
      return const FreyaLoadingCard(title: 'Treino de hoje');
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

/// "Treino de hoje" above, the workout's name large.
class _Hero extends StatelessWidget {
  const _Hero(this.caption, this.name, {this.label});

  final String? caption;
  final String name;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (caption != null)
          Text(
            caption!,
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
          ),
        Text(
          name,
          semanticsLabel: label,
          style: freyaHeroStyle(context),
          textScaler: freyaTitleScaler(context),
        ),
      ],
    );
  }
}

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
                      _Hero(null, day.nameWithType),
                      const SizedBox(height: 4),
                      FreyaFacts([
                        freyaCount(size.sets, 'série', 'séries'),
                      ], last: today.last),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: FreyaColors.of(context).secondaryLabel,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FreyaPrimaryButton(
          key: const ValueKey('freya-today-begin'),
          icon: Icons.play_arrow_rounded,
          label: 'Começar',
          onPressed: () =>
              _openGym(context, FreyaBeginWorkout(routine.id!, day.id!, today.data.iteration)),
        ),
        const SizedBox(height: 6),
        FreyaLinkRow(
          title: 'Outro treino',
          style: Theme.of(context).textTheme.bodyLarge,
          onTap: () =>
              unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route(except: day.id))),
        ),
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
    final total = today.total;
    final sets = Text(
      total == null
          ? freyaCount(today.done, 'série registrada', 'séries registradas')
          : '${today.done}/${freyaCount(total, 'série', 'séries')}',
      semanticsLabel: total == null
          ? null
          : '${today.done} de ${freyaCount(total, 'série', 'séries')}',
      style: Theme.of(context).textTheme.titleMedium,
    );
    final since = Text(
      'desde ${DateFormat.Hm(formatLocale(context).toString()).format(today.start.toLocal())}',
      style: _quiet(context),
    );
    return FreyaDashCard(
      children: [
        _Hero('Treino aberto', today.name ?? 'Treino'),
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
            label: today.resumes ? 'Continuar' : 'Abrir',
            onPressed: () => _openGym(
              context,
              today.resumes
                  ? FreyaContinueWorkout(open.routineId, open.dayId, open.iteration)
                  : GymModeArguments(open.routineId, open.dayId, open.iteration),
            ),
          )
        else
          FreyaSecondaryButton(
            label: 'Escolher treino',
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
                  child: Icon(Icons.check_rounded, color: c.success, size: 32),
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
                      null,
                      today.name ?? 'Treino',
                      label: 'Treino de hoje feito: ${today.name ?? 'Treino'}',
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (today.sets > 0) freyaCount(today.sets, 'série', 'séries'),
                        if (today.duration != null) freyaDurationText(today.duration!),
                      ].join(' · '),
                      style: _quiet(context),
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
          title: next == null
              ? 'Outro treino'
              : 'Próximo: ${next.day!.name} · ${freyaDayFrom(context, next.date, date)}',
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
    final next = today.next;
    return FreyaNoteCard(
      hero: true,
      title: today.planned ? 'Dia de descanso' : 'Nenhum treino marcado',
      text: next == null
          ? 'A rotina não tem mais treinos marcados.'
          : 'Próximo: ${next.day!.name} · ${freyaDayFrom(context, next.date, date)}',
      button: 'Escolher treino',
      onPressed: () => unawaited(Navigator.of(context).push(FreyaWorkoutsScreen.route())),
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

/// This week, a mark per day. The training days come from the reminders' settings; without them it only counts.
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
              title: 'Semana',
              text: 'Não foi possível carregar.',
              button: 'Tentar de novo',
              onPressed: () => ref
                ..invalidate(reminderSettingsProvider)
                ..invalidate(routinesRiverpodProvider)
                ..invalidate(workoutSessionProvider),
            )
          : const FreyaLoadingCard(title: 'Semana', heights: [40]);
    }
    final report = freyaWeekNow(ref, loaded, at);
    final reminders = ref.watch(remindersFeatureOnProvider);
    final synced = ref.watch(freyaFirstSyncProvider);
    final missed = ref.watch(missedBannerProvider);
    final c = FreyaColors.of(context);
    final setDays = reminders && !report.trainingDaysSet;
    final sub = _quiet(context);

    return FreyaDashCard(
      padding: EdgeInsets.fromLTRB(16, 6, 16, setDays ? 6 : 16),
      children: [
        FreyaLinkRow(
          key: const ValueKey('freya-week-open'),
          header: true,
          title: report.missedLogicOn
              ? '${report.trained}/${freyaCount(report.expected, 'treino', 'treinos')}'
              : freyaCount(report.sessions, 'treino', 'treinos'),
          titleLabel: report.missedLogicOn
              ? '${report.trained} de ${freyaCount(report.expected, 'treino', 'treinos')} nesta semana'
              : '${freyaCount(report.sessions, 'treino', 'treinos')} nesta semana',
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
                  // Before this open's first sync a workout may only be missing here.
                  status: switch (d.status) {
                    DayStatus.missed when !synced => DayStatus.none,
                    DayStatus.extra when !report.missedLogicOn => DayStatus.trained,
                    final s => s,
                  },
                ),
              ),
          ],
        ),
        if (missed != null) ...[
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: c.separator),
          const SizedBox(height: 12),
          Text(bannerMissed(ReminderLang.ptBr, missed.missed), style: sub),
          const SizedBox(height: 10),
          FreyaSecondaryButton(
            key: const ValueKey('freya-week-dismiss'),
            label: bannerDismiss(ReminderLang.ptBr),
            onPressed: () => unawaited(
              ref
                  .read(bannerDismissalProvider.notifier)
                  .dismiss(BannerDismissal(missed.weekStart, missed.missed)),
            ),
          ),
        ],
        if (setDays) ...[
          const SizedBox(height: 12),
          Divider(height: 1, thickness: 1, color: c.separator),
          FreyaLinkRow(
            title: 'Definir dias de treino',
            style: Theme.of(context).textTheme.bodyLarge,
            onTap: () => unawaited(Navigator.of(context).push(FreyaTrainingDaysScreen.route())),
          ),
        ],
      ],
    );
  }
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({required this.day, required this.isToday, required this.status});

  final DayReport day;
  final bool isToday;
  final DayStatus status;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final long = weekdayLong(ReminderLang.ptBr, day.day.weekday);
    final short = weekdayShort(ReminderLang.ptBr, day.day.weekday).replaceAll('.', '');
    Widget diamond({required bool filled}) => Transform.rotate(
      angle: 0.7854,
      child: Container(
        width: 13,
        height: 13,
        decoration: BoxDecoration(
          color: filled ? c.accentBright : null,
          border: Border.all(color: filled ? c.accentBright : c.secondaryLabel, width: 1.5),
        ),
      ),
    );
    return Semantics(
      container: true,
      label: [
        long,
        if (isToday && status != DayStatus.today) 'hoje',
        if (status == DayStatus.extra)
          'treino extra, fora dos dias definidos'
        else
          weekStatusSemantics(ReminderLang.ptBr, status).toLowerCase(),
      ].join(', '),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Center(
              child: switch (status) {
                DayStatus.trained => Icon(Icons.check_rounded, color: c.success, size: 24),
                DayStatus.extra => Icon(Icons.add_rounded, color: c.success, size: 24),
                DayStatus.missed => Icon(Icons.close_rounded, color: c.secondaryLabel, size: 20),
                DayStatus.today => diamond(filled: true),
                DayStatus.planned => diamond(filled: false),
                DayStatus.none => Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(color: c.secondaryLabel, shape: BoxShape.circle),
                ),
              },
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
              freyaCapital(freyaBigText(context) ? short.substring(0, 1) : short),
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
                          except == null ? 'Escolher treino' : 'Outro treino',
                          style: freyaHeroStyle(context),
                          textScaler: freyaTitleScaler(context),
                        ),
                      ),
                      if (routine != null) Text(routine.name, style: _quiet(context)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                FreyaSquareButton(
                  icon: Icons.close_rounded,
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (days.isEmpty)
              const FreyaNoteCard(
                title: 'Nenhum outro treino',
                text: 'A rotina não tem outros treinos.',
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
            if (routine != null)
              FreyaDashCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                children: [
                  FreyaLinkRow(
                    title: 'Ver rotina',
                    style: text.bodyLarge,
                    onTap: () => unawaited(
                      Navigator.of(
                        context,
                      ).pushNamed(RoutineScreen.routeName, arguments: routine.id),
                    ),
                  ),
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
                    Text(
                      [
                        freyaCount(size.sets, 'série', 'séries'),
                        if (!dateOnly(d.date).isBefore(today)) freyaDayFrom(context, d.date, today),
                      ].join(' · '),
                      style: _quiet(context),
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
          tooltip: 'Começar ${day.name}',
          onPressed: () => open(FreyaBeginWorkout(routine.id!, day.id!, d.iteration)),
        ),
      ],
    );
  }
}
