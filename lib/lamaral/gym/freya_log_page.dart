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
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/snackbar.dart';
import 'package:wger/features/routines/models/log.dart';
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
import 'package:wger/lamaral/theme/freya_theme.dart';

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

  @override
  Widget build(BuildContext context) {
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
        freyaSetText(context, data.repetitions, data.weight, data.weightUnit?.name) ??
        data.textRepr;

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(data.exercise.getTranslation(lang).name, style: text.headlineMedium),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final p in logPages) ...[
              _SetDot(
                done: gymState.progressOf(p.key).done,
                current: p.key == slotPage.key,
              ),
              const SizedBox(width: 6),
            ],
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                i18n.workoutNotificationSetOf(slotPage.setIndex + 1, logPages.length),
                style: text.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Meta '),
              TextSpan(
                text: target,
                style: freyaNumberStyle(15, color: c.secondaryLabel, weight: FontWeight.w500),
              ),
              if (data.type != SlotEntryType.normal) TextSpan(text: data.type.typeLabel),
            ],
          ),
          style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
        ),
        if (data.comment.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(data.comment, style: text.bodyMedium!.copyWith(color: c.secondaryLabel)),
        ],
        if (data.exercise.showPlateCalculator) ...[
          const SizedBox(height: 10),
          ActionChip(
            avatar: Icon(Icons.info_outline_rounded, size: 18, color: c.secondaryLabel),
            label: const Text('Anilhas'),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (ctx) => const SafeArea(
                child: Padding(padding: EdgeInsets.all(24), child: LogsPlatesWidget()),
              ),
            ),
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
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: [
                header,
                const SizedBox(height: 20),
                form,
                const SizedBox(height: 16),
                if (logs.isNotEmpty) _history(context, logs),
              ],
            ),
          ),
          if (log != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton(
                    key: const ValueKey('freya-log-set-button'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                    onPressed: () => _save(log),
                    child: Text(isNewEntry ? 'Registrar série' : 'Salvar alterações'),
                  ),
                  if (!isNewEntry)
                    TextButton(
                      onPressed: () => ref.read(gymStateProvider.notifier).startNewEntry(),
                      child: Text(i18n.addSet),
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
    final i18n = AppLocalizations.of(context);
    // Same checks and call as upstream's LogFormWidget save button.
    final error = validateWorkoutLogCrossField(
      repetitions: log.repetitions,
      weight: log.weight,
      i18n: i18n,
    );
    if (error != null) {
      showSnackbar(context, error);
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    await ref.read(gymStateProvider.notifier).logCurrentSet();
    HapticFeedback.mediumImpact();
    if (!mounted) {
      return;
    }
    focus?.unfocus();
    showSnackbar(
      context,
      i18n.successfullySaved,
      center: true,
      duration: const Duration(seconds: 2),
    );
  }

  Widget _tiles(BuildContext context, Log log, num repStep, num weightStep) {
    final i18n = AppLocalizations.of(context);
    final logNotifier = ref.read(gymLogProvider.notifier);
    void setWeight(num v) {
      logNotifier.setWeight(v);
      ref.read(plateCalculatorProvider.notifier).setWeight(v);
    }

    final reps = _StepperTile(
      label: i18n.repetitions,
      value: log.repetitions,
      onChanged: (v) => logNotifier.setRepetitions(v),
      step: repStep,
      unitForSpeech: 'repetições',
    );
    final unit = log.weightUnitObj?.name ?? 'kg';
    final weight = _StepperTile(
      label: '${i18n.weight} ($unit)',
      value: log.weight,
      onChanged: setWeight,
      step: weightStep,
      unitForSpeech: unit == 'kg' ? 'quilos' : unit,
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
          icon: const Icon(Icons.add_rounded),
          label: const Text('Reps em reserva (RiR)'),
        ),
      );
    }
    // Whole chips 0 1 2 3 4+ plus a "+½" toggle: upstream's half steps (0.5 … 4.5) stay reachable in two taps.
    final rir = log.rir;
    final whole = rir == null ? null : math.min(4, rir.floor());
    final half = rir != null && rir != rir.floor();
    // As upstream's RiR slider: the draft's rir is set directly (no notifier setter exists).
    void set(num? v) => setState(() => log.rir = v);
    String chipText(int v) => v == 4 ? '4+' : '$v';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Reps em reserva (RiR)', style: text.titleSmall)),
                Semantics(
                  toggled: half,
                  label: 'Mais meia repetição em reserva',
                  excludeSemantics: true,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: half ? c.onProgress : c.progress,
                      backgroundColor: half ? c.progress : null,
                      minimumSize: const Size(56, 40),
                    ),
                    onPressed: whole == null ? null : () => set(half ? whole : whole + 0.5),
                    child: Text('+½', style: freyaNumberStyle(17)),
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
                        label: v == 4
                            ? '4 ou mais repetições em reserva'
                            : '$v repetições em reserva',
                        excludeSemantics: true,
                        child: Material(
                          color: whole == v ? c.progress : c.fill,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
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
      ),
    );
  }

  Widget _history(BuildContext context, List<Log> logs) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final last = logs.first;
    final dateFormat = localizedDate(context);
    final days = DateUtils.dateOnly(clock.now()).difference(DateUtils.dateOnly(last.date)).inDays;
    final when = switch (days) {
      <= 0 => 'hoje',
      1 => 'ontem',
      <= 30 => 'há\u00A0$days\u00A0dias',
      _ => dateFormat.format(last.date),
    };
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _historyOpen = !_historyOpen),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.history_rounded, color: c.secondaryLabel, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(text: 'Última vez: '),
                          TextSpan(
                            text: _logText(context, last),
                            style: freyaNumberStyle(text.bodyLarge!.fontSize!, color: c.label),
                          ),
                          TextSpan(
                            text: ' · $when',
                            style: TextStyle(color: c.secondaryLabel),
                          ),
                        ],
                      ),
                      style: text.bodyLarge,
                    ),
                  ),
                  Icon(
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
                title: Text(_logText(context, l)),
                subtitle: Text(dateFormat.format(l.date)),
                onTap: () {
                  ref.read(gymLogProvider.notifier).copyValuesFrom(l);
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  showSnackbar(context, AppLocalizations.of(context).dataCopied);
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
  final set = freyaSetText(context, l.repetitions, l.weight, l.weightUnitObj?.name) ?? '';
  return l.rir == null ? set : '$set (${freyaNum(context, l.rir!)}\u00A0RiR)';
}

class _SetDot extends StatelessWidget {
  const _SetDot({required this.done, required this.current});

  final bool done;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final color = done ? c.success : (current ? c.progress : null);
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: color == null ? Border.all(color: c.secondaryLabel, width: 1.5) : null,
      ),
    );
  }
}

