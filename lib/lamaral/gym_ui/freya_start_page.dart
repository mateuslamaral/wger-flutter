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
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'dashboard/freya_dash_parts.dart';
import 'freya_gym.dart';
import 'freya_log_page.dart';

/// More sets than this are only counted, not drawn as diamonds.
const _maxDots = 6;

class FreyaStartPage extends ConsumerWidget {
  const FreyaStartPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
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

    return ColoredBox(
      color: c.groupedBackground,
      child: FreyaGymFrame(
        scrollKey: const ValueKey('freya-start-scroll'),
        pinButtons: true,
        header: FreyaGymHeader(
          title: day.name,
          canEnd: true,
        ),
        buttons: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            children: [
              FreyaIconTile(
                icon: Icons.settings_outlined,
                label: FreyaTexts.of(context).settings,
                onPressed: () => _openSettings(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FreyaPrimaryButton(
                  key: const ValueKey('freya-start-button'),
                  iconOnly: true,
                  icon: Icons.play_arrow_rounded,
                  label: started ? t.resume : t.startWorkout,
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
            ],
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (day.isSpecialType) ...[
                  const SizedBox(height: 12),
                  FreyaChamferCard(
                    child: Text(
                      '${day.type.name.toUpperCase()}: ${day.type.i18Label(i18n)}',
                      style: text.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                FreyaFacts(sets.length, last: _lastDuration(gym)),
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
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // Scrolls by itself.
        children: [Flexible(child: GymModeOptions(open: true))],
      ),
    ),
  );
}

/// A settings row whose [trailing] goes [below] its title: beside it a dropdown takes the whole row at large text.
class FreyaOptionTile extends StatelessWidget {
  const FreyaOptionTile({
    super.key,
    required this.below,
    this.enabled = true,
    required this.title,
    required this.trailing,
  });

  final bool below;
  final bool enabled;
  final Widget title;
  final Widget trailing;

  @override
  Widget build(BuildContext context) => ListTile(
    enabled: enabled,
    title: title,
    subtitle: below
        ? Align(
            alignment: AlignmentDirectional.centerStart,
            child: FittedBox(fit: BoxFit.scaleDown, child: trailing),
          )
        : null,
    trailing: below ? null : trailing,
  );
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
      return '${more == 0 ? n : '$n–${n + more}'}';
    }

    final doneCount = done.where((d) => d).length;
    final dots = done.isEmpty || done.length > _maxDots
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [for (final d in done) FreyaSetDot(done: d)],
          );
    final showDots = dots != null && !freyaBigText(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          exercise.getTranslation(Localizations.localeOf(context).languageCode).name,
          style: text.titleMedium,
        ),
        for (final line in lines.values)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: freyaPlanLine(
              context,
              line.first.setConfigData!,
              count(line),
              // The diamonds are the planned sets only
              bare: showDots && lines.length == 1 && line.every((s) => (optional[s.key] ?? 0) == 0),
            ),
          ),
        if (doneCount > 0 && !showDots)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              '$doneCount/${done.length}',
              semanticsLabel: FreyaTexts.of(context).setsDone(doneCount, done.length),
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
                  Semantics(
                    label: doneCount > 0
                        ? FreyaTexts.of(context).setsDone(doneCount, done.length)
                        : null,
                    excludeSemantics: true,
                    child: dots,
                  ),
                ],
              ),
      ),
    );
  }
}

/// The plan of [s], [count] times, the rest behind a stopwatch; [bare] without the number of sets, which the diamonds show, unless
/// there is nothing else to say.
/// [whole]: a line never ends in "8–", and with large text it breaks at the "·".
Widget freyaPlanLine(
  BuildContext context,
  SetConfigData s,
  String count, {
  bool bare = false,
  bool whole = false,
}) {
  final t = FreyaTexts.of(context);
  final c = FreyaColors.of(context);
  final plan = freyaPlanText(context, s, withRest: false);
  final full = freyaPlanText(context, s);
  final rest = s.restTime;
  final rests = rest != null && rest > 0;
  final withCount = !bare || plan.isEmpty && !rests;
  final text = [if (withCount) count, if (plan.isNotEmpty) plan].join('   ');
  final large = MediaQuery.textScalerOf(context).scale(10) > 14;
  final shown = whole
      ? text.replaceAll('–', '\u2060–\u2060').replaceAll(' · ', large ? '\n' : '\u00A0· ')
      : text;
  return Text.rich(
    TextSpan(
      children: [
        if (withCount)
          const WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: 5),
              child: FreyaSetIcon(size: 9, inText: true),
            ),
          ),
        TextSpan(text: shown),
        if (rests) ...[
          if (shown.isNotEmpty) const TextSpan(text: '   '),
          // Together: the icon never stays behind on the line before
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: MediaQuery.withNoTextScaling(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FreyaIcon(Icons.timer_outlined, size: 17, color: c.secondaryLabel),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      _restText(rest.round(), s.maxRestTime?.round()),
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    ),
    semanticsLabel: [t.setsShown(count), if (full.isNotEmpty) full].join(' · '),
    style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
  );
}

/// "8–10 × 80 kg · 2 RiR · descanso 2 min": a planned set without the number of sets.
String freyaPlanText(BuildContext context, SetConfigData s, {bool withRest = true}) {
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
            '${unit != null ? '\u00A0${translated(unit).toLowerCase()}' : (weighted ? '' : '\u00A0${FreyaTexts.repsShort.toLowerCase()}')}';
  // Neither repetitions nor a weight: the server's words for the set, without sets, RiR and rest.
  final set = repsText == null && !weighted
      ? (s.textReprShort ?? '')
      : [
          ?repsText,
          if (weighted)
            '${range(weight, s.maxWeight)}\u00A0${translated(s.weightUnit?.name ?? FreyaTexts.kg)}',
        ].join('\u00A0×\u00A0');
  final type = s.type == SlotEntryType.normal ? '' : s.type.typeLabel;
  final rest = s.restTime;
  return [
    if ('$set$type'.isNotEmpty) '$set$type'.trim(),
    if (s.rir != null) '${range(s.rir!, s.maxRir)}\u00A0${FreyaTexts.rir}',
    if (withRest && rest != null && rest > 0)
      FreyaTexts.of(context).restOf(_restText(rest.round(), s.maxRestTime?.round())),
  ].join(' · ');
}

/// "45 s", "2 min", "1:30 min", "2 min–3 min".
String _restText(int seconds, int? max) {
  String one(int s) => s < 60
      ? FreyaTexts.seconds(s)
      : FreyaTexts.minutesOf(
          '${s ~/ 60}${s % 60 == 0 ? '' : ':${(s % 60).toString().padLeft(2, '0')}'}',
        );
  return max == null || max <= seconds ? one(seconds) : '${one(seconds)}–${one(max)}';
}
