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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md, pictures design/freya/progression-2026-12-29: the
// card "daqui pra frente" on the rest screen.

import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/snackbar.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';
import 'package:wger/lamaral/gym_ui/progression/target_rows.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// The card for the gym page [pageKey], or nothing. [padding] goes around it only while it shows.
class FreyaTargetCard extends ConsumerStatefulWidget {
  const FreyaTargetCard(this.pageKey, {super.key, this.padding = EdgeInsets.zero});

  final String pageKey;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<FreyaTargetCard> createState() => _FreyaTargetCardState();
}

class _FreyaTargetCardState extends ConsumerState<FreyaTargetCard> {
  /// A tap is being worked on: the buttons are off, so a double tap does nothing twice.
  bool _busy = false;

  /// "Desfazer" comes up partly under the button just tapped: the second tap of a double tap isn't meant for it.
  Timer? _settling;

  @override
  void dispose() {
    _settling?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function(FreyaProgression p) action) async {
    if (_busy || (_settling?.isActive ?? false)) {
      return;
    }
    setState(() => _busy = true);
    String? message;
    try {
      message = await action(ref.read(freyaProgressionProvider));
    } finally {
      if (mounted) {
        _settling = Timer(const Duration(milliseconds: 500), () {});
        setState(() => _busy = false);
      }
    }
    if (mounted && message != null) {
      showSnackbar(context, message);
    }
  }

