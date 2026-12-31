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

// Freya log-set page, health runbooks/freya-visual-redesign-PLAN.md §3.2. Replaces upstream's LogPage
// (log_page.dart) with the same state calls: gymLogProvider setters/copyValuesFrom, logCurrentSet, startNewEntry.

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/plate_weights.dart';
import 'package:wger/features/routines/providers/workout_logs_notifier.dart';
import 'package:wger/features/routines/validators.dart';
import 'package:wger/features/routines/widgets/gym_mode/log_page.dart' show LogsPlatesWidget;
import 'package:wger/features/routines/widgets/gym_mode/navigation.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';
import 'package:wger/lamaral/gym_ui/progression/target_rows.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

import 'dashboard/freya_dash_parts.dart';
import 'freya_gym.dart';

class FreyaLogPage extends ConsumerStatefulWidget {
  const FreyaLogPage(this.controller, this.slotKey, {super.key});

  final PageController controller;
  final String slotKey;

  @override
  ConsumerState<FreyaLogPage> createState() => _FreyaLogPageState();
}

class _FreyaLogPageState extends ConsumerState<FreyaLogPage> {
  bool _historyOpen = false;
  bool _rirOpen = false;

  /// A save is in flight: the button is off, so a double tap with gym hands cannot save the same set twice.
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final gymState = ref.watch(gymStateProvider);
    final lang = Localizations.localeOf(context).languageCode;

    final slotPage = gymState.getSlotPageByKey(widget.slotKey);
    final page = slotPage == null ? null : gymState.getPageByIndex(slotPage.pageIndex);
    if (slotPage == null || page == null) {
      return const SizedBox.shrink();
    }
    final data = slotPage.setConfigData!;
    final logPages = page.slotPages.where((e) => e.type == SlotPageType.log).toList();
    final pastLogs = ref.watch(
      pastExerciseLogsProvider(
        routineId: gymState.routine.id!,
        exerciseId: data.exerciseId,
        weeksBack: gymState.logScopeWeeks,
        distinct: gymState.showDistinctLogs,
      ),
    );
    final logs = [...?pastLogs.value]..sort((a, b) => b.date.compareTo(a.date));

