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
    final many = rows.length > 1;
    final offers = rows.whereType<FreyaOfferRow>().length;
    return Padding(
      padding: widget.padding,
      child: FreyaChamferCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, row) in rows.indexed) ...[
              if (i > 0) const SizedBox(height: 18),
              ...switch (row) {
                final FreyaOfferRow r => _offer(r, many: many),
                final FreyaTakenRow r => _taken(r, many: many),
                final FreyaProblemRow r => _problem(r),
              },
            ],
            if (offers > 0) ...[
              const SizedBox(height: 8),
              _quiet(
                offers > 1
                    ? 'Se não tocar, vale só para estas séries.'
                    : 'Se não tocar, vale só para esta série.',
                center: true,
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- the three kinds of row --------------------------------------------------------------------------------------

  List<Widget> _offer(FreyaOfferRow row, {required bool many}) {
    final offer = row.offer;
    final plan = offer.entries.first;
    final done = _target(row, offer.doneReps, offer.doneWeight);
    final goal = _goal(row, plan.shownReps, plan.shownWeight);
    final next = switch ((offer.reps, offer.weight)) {
      (final reps?, final weight?) => _target(row, reps, weight),
      (final reps?, null) => _reps(reps),
      (_, final weight) => _weight(row, weight!),
    };
    final drop = row.dropNr == null ? null : 'Na\u00A0${row.dropNr}ª\u00A0carga';
    return [
      if (many) ...[
        _text([(_name(row), true), (': $done', false)]),
        _quiet([?drop, 'Meta $goal'].join(' · ')),
      ] else
        _text([
          (drop == null ? 'Você fez ' : '$drop você fez ', false),
          (done, true),
          ('. A meta é $goal.', false),
        ]),
      const SizedBox(height: 10),
      FreyaSecondaryButton(
        compact: true,
        label: 'Usar $next daqui pra frente',
        onPressed: _busy
            ? null
            : () => _run((p) async {
                final id = await p.accept(offer, sessionId: row.sessionId);
                if (id == null) {
                  return 'Não consegui mudar a meta. Tente de novo.';
                }
                unawaited(HapticFeedback.mediumImpact());
                if (mounted) {
                  _say('Nova meta: $next');
                }
                return null;
              }),
      ),
      if (_note(row) case final note?) ...[const SizedBox(height: 8), _quiet(note, center: true)],
    ];
  }

  /// What the button changes besides the number he sees, or why it isn't the number he did.
  String? _note(FreyaOfferRow row) {
    final offer = row.offer;
    final plan = offer.entries.first;
    final goal = plan.shownReps;
    final next = offer.reps ?? goal;
    if (offer.heavier && next != null && offer.doneReps < next && !plan.repsRange) {
      return next == offer.startReps
          ? 'Você começou este exercício com ${_num(next)}. A meta não desce disso.'
          : 'A meta fica com ${_reps(next)}, como nas outras séries.';
    }
    if (offer.reps != null && goal != null && offer.reps! < goal) {
      return 'As repetições da meta passam de ${_num(goal)} para ${_num(offer.reps!)}.';
    }
    if (offer.reps != null && offer.reps! < offer.doneReps) {
      final loaded = (plan.shownWeight ?? 0) != 0;
      return '${_num(offer.reps!)} é o menor número de repetições de hoje${loaded ? ' com essa carga' : ''}.';
    }
    final done = offer.doneWeight;
    final step = plan.weightRounding;
    if (offer.weight != null &&
        done != null &&
        step != null &&
        !freyaSameNumber(offer.weight, done)) {
      return 'A carga da rotina muda de ${_num(step)} em ${_weight(row, step)}.';
    }
    if (row.others.isNotEmpty && offer.weight != null) {
      final loads = [for (final w in row.others) _num(w)];
      final unit = _unit(row);
      return loads.length == 1
          ? 'A carga de ${loads.single}\u00A0$unit não muda.'
          : 'As cargas de ${loads.take(loads.length - 1).join(', ')} e ${loads.last}\u00A0$unit não mudam.';
    }
    return null;
  }

  List<Widget> _taken(FreyaTakenRow row, {required bool many}) {
    final c = FreyaColors.of(context);
    final goal = _goal(row, row.set.repetitions, row.set.weight);
    final kept =
        row.delivery == ProgressionDelivery.offline || row.delivery == ProgressionDelivery.waiting;
    final when = switch (row.left) {
      0 when many => 'A partir do próximo treino.',
      0 => '${_name(row)}, a partir do próximo treino.',
      1 => 'Na série que falta e nos próximos treinos.',
      final n => 'Nas $n séries que faltam e nos próximos treinos.',
    };
    final detail = switch (row.delivery) {
      ProgressionDelivery.offline =>
        'Guardada no iPhone. Vai para a rotina quando a internet voltar.',
      ProgressionDelivery.waiting =>
        'Guardada no iPhone. O servidor não respondeu, tento de novo sozinha.',
      _ => when,
    };
    return [
      MergeSemantics(
        child: Row(
          children: [
            ExcludeSemantics(child: Icon(Icons.check_rounded, size: 28, color: c.success)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (many) _quiet(_name(row)),
                  _text([('Nova meta: $goal', true)]),
                  const SizedBox(height: 2),
                  _quiet(detail),
                ],
              ),
            ),
            if (kept) ...[
              const SizedBox(width: 8),
              ExcludeSemantics(
                child: Icon(Icons.cloud_off_rounded, size: 22, color: c.secondaryLabel),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      FreyaSecondaryButton(
        compact: true,
        label: 'Desfazer',
        onPressed: _busy ? null : () => _undo(row.change.id),
      ),
    ];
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

  List<Widget> _problem(FreyaProblemRow row) {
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

    if (!job.inConflict) {
      return [
        _text([
          (_name(row), true),
          (
            job.undo
                ? ': o servidor recusou voltar a meta para $wanted.'
                : ': o servidor recusou a nova meta de $wanted. Ela está só neste iPhone.',
            false,
          ),
        ]),
        const SizedBox(height: 10),
        FreyaSecondaryButton(
          compact: true,
          label: 'Tentar de novo',
          onPressed: _busy
              ? null
              : () => _run((p) async {
                  await p.retry();
                  return p.deliveryOf(id) == ProgressionDelivery.refused
                      ? 'O servidor recusou de novo.'
                      : null;
                }),
        ),
        if (job.undo)
          _link('Deixar ${numbers((r) => r.oldValue)}', () => _leave(id))
        else
          _link('Desfazer', () => _undo(id)),
      ];
    }

    if (!job.canOverwrite) {
      return [
        _text([
          (_name(row), true),
          (': o plano mudou em outro lugar. Não troquei a meta para $wanted.', false),
        ]),
        const SizedBox(height: 10),
        FreyaSecondaryButton(
          compact: true,
          label: 'Entendi',
          onPressed: _busy ? null : () => _dismiss(id),
        ),
      ];
    }
    final found = numbers((r) => r.state == RowState.conflict ? r.found : null);
    return [
      _text([
        (_name(row), true),
        (': a meta já tinha mudado para ', false),
        (found, true),
        (job.undo ? '. Não voltei para $wanted.' : '. Não troquei por $wanted.', false),
      ]),
      const SizedBox(height: 10),
      FreyaSecondaryButton(
        compact: true,
        label: job.undo ? 'Voltar para $wanted mesmo assim' : 'Usar $wanted mesmo assim',
        onPressed: _busy
            ? null
            : () => _run(
                (p) async => await p.overwriteConflict(id)
                    ? null
                    : 'Não consegui mudar a meta. Tente de novo.',
              ),
      ),
      _link('Deixar $found', () => _dismiss(id)),
    ];
  }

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

  String _num(num value) => freyaNum(context, value);
  String _unit(FreyaTargetRow row) => row.set.weightUnit?.name ?? 'kg';
  String _reps(num reps) => '${_num(reps)}\u00A0${reps == 1 ? 'repetição' : 'repetições'}';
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

  Widget _link(String label, VoidCallback onPressed) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: FreyaColors.of(context).label,
      minimumSize: const Size(44, 44),
    ),
    onPressed: _busy ? null : onPressed,
    child: Text(label),
  );
}