  void _say(String text) => unawaited(
    SemanticsService.sendAnnouncement(View.of(context), text, Directionality.of(context)),
  );

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(freyaTargetRowsProvider(widget.pageKey)).value ?? const [];
    if (rows.isEmpty) {
      return const SizedBox.shrink();
    }
    // The name stays off only when the box above already shows this very exercise
    final gym = ref.watch(gymStateProvider);
    final page = gym.getSlotPageByKey(widget.pageKey);
    final next = page == null || page.type == SlotPageType.log
        ? page
        : gym.getNextLogPage(page.pageIndex);
    final many = rows.length > 1 || next?.setConfigData?.exercise.id != rows.first.set.exercise.id;
    return Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          for (final row in rows)
            switch (row) {
              final FreyaOfferRow r => _offer(r, many: many),
              final FreyaTakenRow r => _taken(r, many: many),
              final FreyaProblemRow r => _problem(r),
            },
        ],
      ),
    );
  }

  // --- the three kinds of row --------------------------------------------------------------------------------------

  /// One line for the offer and for what came of it, so nothing moves on a tap.
  Widget _line({
    required IconData icon,
    required Color iconColor,
    required Widget text,
    String? above,
    String? below,
    Widget? end,
    VoidCallback? onTap,
    String? label,
  }) {
    final c = FreyaColors.of(context);
    return Semantics(
      container: true,
      explicitChildNodes: label == null,
      button: onTap != null,
      label: label,
      child: Material(
        color: onTap == null ? c.card : c.fill,
        shape: freyaChamfer(c, cut: freyaCutSmall),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 8, end == null ? 16 : 8, 8),
              child: Row(
                children: [
                  ExcludeSemantics(child: Icon(icon, size: 26, color: iconColor)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ExcludeSemantics(
                      excluding: label != null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (above != null && above.isNotEmpty) _quiet(above),
                          text,
                          if (below != null && below.isNotEmpty) _quiet(below),
                        ],
                      ),
                    ),
                  ),
                  if (end != null) ...[const SizedBox(width: 10), end],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _goalText(String word, String number) {
    final c = FreyaColors.of(context);
    if (freyaBigText(context)) {
      // The number on its own line, a little smaller rather than broken before its unit
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (word.isNotEmpty) _text([(word, false)]),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(number, style: freyaNumberStyle(22, color: c.label)),
          ),
        ],
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          if (word.isNotEmpty) TextSpan(text: '$word  '),
          TextSpan(
            text: number,
            style: freyaNumberStyle(22, color: c.label),
          ),
        ],
      ),
      style: Theme.of(
        context,
      ).textTheme.bodyLarge!.copyWith(color: c.label, fontWeight: FontWeight.w600),
    );
  }

  Widget _offer(FreyaOfferRow row, {required bool many}) {
    final offer = row.offer;
    final next = switch ((offer.reps, offer.weight)) {
      (final reps?, final weight?) => _target(row, reps, weight),
      (final reps?, null) => _reps(reps),
      (_, final weight) => _weight(row, weight!),
    };
    final plan = offer.entries.first;
    final down = offer.weight != null
        ? !offer.heavier && offer.weight != plan.shownWeight
        : (offer.reps ?? 0) < (plan.shownReps ?? 0);
    final verb = down ? 'Baixar' : 'Subir';
    final note = _note(row);
    return _line(
      icon: down ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
      iconColor: FreyaColors.of(context).accentBright,
      above: many ? _name(row) : null,
      text: _goalText('$verb meta para', next),
      below: [if (_load(row) case final load?) 'só a $load', ?note].join(' · '),
      label:
          '$verb meta de ${_name(row)}${row.dropNr == null ? '' : ', ${_load(row)},'} para $next, nas próximas séries e treinos. '
          'Agora é ${_goal(row, plan.shownReps, plan.shownWeight)}.${note == null ? '' : ' $note.'}',
      onTap: _busy
          ? null
          : () => _run((p) async {
              final id = await p.accept(offer, sessionId: row.sessionId);
              if (id == null) {
                return 'A meta não mudou. Tente de novo.';
              }
              unawaited(HapticFeedback.mediumImpact());
              if (mounted) {
                _say('Nova meta: $next');
              }
              return null;
            }),
    );
  }

  /// What the button changes besides the number he sees, or why it isn't the number he did.
  String? _note(FreyaOfferRow row) {
    final offer = row.offer;
    final plan = offer.entries.first;
    final goal = plan.shownReps;
    final next = offer.reps ?? goal;
    if (offer.heavier && next != null && offer.doneReps < next && !plan.repsRange) {
      return next == offer.startReps ? 'mínimo: ${_reps(next)}' : 'com ${_reps(next)}';
    }
    if (offer.reps != null && goal != null && offer.reps! < goal) {
      return null;
    }
    if (offer.reps != null && offer.reps! < offer.doneReps) {
      return 'menor série de hoje';
    }
    final done = offer.doneWeight;
    final step = plan.weightRounding;
    if (offer.weight != null &&
        done != null &&
        step != null &&
        !freyaSameNumber(offer.weight, done)) {
      return 'de ${_num(step)} em ${_weight(row, step)}';
    }
    return null;
  }

  Widget _taken(FreyaTakenRow row, {required bool many}) {
    final c = FreyaColors.of(context);
    final goal = _goal(row, row.set.repetitions, row.set.weight);
    final kept =
        row.delivery == ProgressionDelivery.offline || row.delivery == ProgressionDelivery.waiting;
    return _line(
      icon: Icons.check_rounded,
      iconColor: c.success,
      above: many ? _name(row) : null,
      text: _goalText('Meta', goal),
      below: [
        ?_load(row),
        if (kept)
          'envia depois'
        else if (row.left == 0)
          'nos próximos treinos'
        else if (freyaBigText(context))
          'e próximos'
        else
          'e nos próximos treinos',
      ].join(' · '),
      end: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kept) ...[
            ExcludeSemantics(
              child: Icon(Icons.cloud_off_rounded, size: 22, color: c.secondaryLabel),
            ),
            const SizedBox(width: 10),
          ],
          FreyaSquareButton(
            icon: Icons.undo_rounded,
            tooltip: 'Desfazer',
            onPressed: () => _undo(row.change.id),
          ),
        ],
      ),
    );
  }

  void _undo(String changeId) => _run((p) async {
    if (!await p.undo(changeId)) {
      return 'Não consegui desfazer. Mude a meta na rotina.';
    }
    if (mounted) {
      _say('Desfeito');
    }
    return null;
  });

  Widget _problem(FreyaProblemRow row) {
    final job = row.job;
    final id = row.change.id;
    // Only the numbers this change writes
    num? number(ProgressionField field, num? Function(ProgressionRow r) of) =>
        job.rows.where((r) => r.field == field).map(of).firstOrNull;
    String numbers(num? Function(ProgressionRow r) of) => _target(
      row,
      number(ProgressionField.reps, of),
      number(ProgressionField.weight, of),
    );
    final wanted = numbers((r) => r.newValue);
    Widget button(String label, VoidCallback onPressed) => FreyaSecondaryButton(
      compact: true,
      label: label,
      onPressed: _busy ? null : onPressed,
    );

    if (!job.inConflict) {
      final again = button(
        'Tentar de novo',
        () => _run((p) async {
          await p.retry();
          return p.deliveryOf(id) == ProgressionDelivery.refused ? 'Não deu de novo.' : null;
        }),
      );
      return _trouble(
        row,
        job.undo ? 'Não consegui desfazer' : 'Meta de $wanted não foi salva',
        [
          again,
          if (job.undo)
            button('Manter ${numbers((r) => r.oldValue)}', () => _leave(id))
          else
            button('Desfazer', () => _undo(id)),
        ],
      );
    }
    if (!job.canOverwrite) {
      return _trouble(
        row,
        job.undo
            ? 'O plano mudou. Não consegui desfazer'
            : 'O plano mudou. Meta de $wanted não foi salva',
        [button('OK', () => _dismiss(id))],
      );
    }
    final found = numbers((r) => r.state == RowState.conflict ? r.found : null);
    return _trouble(row, 'A meta mudou em outro lugar', [
      button('Manter $found', () => _dismiss(id)),
      button(
        'Usar $wanted',
        () => _run(
          (p) async => await p.overwriteConflict(id) ? null : 'A meta não mudou. Tente de novo.',
        ),
      ),
    ]);
  }

  /// What went wrong in one line, and the ways out side by side.
  Widget _trouble(FreyaProblemRow row, String what, List<Widget> buttons) => FreyaChamferCard(
    cut: freyaCutSmall,
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Row(
            children: [
              ExcludeSemantics(
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 26,
                  color: FreyaColors.of(context).accentBright,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _quiet([_name(row), ?_load(row)].join(' · ')),
                    _text([(what, true)]),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (freyaBigText(context))
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: buttons,
          )
        else
          Row(spacing: 10, children: [for (final b in buttons) Expanded(child: b)]),
      ],
    ),
  );

  void _dismiss(String changeId) => _run((p) async {
    await p.dismissConflict(changeId);
    return null;
  });

  void _leave(String changeId) => _run((p) async {
    await p.leaveRefusedUndo(changeId);
    return null;
  });

  // --- words -------------------------------------------------------------------------------------------------------

  String _name(FreyaTargetRow row) =>
      row.set.exercise.getTranslation(Localizations.localeOf(context).languageCode).name;

  /// "2ª carga" of a drop-set.
  String? _load(FreyaTargetRow row) => row.dropNr == null ? null : '${row.dropNr}ª carga';

  String _num(num value) => freyaNum(context, value);
  String _unit(FreyaTargetRow row) => row.set.weightUnit?.name ?? 'kg';
  String _reps(num reps) => '${_num(reps)}\u00A0rep.';
  String _weight(FreyaTargetRow row, num weight) => '${_num(weight)}\u00A0${_unit(row)}';

  /// "8 × 62,5 kg", or the one number there is.
  String _target(FreyaTargetRow row, num? reps, num? weight) => reps == null
      ? (weight == null ? '-' : _weight(row, weight))
      : weight == null || weight == 0
      ? _reps(reps)
      : freyaSetText(context, reps, weight, _unit(row))!;

  /// The same for the plan's target, whose reps can be a range: "8–12 × 60 kg".
  String _goal(FreyaTargetRow row, num? reps, num? weight) {
    final goal = _target(row, reps, weight);
    final most = row.set.maxRepetitions;
    return reps == null || most == null || most <= reps
        ? goal
        : goal.replaceFirst(_num(reps), '${_num(reps)}–${_num(most)}');
  }

  Widget _text(List<(String, bool)> parts) => Text.rich(
    TextSpan(
      children: [
        for (final (text, bold) in parts)
          TextSpan(
            text: text,
            style: bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
          ),
      ],
    ),
    style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: FreyaColors.of(context).label),
  );

  Widget _quiet(String text, {bool center = false}) => Text(
    text,
    textAlign: center ? TextAlign.center : TextAlign.start,
    style: Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
  );
}