    // The draft is seeded when the page becomes current; the PageView can build this page before that.
    final log = ref.watch(gymLogProvider);
    final isNewEntry = log?.id == null;
    final target =
        freyaSetText(
          context,
          data.repetitions,
          data.weight,
          data.weightUnit?.name,
          repUnit: freyaRepUnit(data.repetitionsUnit),
        ) ??
        data.textRepr;

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          data.exercise.getTranslation(lang).name,
          style: text.headlineMedium!.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 20,
          runSpacing: 8,
          children: [
            Semantics(
              label: i18n.workoutNotificationSetOf(slotPage.setIndex + 1, logPages.length),
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (logPages.length <= 6)
                    for (final p in logPages)
                      FreyaSetDot(
                        done: gymState.progressOf(p.key).done,
                        current: p.key == slotPage.key,
                      ),
                  Text(
                    '${slotPage.setIndex + 1}/${logPages.length}',
                    style: freyaNumberStyle(17, color: c.secondaryLabel, weight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  if (_changed(gymState, data)) ...[
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: FreyaIcon(
                        Icons.event_repeat_rounded,
                        // The text around it makes it larger already
                        max: 1,
                        semanticLabel: t.planChanged,
                        size: 18,
                        color: c.success,
                      ),
                    ),
                    const TextSpan(text: ' '),
                  ],
                  TextSpan(
                    text: target,
                    semanticsLabel: t.plannedSet(target),
                    style: freyaNumberStyle(17, color: c.label, weight: FontWeight.w600),
                  ),
                  if (data.type != SlotEntryType.normal) TextSpan(text: data.type.typeLabel),
                ],
              ),
              style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
            ),
          ],
        ),
        if (data.comment.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(data.comment, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
        ],
        if (data.exercise.showPlateCalculator) ...[
          const SizedBox(height: 10),
          ActionChip(
            tooltip: t.plates,
            label: FreyaIcon(
              Icons.album_outlined,
              size: 20,
              color: c.label,
            ),
            onPressed: () {
              // The calculator follows the steppers only: show the plates for the weight on screen now.
              final w = ref.read(gymLogProvider)?.weight;
              if (w != null) {
                ref.read(plateCalculatorProvider.notifier).setWeight(w);
              }
              showModalBottomSheet<void>(
                context: context,
                builder: (ctx) => const SafeArea(
                  child: Padding(padding: EdgeInsets.all(24), child: LogsPlatesWidget()),
                ),
              );
            },
          ),
        ],
      ],
    );

    final form = log == null
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tiles(context, log, data.repetitionsRounding ?? 1, data.weightRounding ?? 1.25),
              const SizedBox(height: 16),
              _rir(context, log, data.rir != null),
            ],
          );

    return ColoredBox(
      color: c.groupedBackground,
      child: Column(
        children: [
          const FreyaGymTopBar(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                // Without rest screens: about the set before this one
                FreyaTargetCard(widget.slotKey, padding: const EdgeInsets.only(bottom: 20)),
                // The header is already display-sized: past 1.6x it would push the steppers below the fold
                // (accessibility audit A-004). The steppers themselves scale fully.
                MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: header),
                const SizedBox(height: 24),
                form,
                const SizedBox(height: 16),
                if (logs.isNotEmpty) _history(context, logs),
              ],
            ),
          ),
          const FreyaToastFloor(),
          if (log != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isNewEntry)
                    FreyaPrimaryButton(
                      key: const ValueKey('save-log-button'),
                      onPressed: _saving ? null : () => _save(log),
                      icon: Icons.check_rounded,
                      iconOnly: true,
                      label: t.saveSet,
                    )
                  else
                    Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: FreyaSecondaryButton(
                            onPressed: () => ref.read(gymStateProvider.notifier).startNewEntry(),
                            icon: Icons.add_rounded,
                            label: t.addSet,
                            spoken: t.addSetSpoken,
                          ),
                        ),
                        Expanded(
                          child: FreyaSecondaryButton(
                            key: const ValueKey('save-log-button'),
                            onPressed: _saving ? null : () => _save(log),
                            icon: Icons.edit_rounded,
                            label: t.correctSet,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          NavigationFooter(widget.controller, showElapsedTime: false),
        ],
      ),
    );
  }

  Future<void> _save(Log log) async {
    // A second tap before the rebuild that disables the button must not save twice.
    if (_saving) {
      return;
    }
    final i18n = AppLocalizations.of(context);
    // Same checks and call as upstream's LogFormWidget save button.
    final error = validateWorkoutLogCrossField(
      repetitions: log.repetitions,
      weight: log.weight,
      i18n: i18n,
    );
    if (error != null) {
      showFreyaToast(context, error, worked: false);
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    final edited = log.id != null;
    setState(() => _saving = true);
    try {
      await ref.read(gymStateProvider.notifier).logCurrentSet();
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
    HapticFeedback.mediumImpact();
    if (!mounted) {
      return;
    }
    focus?.unfocus();
    // A new set moves the diamonds on; a changed one leaves no trace on the screen
    if (edited) {
      showFreyaToast(
        context,
        i18n.successfullySaved,
        worked: true,
        center: true,
        duration: const Duration(seconds: 2),
      );
    }
  }

  Widget _tiles(BuildContext context, Log log, num repStep, num weightStep) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final logNotifier = ref.read(gymLogProvider.notifier);
    void setWeight(num v) {
      logNotifier.setWeight(v);
      ref.read(plateCalculatorProvider.notifier).setWeight(v);
    }

    final repUnit = freyaRepUnit(log.repetitionsUnitObj);
    final reps = _StepperTile(
      label: repUnit ?? i18n.repetitions,
      short: repUnit ?? FreyaTexts.repsShort,
      value: log.repetitions,
      onChanged: (v) => logNotifier.setRepetitions(v),
      step: repStep,
      unitForSpeech: repUnit ?? t.repetitions,
    );
    final unit = log.weightUnitObj?.name ?? FreyaTexts.kg;
    final weight = _StepperTile(
      label: '${i18n.weight} ($unit)',
      short: unit,
      value: log.weight,
      onChanged: setWeight,
      step: weightStep,
      unitForSpeech: switch (unit) {
        FreyaTexts.kg => t.kilos,
        FreyaTexts.lb => t.pounds,
        _ => unit,
      },
    );
    // Side by side; stacked when the user's text size leaves no room.
    if (MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35) {
      return Column(children: [reps, const SizedBox(height: 12), weight]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: reps),
        const SizedBox(width: 12),
        Expanded(child: weight),
      ],
    );
  }

  Widget _rir(BuildContext context, Log log, bool routineUsesRir) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    if (!routineUsesRir && log.rir == null && !_rirOpen) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => _rirOpen = true),
          icon: const FreyaIcon(Icons.add_rounded),
          label: Text(FreyaTexts.rir, semanticsLabel: FreyaTexts.of(context).rirSpoken),
        ),
      );
    }
    // Whole chips 0 1 2 3 4+ plus a "+½" toggle: upstream's half steps (0.5 … 4.5) stay reachable in two taps.
    final rir = log.rir;
    final whole = rir == null ? null : math.min(4, rir.floor());
    final half = rir != null && rir != rir.floor();
    // Through gym mode's form state, as reps and weight are (the watch link listens to it); a copy, so the cleared
    // value (null) is kept, which `copyWith(rir: null)` would drop.
    void set(num? v) => ref.read(gymLogProvider.notifier).editLog(log.copyWith()..rir = v);
    // "4" (not upstream's "4+" = 4.5): this chip saves 4; 4.5 is the +½ toggle.
    String chipText(int v) => '$v';
    return FreyaChamferCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  FreyaTexts.rir,
                  semanticsLabel: FreyaTexts.of(context).rirSpoken,
                  style: text.titleSmall,
                ),
              ),
              Semantics(
                toggled: half,
                label: FreyaTexts.of(context).halfMoreSpoken,
                excludeSemantics: true,
                child: TextButton(
                  style: TextButton.styleFrom(
                    // On: an outlined toggle (the chip below already carries the filled crimson).
                    foregroundColor: c.progress,
                    backgroundColor: half ? c.fill : null,
                    side: half ? BorderSide(color: c.progress, width: 1.5) : null,
                    minimumSize: const Size(56, 44),
                  ),
                  onPressed: whole == null ? null : () => set(half ? whole : whole + 0.5),
                  // 19 pt bold: large text, so crimson on the fill (4.7-4.9:1) meets 4.5:1 (audit A-009).
                  child: Text(FreyaTexts.halfMore, style: freyaNumberStyle(freyaButtonTextSize)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                for (var v = 0; v <= 4; v++) ...[
                  if (v > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      selected: whole == v,
                      button: true,
                      label: FreyaTexts.of(context).rirOf(v),
                      excludeSemantics: true,
                      child: Material(
                        color: whole == v ? c.progress : c.fill,
                        shape: freyaChamfer(
                          c,
                          cut: freyaCutSmall,
                          edge: whole == v ? Colors.transparent : c.label.withValues(alpha: 0.06),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => set(whole == v ? null : (half ? v + 0.5 : v)),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Center(
                              child: Text(
                                whole == v && half ? '$v½' : chipText(v),
                                style: freyaNumberStyle(
                                  20,
                                  color: whole == v ? c.onProgress : c.label,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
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

  /// Whether this exercise's plan was changed in this workout: its sign stays beside the plan.
  bool _changed(GymModeState gym, SetConfigData data) => gym.pages
      .expand((p) => p.slotPages)
      .where(
        (p) =>
            p.type == SlotPageType.log &&
            p.setConfigData!.slotEntryId == data.slotEntryId &&
            gym.progressOf(p.key).done,
      )
      .map((p) => ref.watch(freyaTargetRowsProvider(p.key.replaceFirst('log:', 'timer:'))).value)
      .any((rows) => rows?.whereType<FreyaTakenRow>().isNotEmpty ?? false);

  Widget _history(BuildContext context, List<Log> logs) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    // "Última vez" = the last earlier workout: today's sets are the ones being logged now.
    final today = DateUtils.dateOnly(clock.now());
    final earlier = logs.where((l) => DateUtils.dateOnly(l.date).isBefore(today)).toList();
    if (logs.isEmpty) {
      return const SizedBox.shrink();
    }
    final last = earlier.isEmpty ? null : earlier.first;
    final when = last == null ? t.today : freyaShortAgo(context, last.date);
    final whenSpoken = last == null ? t.today : freyaAgo(context, last.date);
    return FreyaChamferCard(
      padding: EdgeInsets.zero,
      cut: freyaCutSmall,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _historyOpen = !_historyOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  FreyaIcon(
                    Icons.history_rounded,
                    semanticLabel: last == null ? t.lastSet : t.lastTimeTitle,
                    color: c.secondaryLabel,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    // Only today's sets so far: the last of them, and the list stays so a set can be copied.
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: _logText(context, last ?? logs.first),
                            style: freyaNumberStyle(text.bodyLarge!.fontSize!, color: c.label),
                          ),
                          TextSpan(
                            text: ' · $when',
                            semanticsLabel: ', $whenSpoken',
                            style: TextStyle(color: c.secondaryLabel),
                          ),
                        ],
                      ),
                      style: text.bodyLarge,
                    ),
                  ),
                  FreyaIcon(
                    _historyOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: c.secondaryLabel,
                  ),
                ],
              ),
            ),
          ),
          if (_historyOpen)
            for (final l in logs) ...[
              Divider(indent: 16, color: c.separator),
              ListTile(
                key: ValueKey('freya-past-log-${l.id}'),
                // Side by side while there is room, else the date below
                title: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    Text(_logText(context, l)),
                    if (!DateUtils.isSameDay(l.date, clock.now()))
                      Text(
                        freyaShortAgo(context, l.date),
                        semanticsLabel: freyaAgo(context, l.date),
                        style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                      ),
                  ],
                ),
                onTap: () {
                  ref.read(gymLogProvider.notifier).copyValuesFrom(l);
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  showFreyaToast(context, AppLocalizations.of(context).dataCopied, worked: true);
                },
              ),
            ],
        ],
      ),
    );
  }
}

