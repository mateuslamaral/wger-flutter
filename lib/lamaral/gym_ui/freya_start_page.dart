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

// Freya's page before the workout, in place of upstream's StartPage: what today is, how big it is, one button. Gym
// mode's settings (upstream's own form) open in a sheet.

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/i18n.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/start_page.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_gym.dart';
import 'freya_log_page.dart';

/// More sets than this are only counted, not drawn as diamonds.
const _maxDots = 6;

class FreyaStartPage extends ConsumerWidget {
  const FreyaStartPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gym = ref.watch(gymStateProvider);
    final c = FreyaColors.of(context);
    final i18n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final data = gym.dayDataDisplay;
    final day = data.day!;

    // From the pages, not the plan: they carry what was swapped or added during the workout.
    final sets = gym.pages
        .expand((p) => p.slotPages)
        .where((p) => p.type == SlotPageType.log)
        .toList();
    bool isDone(SlotPageEntry s) => gym.progressOf(s.key).done;
    final started = sets.any(isDone);
    final exercises = sets.groupListsBy((s) => s.setConfigData!.exercise);
    // "4–5 sets": gym mode has a page for each of the 4, only the plan knows about the 5th. Kept by the entry's last
    // page; an added exercise borrows the slot entry of the one before it, not its range.
    final lastOf = {
      for (final s in sets)
        if (!s.key.startsWith('added:')) s.setConfigData!.slotEntryId: s.key,
    };
    final optional = {
      for (final config in data.slots.expand((s) => s.setConfigs))
        if ((config.maxNrOfSets ?? 0) > (config.nrOfSets ?? 1))
          ?lastOf[config.slotEntryId]: (config.maxNrOfSets! - (config.nrOfSets ?? 1)).toInt(),
    };
    final categories = exercises.keys
        .map((e) => e.category.name)
        .toSet()
        .map((name) => getServerStringTranslation(name, context))
        .join(', ');

    return ColoredBox(
      color: c.groupedBackground,
      child: FreyaGymFrame(
        scrollKey: const ValueKey('freya-start-scroll'),
        pinButtons: true,
        header: FreyaGymHeader(
          title: 'Treino de hoje',
          subtitle: gym.routine.name,
          canEnd: true,
        ),
        buttons: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FreyaPrimaryButton(
            key: const ValueKey('freya-start-button'),
            icon: Icons.play_arrow_rounded,
            label: started ? 'Continuar treino' : 'Começar treino',
            onPressed: () {
              final notifier = ref.read(gymStateProvider.notifier);
              if (started) {
                // The clock and what is done stay: starting again would reset the elapsed time.
                final open = sets.firstWhereOrNull((s) => !isDone(s));
                notifier.goTo(open?.pageIndex ?? freyaGymEndPageIndex(gym));
              } else {
                notifier
                  ..startWorkout()
                  ..nextPage();
              }
            },
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    day.name,
                    style: text.headlineLarge!.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (categories.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(categories, style: text.bodyLarge!.copyWith(color: c.secondaryLabel)),
                ],
                if (day.isSpecialType) ...[
                  const SizedBox(height: 12),
                  FreyaChamferCard(
                    child: Text(
                      '${day.type.name.toUpperCase()}: ${day.type.i18Label(i18n)}',
                      style: text.titleMedium,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                _Numbers(
                  exercises: exercises.length,
                  sets: sets.length,
                  last: _lastDuration(gym),
                ),
                if (exercises.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  FreyaChamferCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (i, e) in exercises.entries.indexed) ...[
                          if (i > 0) Divider(height: 1, thickness: 1, color: c.separator),
                          _ExerciseRow(
                            exercise: e.key,
                            sets: e.value,
                            done: e.value.map(isDone).toList(),
                            optional: optional,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FreyaChamferCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  onTap: () => _openSettings(context),
                  child: Semantics(
                    button: true,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 52),
                      child: Row(
                        children: [
                          Icon(Icons.settings_outlined, color: c.secondaryLabel, size: 22),
                          const SizedBox(width: 12),
                          Expanded(child: Text('Ajustes do treino', style: text.bodyLarge)),
                          Icon(Icons.chevron_right_rounded, color: c.secondaryLabel),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// How long this day's last finished workout took.
  Duration? _lastDuration(GymModeState gym) => gym.routine.sessions
      .where((s) => s.dayId == gym.dayId && !(s.duration ?? const Duration(days: -1)).isNegative)
      .sorted((a, b) => b.datetimeStart.compareTo(a.datetimeStart))
      .firstOrNull
      ?.duration;

  void _openSettings(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Semantics(
              header: true,
              // Display-sized already: larger it would take the settings' room.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.6,
                child: Text('Ajustes do treino', style: Theme.of(ctx).textTheme.titleLarge),
              ),
            ),
          ),
          // Scrolls by itself.
          const Flexible(child: GymModeOptions(open: true)),
        ],
      ),
    ),
  );
}

/// A settings row whose [trailing] goes [below] the text: beside it a dropdown takes the whole row at large text.
class FreyaOptionTile extends StatelessWidget {
  const FreyaOptionTile({
    super.key,
    required this.below,
    this.enabled = true,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final bool below;
  final bool enabled;
  final Widget title;
  final Widget subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: enabled,
    title: title,
    subtitle: below
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              subtitle,
              FittedBox(fit: BoxFit.scaleDown, child: trailing),
            ],
          )
        : subtitle,
    trailing: below ? null : trailing,
  );
}

/// Exercises, sets and how long the last one took.
class _Numbers extends StatelessWidget {
  const _Numbers({required this.exercises, required this.sets, required this.last});

  final int exercises;
  final int sets;
  final Duration? last;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final h = last?.inHours ?? 0;
    final m = (last?.inMinutes ?? 0).remainder(60);

    Widget number(String label, String value, {String? spoken}) => Semantics(
      container: true,
      label: '$label, ${spoken ?? value}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(label, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: freyaNumberStyle(28, color: c.label)),
          ),
        ],
      ),
    );
    final items = [
      number('Exercícios', '$exercises'),
      number('Séries', '$sets'),
      if (last != null)
        number(
          'Última vez',
          h == 0 ? '$m min' : '${h}h ${m}min',
          spoken:
              '${h == 0 ? '' : '$h ${h == 1 ? 'hora' : 'horas'} e '}$m ${m == 1 ? 'minuto' : 'minutos'}',
        ),
    ];
    return FreyaChamferCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: freyaBigText(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: items,
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [for (final i in items) Expanded(child: i)],
            ),
    );
  }
}

