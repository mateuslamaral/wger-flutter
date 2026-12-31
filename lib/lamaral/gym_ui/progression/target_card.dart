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
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';
import 'package:wger/lamaral/gym_ui/progression/target_rows.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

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

  /// [action] returns what went wrong. It gets the texts: the page can be gone when it ends.
  Future<void> _run(Future<String?> Function(FreyaProgression p, FreyaTexts t) action) async {
    if (_busy || (_settling?.isActive ?? false)) {
      return;
    }
    setState(() => _busy = true);
    String? message;
    try {
      message = await action(ref.read(freyaProgressionProvider), FreyaTexts.of(context));
    } finally {
      if (mounted) {
        _settling = Timer(const Duration(milliseconds: 500), () {});
        setState(() => _busy = false);
      }
    }
    if (mounted && message != null) {
      showFreyaToast(context, message, worked: false);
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

  /// The offer and what came of it, in one place: an icon and the number. With several, the names stand before them.
  Widget _line({
    required IconData icon,
    required Color iconColor,
    required String number,
    String? words,
    String? name,
    Widget? end,
    VoidCallback? onTap,
    String? label,
    String? spokenNumber,
  }) {
    final c = FreyaColors.of(context);
    final big = freyaBigText(context);
    final value = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FreyaIcon(icon, size: 26, color: iconColor),
        const SizedBox(width: 8),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: words == null
                ? Text(
                    number,
                    semanticsLabel: spokenNumber,
                    style: freyaNumberStyle(24, color: c.label),
                  )
                : Flex(
                    // Large text puts the number under the words, so neither gets small
                    direction: big ? Axis.vertical : Axis.horizontal,
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: big ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                    children: [
                      Text(
                        '$words:',
                        style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: c.label),
                      ),
                      const SizedBox(width: 6),
                      Text(number, style: freyaNumberStyle(24, color: c.label)),
                    ],
                  ),
          ),
        ),
      ],
    );
    final title = name == null ? null : _quiet(name);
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
            // As high as with the undo button, so nothing moves on a tap
            constraints: BoxConstraints(
              minHeight: 16 + 44 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  // As wide as the button at the end, so the number stays in the middle and doesn't move on a tap
                  if (name == null && words == null)
                    const SizedBox(width: 48)
                  else
                    const SizedBox(width: 8),
                  Expanded(
                    child: ExcludeSemantics(
                      excluding: label != null,
                      child: title == null
                          ? Center(child: value)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [title, value],
                            ),
                    ),
                  ),
                  if (end != null)
                    Padding(padding: const EdgeInsets.only(left: 8), child: end)
                  else
                    SizedBox(width: name == null && words == null ? 48 : 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _offer(FreyaOfferRow row, {required bool many}) {
    final t = FreyaTexts.of(context);
    final offer = row.offer;
    final next = switch ((offer.reps, offer.weight)) {
      (final reps?, final weight?) => _target(row, reps, weight),
      (final reps?, null) => _num(reps),
      (_, final weight) => _weight(row, weight!),
    };
    final plan = offer.entries.first;
    final down = offer.weight != null
        ? !offer.heavier && offer.weight != plan.shownWeight
        : (offer.reps ?? 0) < (plan.shownReps ?? 0);
    final words = t.update(reps: offer.reps != null, weight: offer.weight != null);
    // A drop-set has several loads: the old number says which one
    final from = row.dropNr == null
        ? ''
        : _from(
            reps: offer.reps == null ? null : plan.shownReps,
            weight: offer.weight == null ? null : plan.shownWeight,
          );
    return _line(
      icon: down ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
      iconColor: FreyaColors.of(context).accentBright,
      name: many ? _name(row) : null,
      words: words,
      number: '$from$next',
      label: [
        '$words: $next',
        _spokenName(row),
        [
          t.updateReach,
          t.updateNow(_goal(row, plan.shownReps, plan.shownWeight)),
          ?_note(row),
        ].join(' '),
      ].join('. '),
      onTap: _busy
          ? null
          : () => _run((p, t) async {
              final id = await p.accept(offer, sessionId: row.sessionId);
              if (id == null) {
                return t.notUpdatedTryAgain;
              }
              unawaited(HapticFeedback.mediumImpact());
              if (mounted) {
                _say('${t.planChanged}: $next');
              }
              return null;
            }),
    );
  }

  /// "25 → ", or "8 × 25 → " when both change.
  String _from({num? reps, num? weight}) =>
      '${[?reps, ?weight].map(_num).join('\u00A0×\u00A0')} → ';

  /// What the button changes besides the number on it, or why that isn't the number done.
  String? _note(FreyaOfferRow row) {
    final t = FreyaTexts.of(context);
    final offer = row.offer;
    final plan = offer.entries.first;
    final goal = plan.shownReps;
    final next = offer.reps ?? goal;
    if (offer.heavier && next != null && offer.doneReps < next && !plan.repsRange) {
      return next == offer.startReps ? t.updateMinimum(_reps(next)) : t.updateWithReps(_reps(next));
    }
    if (offer.reps != null && goal != null && offer.reps! < goal) {
      return null;
    }
    if (offer.reps != null && offer.reps! < offer.doneReps) {
      return t.updateLowest;
    }
    final done = offer.doneWeight;
    final step = plan.weightRounding;
    if (offer.weight != null &&
        done != null &&
        step != null &&
        !freyaSameNumber(offer.weight, done)) {
      return t.updateSteps(_num(step), _weight(row, step));
    }
    return null;
  }

  Widget _taken(FreyaTakenRow row, {required bool many}) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final now = row.change.now, was = row.change.replaced;
    final weight = now.weight == was.weight ? null : now.weight;
    final reps = now.reps == was.reps ? null : now.reps;
    final kept =
        row.delivery == ProgressionDelivery.offline || row.delivery == ProgressionDelivery.waiting;
    final next = reps != null && weight != null
        ? _target(row, reps, weight)
        : reps != null
        ? _reps(reps)
        : _weight(row, weight ?? now.weight ?? 0);
    return _line(
      icon: Icons.check_rounded,
      iconColor: c.success,
      name: many ? _name(row) : null,
      number:
          '${row.dropNr == null ? '' : _from(
                  reps: reps == null ? null : was.reps,
                  weight: weight == null ? null : was.weight,
                )}$next',
      spokenNumber: [
        '${t.planChanged}: $next',
        if (row.dropNr case final nr?) t.dropLoad(nr),
        t.updateReach,
      ].join('. '),
      end: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kept) ...[
            FreyaIcon(
              Icons.cloud_off_rounded,
              size: 22,
              color: c.secondaryLabel,
              semanticLabel: t.sendsLater,
            ),
            const SizedBox(width: 10),
          ],
          FreyaSquareButton(
            icon: Icons.undo_rounded,
            tooltip: t.undo,
            onPressed: () => _undo(row.change.id),
          ),
        ],
      ),
    );
  }

  void _undo(String changeId) => _run((p, t) async {
    if (!await p.undo(changeId)) {
      return t.notUndoneInRoutine;
    }
    if (mounted) {
      _say(t.undone);
    }
    return null;
  });

  Widget _problem(FreyaProblemRow row) {
    final t = FreyaTexts.of(context);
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
    final reps = job.rows.any((r) => r.field == ProgressionField.reps);
    final weight = job.rows.any((r) => r.field == ProgressionField.weight);
    final failed = t.notUpdated(reps: reps, weight: weight);
    Widget button(String label, VoidCallback onPressed, [IconData? icon]) => FreyaSecondaryButton(
      compact: true,
      icon: icon,
      iconOnly: icon == Icons.check_rounded,
      label: label,
      onPressed: _busy ? null : onPressed,
    );

    if (!job.inConflict) {
      final again = button(
        t.resend,
        () => _run((p, t) async {
          await p.retry();
          return p.deliveryOf(id) == ProgressionDelivery.refused ? t.failedAgain : null;
        }),
        Icons.refresh_rounded,
      );
      return _trouble(
        row,
        job.undo ? t.notUndone : '$failed: $wanted',
        [
          again,
          if (job.undo)
            button(
              t.keep(numbers((r) => r.oldValue)),
              () => _leave(id),
            )
          else
            button(t.undo, () => _undo(id), Icons.undo_rounded),
        ],
      );
    }
    if (!job.canOverwrite) {
      return _trouble(
        row,
        job.undo ? '${t.routineChanged} ${t.notUndone}' : '${t.routineChanged} $failed: $wanted',
        [button(FreyaTexts.ok, () => _dismiss(id), Icons.check_rounded)],
      );
    }
    final found = numbers((r) => r.state == RowState.conflict ? r.found : null);
    return _trouble(row, t.changedElsewhere(reps: reps, weight: weight), [
      button(t.keep(found), () => _dismiss(id)),
      button(
        t.use(wanted),
        () => _run(
          (p, t) async => await p.overwriteConflict(id) ? null : t.notUpdatedTryAgain,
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
                child: FreyaIcon(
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
                    _quiet(_name(row), spoken: _spokenName(row)),
                    Text(
                      what,
                      style: Theme.of(context).textTheme.bodyLarge!.copyWith(
                        color: FreyaColors.of(context).label,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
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

  void _dismiss(String changeId) => _run((p, t) async {
    await p.dismissConflict(changeId);
    return null;
  });

  void _leave(String changeId) => _run((p, t) async {
    await p.leaveRefusedUndo(changeId);
    return null;
  });

  // --- words -------------------------------------------------------------------------------------------------------

  String _name(FreyaTargetRow row) =>
      row.set.exercise.getTranslation(Localizations.localeOf(context).languageCode).name;

  /// A drop-set's load has no name on screen, only its number.
  String _spokenName(FreyaTargetRow row) => [
    _name(row),
    if (row.dropNr case final nr?) FreyaTexts.of(context).dropLoad(nr),
  ].join(', ');

  String _num(num value) => freyaNum(context, value);
  String _unit(FreyaTargetRow row) => row.set.weightUnit?.name ?? FreyaTexts.kg;
  String _reps(num reps) => FreyaTexts.reps(reps, _num(reps));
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

  Widget _quiet(String text, {String? spoken}) => Text(
    text,
    semanticsLabel: spoken,
    style: Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(color: FreyaColors.of(context).secondaryLabel),
  );
}