/// One hero input: label, the value in the Freya number (tap = keypad), round − / + below.
class _StepperTile extends StatelessWidget {
  const _StepperTile({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.step,
    required this.unitForSpeech,
  });

  final String label;
  final num? value;
  final ValueChanged<num> onChanged;
  final num step;
  final String unitForSpeech;

  num _round(num v) => num.parse(v.toStringAsFixed(2));

  Future<void> _keypad(BuildContext context) async {
    final ctrl = TextEditingController(text: value == null ? '' : freyaNum(context, value!));
    final m = MaterialLocalizations.of(context);
    final result = await showDialog<num>(
      context: context,
      builder: (ctx) {
        void submit() => Navigator.of(ctx).pop(num.tryParse(ctrl.text.replaceAll(',', '.')));
        return AlertDialog(
          title: Text(label),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            style: freyaNumberStyle(34),
            onSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(m.cancelButtonLabel)),
            TextButton(onPressed: submit, child: Text(m.okButtonLabel)),
          ],
        );
      },
    );
    if (result != null && result >= 0) {
      onChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final shown = value == null ? '–' : freyaNum(context, value!);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
        child: Column(
          children: [
            Text(
              label,
              style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
              textAlign: TextAlign.center,
            ),
            Semantics(
              button: true,
              label: '$label: $shown $unitForSpeech. Toque para digitar',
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
                      child: Text(shown, style: freyaNumberStyle(48, color: c.label)),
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
                  label: 'Diminuir $label',
                  onTap: value == null
                      ? null
                      : () => onChanged(_round((value! - step) < 0 ? 0 : value! - step)),
                ),
                _RoundButton(
                  icon: Icons.add_rounded,
                  label: 'Aumentar $label',
                  onTap: () => onChanged(_round((value ?? 0) + step)),
                ),
              ],
            ),
          ],
        ),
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
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          child: SizedBox.square(
            dimension: 56 * scale,
            child: Icon(icon, size: 28 * scale, color: c.label),
          ),
        ),
      ),
    );
  }
}