/// One exercise: its name, what is planned and a diamond per set (green once done).
class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({
    required this.exercise,
    required this.sets,
    required this.done,
    required this.optional,
  });

  final Exercise exercise;
  final List<SlotPageEntry> sets;
  final List<bool> done;

  /// Page key → sets the plan allows on top.
  final Map<String, int> optional;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    // Sets planned alike are one line.
    final lines = sets.groupListsBy((s) => freyaPlanText(context, s.setConfigData!));
    String count(List<SlotPageEntry> line) {
      final n = line.length;
      final more = line.map((s) => optional[s.key] ?? 0).sum;
      return '${more == 0 ? n : '$n–${n + more}'}\u00A0${n + more == 1 ? 'série' : 'séries'}';
    }

    final doneCount = done.where((d) => d).length;
    final dots = done.isEmpty || done.length > _maxDots
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [for (final d in done) FreyaSetDot(done: d)],
          );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          exercise.getTranslation(Localizations.localeOf(context).languageCode).name,
          style: text.titleMedium,
        ),
        for (final MapEntry(key: plan, value: line) in lines.entries)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              [count(line), if (plan.isNotEmpty) plan].join(' · '),
              style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
            ),
          ),
        if (doneCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '$doneCount de ${done.length} feitas',
              style: text.bodyMedium!.copyWith(color: c.success, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: freyaBigText(context) || dots == null
            ? body
            : Row(
                children: [
                  Expanded(child: body),
                  const SizedBox(width: 12),
                  ExcludeSemantics(child: dots),
                ],
              ),
      ),
    );
  }
}

/// "8–10 × 80 kg · 2 RiR · descanso 2 min": a planned set without the number of sets.
String freyaPlanText(BuildContext context, SetConfigData s) {
  String range(num a, num? b) => b == null || b <= a
      ? freyaNum(context, a)
      : '${freyaNum(context, a)}–${freyaNum(context, b)}';
  String translated(String unit) => getServerStringTranslation(unit, context);

  final reps = s.repetitions;
  final unit = freyaRepUnit(s.repetitionsUnit);
  final weight = s.weight;
  final weighted = weight != null && weight != 0;
  // "Até a falha", "repetições máximas": the unit says it all.
  final wordOnly =
      unit != null && (s.repetitionsUnitId == REP_UNIT_TILL_FAILURE_ID || unit == 'Max Reps');
  final repsText = wordOnly
      ? translated(unit).toLowerCase()
      : reps == null
      ? null
      : '${range(reps, s.maxRepetitions)}'
            '${unit != null ? '\u00A0${translated(unit).toLowerCase()}' : (weighted ? '' : '\u00A0rep.')}';
  // Neither repetitions nor a weight: the server's words for the set, without sets, RiR and rest.
  final set = repsText == null && !weighted
      ? (s.textReprShort ?? '')
      : [
          ?repsText,
          if (weighted)
            '${range(weight, s.maxWeight)}\u00A0${translated(s.weightUnit?.name ?? 'kg')}',
        ].join('\u00A0×\u00A0');
  final type = s.type == SlotEntryType.normal ? '' : s.type.typeLabel;
  final rest = s.restTime;
  return [
    if ('$set$type'.isNotEmpty) '$set$type'.trim(),
    if (s.rir != null) '${range(s.rir!, s.maxRir)}\u00A0RiR',
    if (rest != null && rest > 0)
      'descanso\u00A0${_restText(rest.round(), s.maxRestTime?.round())}',
  ].join(' · ');
}

/// "45 s", "2 min", "1:30 min", "2 min–3 min".
String _restText(int seconds, int? max) {
  String one(int s) => s < 60
      ? '$s\u00A0s'
      : '${s ~/ 60}${s % 60 == 0 ? '' : ':${(s % 60).toString().padLeft(2, '0')}'}\u00A0min';
  return max == null || max <= seconds ? one(seconds) : '${one(seconds)}–${one(max)}';
}