/// "10 × 60 kg (1,5 RiR)": a past log the pt_BR way (upstream's repText prints "1.5").
String _logText(BuildContext context, Log l) {
  final set =
      freyaSetText(
        context,
        l.repetitions,
        l.weight,
        l.weightUnitObj?.name,
        repUnit: freyaRepUnit(l.repetitionsUnitObj),
      ) ??
      '–';
  return l.rir == null ? set : '$set (${freyaNum(context, l.rir!)}\u00A0${FreyaTexts.rir})';
}

class FreyaSetDot extends StatelessWidget {
  const FreyaSetDot({super.key, required this.done, this.current = false});

  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final color = done ? c.success : (current ? c.progress : null);
    final side = freyaIconSize(context, current ? 12 : 10, max: 1.5);
    // A rune-like diamond: filled = done (green) / current (crimson), outlined = still to do.
    return Transform.rotate(
      angle: math.pi / 4,
      child: Container(
        width: side,
        height: side,
        decoration: BoxDecoration(
          color: color,
          borderRadius: const BorderRadius.all(Radius.circular(2)),
          border: color == null ? Border.all(color: c.secondaryLabel, width: 1.5) : null,
        ),
      ),
    );
  }
}

/// One hero input: label, the value in the Freya number (tap = keypad), round − / + below.
class _StepperTile extends StatelessWidget {
  const _StepperTile({
    required this.label,
    required this.short,
    required this.value,
    required this.onChanged,
    required this.step,
    required this.unitForSpeech,
  });

