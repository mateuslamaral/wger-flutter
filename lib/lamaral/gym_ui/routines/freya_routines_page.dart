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
// The list of routines: the one of today first, with how far it is; a tap loads a routine in full and opens it.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/exercises/screens/add_exercise_screen.dart';
import 'package:wger/features/exercises/screens/exercises_screen.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/features/routines/widgets/forms/routine.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/providers.dart';

final _logger = Logger('FreyaRoutinesPage');

enum _ListAction { exercises, contribute }

class FreyaRoutinesPage extends ConsumerStatefulWidget {
  const FreyaRoutinesPage({super.key});

  @override
  ConsumerState<FreyaRoutinesPage> createState() => _FreyaRoutinesPageState();
}

class _FreyaRoutinesPageState extends ConsumerState<FreyaRoutinesPage> {
  /// The routine being loaded.
  int? _loading;

  Future<void> _open(Routine routine, {required bool online}) async {
    final id = routine.id!;
    if (_loading != null) {
      return;
    }
    if (online) {
      setState(() => _loading = id);
      try {
        await ref.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(id);
      } catch (e, s) {
        // Its page says so, tries again, and can still delete it
        _logger.warning('routine $id did not load', e, s);
      } finally {
        if (mounted) {
          setState(() => _loading = null);
        }
      }
    }
    if (mounted) {
      unawaited(Navigator.of(context).pushNamed(RoutineScreen.routeName, arguments: id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final online = ref.watch(networkStatusProvider);
    final today = ref.watch(freyaTodayProvider);
    final state = ref.watch(routinesRiverpodProvider);
    final routines = state.value?.routines;
    final now = activeRoutineOn(routines ?? const [], today);
    void add() => freyaOpenForm(
      context,
      i18n.newRoutine,
      RoutineForm(Routine.empty(), useListView: true),
      list: true,
    );
    return FreyaPage(
      title: t.routines,
      actions: [
        FreyaBarButton(
          icon: Icons.add_rounded,
          label: i18n.newRoutine,
          // The server gives a routine its number
          onPressed: online ? add : null,
        ),
        freyaMenu<_ListAction>(
          label: t.more,
          items: [
            (_ListAction.exercises, Icons.list_alt_rounded, t.exercises),
            if (online) (_ListAction.contribute, Icons.cloud_upload_outlined, t.contributeExercise),
          ],
          onSelected: (action) => unawaited(
            Navigator.of(context).pushNamed(switch (action) {
              _ListAction.exercises => ExercisesScreen.routeName,
              _ListAction.contribute => AddExerciseScreen.routeName,
            }),
          ),
        ),
      ],
      children: [
        if (routines == null && state.hasError)
          FreyaRoutinesError(ref)
        else if (routines == null)
          FreyaLoadingCard(title: t.routines, heights: const [24, 18])
        else if (routines.isEmpty)
          FreyaNoteCard(
            sign: Icons.fitness_center_rounded,
            title: t.noRoutine,
            button: t.routine,
            buttonLabel: i18n.newRoutine,
            icon: Icons.add_rounded,
            primary: true,
            onPressed: online ? add : null,
          )
        else
          for (final routine in [?now, ...routines.where((r) => r.id != now?.id)])
            _RoutineCard(
              routine,
              today: today,
              isNow: routine.id == now?.id,
              loading: _loading == routine.id,
              // Its days come from the server: offline its page says they are not here
              missing: !online && !routine.isHydrated,
              onTap: () => unawaited(_open(routine, online: online)),
            ),
      ],
    );
  }
}

/// "Não carregou" and a button to try again.
class FreyaRoutinesError extends StatelessWidget {
  const FreyaRoutinesError(this.ref, {super.key});

  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    return FreyaNoteCard(
      sign: Icons.fitness_center_rounded,
      title: t.notLoaded,
      titleLabel: t.notLoadedNamed(t.routines),
      button: t.tryAgain,
      icon: Icons.refresh_rounded,
      iconOnly: true,
      onPressed: () => ref.invalidate(routinesRiverpodProvider),
    );
  }
}

class _RoutineCard extends StatelessWidget {
  const _RoutineCard(
    this.routine, {
    required this.today,
    required this.isNow,
    required this.loading,
    required this.missing,
    required this.onTap,
  });

  final Routine routine;
  final DateTime today;
  final bool isNow;
  final bool loading;

  /// Offline, and its days were never loaded.
  final bool missing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final (week, weeks) = freyaRoutineWeek(routine, today);
    return FreyaDashCard(
      padding: EdgeInsets.zero,
      children: [
        Semantics(
          container: true,
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          routine.name,
                          style: isNow ? text.headlineSmall : text.titleMedium,
                          textScaler: isNow ? freyaTitleScaler(context) : null,
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 18,
                          runSpacing: 6,
                          children: [
                            FreyaRoutineDates(routine),
                            if (isNow)
                              Text(
                                t.weekOf(week, weeks),
                                style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                              ),
                            if (missing) FreyaFact(t.offline, icon: Icons.cloud_off_rounded),
                          ],
                        ),
                        if (isNow) ...[
                          const SizedBox(height: 10),
                          FreyaBar(value: freyaRoutineShare(routine, today)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox.square(
                    dimension: 24,
                    child: loading
                        ? CircularProgressIndicator(
                            strokeWidth: 2.5,
                            semanticsLabel: t.loading(routine.name),
                          )
                        : FreyaIcon(
                            Icons.chevron_right_rounded,
                            color: c.secondaryLabel,
                            size: 24,
                            max: 1,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The week of [routine] that [today] is in, and how many it has. Calendar days: the switch to summer time has an hour
/// less.
(int, int) freyaRoutineWeek(Routine routine, DateTime today) {
  int daysTo(DateTime day) => dateOnly(day).difference(dateOnly(routine.start)).inDays;
  final weeks = (daysTo(routine.end) + 1 + 6) ~/ 7;
  final total = weeks < 1 ? 1 : weeks;
  return ((daysTo(today) ~/ 7 + 1).clamp(1, total), total);
}

/// How much of [routine] is over before [today], of 1.
double freyaRoutineShare(Routine routine, DateTime today) {
  final start = dateOnly(routine.start);
  final days = dateOnly(routine.end).difference(start).inDays + 1;
  return days < 1 ? 0 : (dateOnly(today).difference(start).inDays / days).clamp(0, 1).toDouble();
}

/// "28 dez 2026 – 27 fev 2027"; the year where it isn't this one.
class FreyaRoutineDates extends ConsumerWidget {
  const FreyaRoutineDates(this.routine, {super.key});

  final Routine routine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final year = ref.watch(freyaTodayProvider).year;
    String day(DateTime d, String pattern, String patternWithYear) => DateFormat(
      d.year == year ? pattern : patternWithYear,
      formatLocale(context).toString(),
    ).format(d).replaceAll('.', '');
    String shown(DateTime d) =>
        day(d, t.shortDatePattern, t.shortDateYearPattern).replaceAll(' ', '\u00A0');
    String spoken(DateTime d) => day(d, t.spokenDatePattern, t.spokenDateYearPattern);
    return FreyaFact(
      '${shown(routine.start)} – ${shown(routine.end)}',
      icon: Icons.edit_calendar_rounded,
      label: t.fromTo(spoken(routine.start), spoken(routine.end)),
    );
  }
}