  final String label;
  final String short;
  final num? value;
  final ValueChanged<num> onChanged;
  final num step;
  final String unitForSpeech;

  num _round(num v) => num.parse(v.toStringAsFixed(2));

  Future<void> _keypad(BuildContext context) async {
    final ctrl = TextEditingController(
      // No thousands separator: "1.000" would fail the keypad's own check.
      text: value == null ? '' : freyaKeypadNum(context, value!),
    );
    final m = MaterialLocalizations.of(context);
    final t = FreyaTexts.of(context);
    try {
      final result = await showDialog<num>(
        context: context,
        builder: (ctx) {
          String? error;
          return StatefulBuilder(
            builder: (ctx, setDialog) {
              void submit() {
                final v = parseFreyaKeypad(ctrl.text);
                if (v == null) {
                  setDialog(() => error = t.keypadError(freyaKeypadNum(ctx, Log.MAX_VALUE)));
                  return;
                }
                Navigator.of(ctx).pop(v);
              }

              return AlertDialog(
                title: Text(label),
                content: TextField(
                  key: const ValueKey('freya-keypad-field'),
                  controller: ctrl,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  style: freyaNumberStyle(34),
                  decoration: InputDecoration(errorText: error, errorMaxLines: 3),
                  onSubmitted: (_) => submit(),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(m.cancelButtonLabel),
                  ),
                  TextButton(onPressed: submit, child: Text(m.okButtonLabel)),
                ],
              );
            },
          );
        },
      );
      if (result != null) {
        onChanged(result);
      }
    } finally {
      ctrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final shown = value == null ? '–' : freyaNum(context, value!);
    return FreyaChamferCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
      child: Column(
        children: [
          Text(
            short.toUpperCase(),
            semanticsLabel: label,
            style: text.bodySmall!.copyWith(
              color: c.secondaryLabel,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          Semantics(
            button: true,
            label: FreyaTexts.of(context).tapToType(label, shown, unitForSpeech),
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _keypad(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(shown, style: freyaNumberStyle(60, color: c.label)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _RoundButton(
                icon: Icons.remove_rounded,
                label: FreyaTexts.of(context).lower(label),
                onTap: value == null
                    ? null
                    : () => onChanged(_round((value! - step) < 0 ? 0 : value! - step)),
              ),
              _RoundButton(
                icon: Icons.add_rounded,
                label: FreyaTexts.of(context).raise(label),
                onTap: () => onChanged(_round(math.min(Log.MAX_VALUE, (value ?? 0) + step))),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    // Glyph and tap target grow with the user's text size (V1.1), up to 1.5×.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: c.fill,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          side: BorderSide(color: c.label.withValues(alpha: 0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          child: SizedBox.square(
            dimension: 56 * scale,
            child: FreyaIcon(icon, size: 28, max: 1.5, color: c.label),
          ),
        ),
      ),
    );
  }
}

/// [v] the way the keypad reads it: no thousands separator ("1.000" would fail its own check).
String freyaKeypadNum(BuildContext context, num v) =>
    NumberFormat('0.##', Localizations.localeOf(context).toString()).format(v);

/// The keypad's value, with upstream's log limits (LocalizedDecimalInputFormatter + validateOptionalDecimal): one
/// decimal separator ("," or "."), at most 2 decimals, 0 … [Log.MAX_VALUE]. Null = refuse (the server would reject it
/// with a 400 and the upload would be dropped). No thousands separators.
num? parseFreyaKeypad(String input) {
  final t = input.trim();
  if (!RegExp(r'^\d{1,4}([.,]\d{1,2})?$').hasMatch(t)) {
    return null;
  }
  final v = num.parse(t.replaceAll(',', '.'));
  return v > Log.MAX_VALUE ? null : v;
}
