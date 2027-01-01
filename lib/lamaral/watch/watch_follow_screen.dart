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

// Freya (lamaral fork) — step 5 (tool/lamaral/watch/STEP5-PLAN.md §4): gym mode while the phone follows a workout
// started on the watch. It shows the watch's `live` and sends the phone's taps as numbered commands; it writes
// nothing and raises no alert (no notification or Live Activity: the watch has the workout and its alarm). Like gym
// mode, which vibrates once its set is saved, it vibrates once the watch has logged the set (applied, not just sent).

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/plate_weights.dart';
import 'package:wger/features/routines/providers/workout_logs_notifier.dart';
import 'package:wger/features/routines/validators.dart';
import 'package:wger/features/routines/widgets/gym_mode/log_page.dart' show LogsPlatesWidget;
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/freya_past_logs_card.dart';
import 'package:wger/lamaral/gym_ui/freya_rest_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rir_picker.dart';
import 'package:wger/lamaral/gym_ui/freya_stepper_tile.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';
import 'package:wger/lamaral/watch/gym_link.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/strings.dart';
import 'package:wger/lamaral/watch/watch_follow.dart';

/// Gym mode's pages ([child]), or the follower while the phone follows the watch's own workout.
Widget freyaWatchFollowOr(Widget child) => _WatchFollowOr(child: child);

class _WatchFollowOr extends ConsumerWidget {
  const _WatchFollowOr({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(watchFollowProvider.select((f) => f != null)) ? const WatchFollowScreen() : child;
}

/// How often the follower asks the watch while it shows and the app is in front (§2.7).
const watchFollowAskEvery = Duration(seconds: 3);

/// The rest's added time, as on the watch and gym mode's rest page.
const _restExtension = Duration(seconds: 30);

class WatchFollowScreen extends ConsumerStatefulWidget {
  const WatchFollowScreen({super.key});

  @override
  ConsumerState<WatchFollowScreen> createState() => _WatchFollowScreenState();
}

/// What the phone's own plan knows about the watch's set (same routine and day): its exercise, the set's keys of
/// the same slot entry (the diamonds, in order), its planned numbers and its repetition unit (a timed set).
typedef _PlanSet = ({
  String? name,
  List<String> keys,
  String? target,
  String? repUnit,
  int repUnitId,
  bool usesRir,
  num repStep,
  num weightStep,
  String? typeLabel,
  String comment,
  Exercise? exercise,
});

class _WatchFollowScreenState extends ConsumerState<WatchFollowScreen> with WidgetsBindingObserver {
  Timer? _ask;
  Timer? _tick;
  bool _front = true;

  /// The set the numbers below were seeded for (its key), the numbers as the phone shows them, and whether they were
  /// edited here: until then a new draft of the same set from the watch replaces them.
  String? _seededFor;
  bool _edited = false;
  WatchLinkValues _values = const WatchLinkValues(reps: null, weight: null, rir: null);

  WatchFollowNotifier get _follow => ref.read(watchFollowProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Asked at once, then every 3 s while in front (§2.7).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_follow.ask());
      }
    });
    _ask = Timer.periodic(watchFollowAskEvery, (_) {
      if (_front) {
        unawaited(_follow.ask());
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {}); // the elapsed time and the rest's countdown
      }
    });
    // The watch's workout ended: gym mode closes by itself, as with the live link; only a set that wasn't logged
    // is said (a toast that stays after gym mode leaves).
    ref.listenManual(watchFollowProvider, (prev, next) {
      if (next != null && next.ended && !(prev?.ended ?? false)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _closeEnded(next));
      }
    }, fireImmediately: true);
  }

  void _closeEnded(WatchFollow f) {
    if (!mounted) {
      return;
    }
    if (f.notice == WatchFollowNotice.lastSetNotLogged) {
      showFreyaToast(context, watchLeadsLastSetNotLogged(FreyaTexts.of(context).pt), worked: false);
    }
    ref.read(freyaGymLinkProvider).closeWatchFollow();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _front = state == AppLifecycleState.resumed;
    if (_front) {
      unawaited(_follow.ask());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ask?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  /// The watch's draft for the set on screen, until the phone edits it; a new set starts from its draft again. Not
  /// while a command is in flight or unsent: a retry sends the numbers on screen as they were.
  void _seed(WatchFollow f) {
    final live = f.live;
    if (_seededFor != live.setKey) {
      _seededFor = live.setKey;
      _edited = false;
      _values = live.draft ?? const WatchLinkValues(reps: null, weight: null, rir: null);
      _follow.holding(false);
      return;
    }
    final draft = live.draft;
    if (!_edited && draft != null && !f.sending && f.unsent == null) {
      _values = draft;
    }
  }

  /// An edit for the set [setKey] was on screen for (the keypad waits for OK): dropped when the watch has moved on to
  /// another set meanwhile, or the page is gone, so a number never lands in the wrong set; and while the buttons are
  /// off (a set in flight or waiting on "Tentar de novo", the watch out of reach), so the numbers on screen are the
  /// ones a retry sends.
  void _editFor(String setKey, WatchLinkValues Function() next) {
    if (!mounted || _seededFor != setKey || !(ref.read(watchFollowProvider)?.canAct ?? false)) {
      return;
    }
    _edit(next());
  }

  void _edit(WatchLinkValues v) {
    setState(() {
      _values = v;
      _edited = true;
    });
    _follow.holding(true);
  }

  /// The X: gym mode closes and the phone is free again (gym_link); the watch's workout goes on. A set the watch
  /// never got is said first.
  Future<void> _close(WatchFollow f) async {
    if (f.unsent?.op == WatchLinkOp.log) {
      final pt = FreyaTexts.of(context).pt;
      final t = FreyaTexts.of(context);
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(watchLeadsLastSetNotLogged(pt)),
          content: Text(watchLeadsCloseUnsent(pt)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(watchLeadsCancel(pt)),
            ),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t.close)),
          ],
        ),
      );
      if (!mounted || !(sure ?? false)) {
        return;
      }
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _menu(WatchFollow f) async {
    final pt = FreyaTexts.of(context).pt;
    // Gym mode's menu dialog (its card, the close tile, the end button with the flag); its exercise list, swap and
    // add stay out: the watch picks the set, and the link has no command for them.
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = FreyaColors.of(ctx);
        final t = FreyaTexts.of(ctx);
        final close = FreyaIconTile(
          icon: Icons.keyboard_arrow_down_rounded,
          label: t.close,
          onPressed: () => Navigator.of(ctx).pop(),
        );
        final end = FreyaSecondaryButton(
          icon: Icons.sports_score_rounded,
          label: watchLeadsEnd(pt),
          onPressed: () => Navigator.of(ctx).pop('end'),
        );
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
          backgroundColor: c.card,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FreyaSecondaryButton(
                  icon: f.live.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  label: f.live.paused ? watchLeadsResume(pt) : watchLeadsPause(pt),
                  onPressed: () => Navigator.of(ctx).pop('pause'),
                ),
                const SizedBox(height: 10),
                if (freyaBigText(ctx)) ...[
                  end,
                  const SizedBox(height: 12),
                  close,
                ] else
                  Row(
                    spacing: 12,
                    children: [
                      close,
                      Expanded(child: end),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || choice == null) {
      return;
    }
    if (choice == 'pause') {
      return _follow.pause(!f.live.paused);
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(watchLeadsEndTitle(pt)),
        content: Text(watchLeadsEndBody(pt)),
        actions: [
          // "Voltar", not "Cancelar" (which can read as cancelling the workout): the word of both apps.
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(watchLeadsBack(pt)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(watchLeadsEnd(pt)),
          ),
        ],
      ),
    );
    if (mounted && (sure ?? false)) {
      await _follow.end();
    }
  }

  /// Every set of the watch's day in the phone's plan, or null when gym mode here isn't on that routine day.
  List<String>? _dayKeys(WatchLinkLive live) {
    final s = ref.read(gymStateProvider);
    if (!s.isInitialized || s.routine.id != live.routineId || s.dayId != live.dayId) {
      return null;
    }
    return freyaLinkPlan(s).keys.toList();
  }

  /// The phone's plan for the watch's set [setKey], when gym mode holds the same routine's day.
  _PlanSet? _planSet(WatchLinkLive live, String setKey) {
    final s = ref.read(gymStateProvider);
    if (!s.isInitialized || s.routine.id != live.routineId || s.dayId != live.dayId) {
      return null;
    }
    final entry = setKey.split(':').first;
    final keys = freyaLinkPlan(s).keys.where((k) => k.split(':').first == entry).toList()
      ..sort((a, b) => _setNumber(a).compareTo(_setNumber(b)));
    final pageKey = watchLinkPageKey(setKey);
    final data = pageKey == null ? null : s.getSlotPageByKey(pageKey)?.setConfigData;
    final lang = Localizations.localeOf(context).languageCode;
    return (
      name: data?.exercise.getTranslation(lang).name,
      keys: keys,
      target: data == null
          ? null
          : freyaSetText(
                  context,
                  data.repetitions,
                  data.weight,
                  data.weightUnit?.name,
                  repUnit: freyaRepUnit(data.repetitionsUnit),
                ) ??
                data.textRepr,
      repUnit: data == null ? null : freyaRepUnit(data.repetitionsUnit),
      // The unit shown (its name above), as the past set's line shows its own
      repUnitId: data?.repetitionsUnit?.id ?? data?.repetitionsUnitId ?? REP_UNIT_REPETITIONS_ID,
      usesRir: data?.rir != null,
      // Gym mode's steps (its log page): the plan's rounding, else 1 and 1.25.
      repStep: data?.repetitionsRounding ?? 1,
      weightStep: data?.weightRounding ?? 1.25,
      typeLabel: data == null || data.type == SlotEntryType.normal ? null : data.type.typeLabel,
      comment: data?.comment ?? '',
      exercise: data?.exercise,
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(watchFollowProvider);
    // The phone's plan for the diamonds; its day is set only once gym mode is initialized.
    ref.watch(gymStateProvider.select((s) => s.isInitialized ? s.dayId : null));
    if (f == null) {
      return const SizedBox.shrink();
    }
    final t = FreyaTexts.of(context);
    final pt = t.pt;
    final c = FreyaColors.of(context);
    final live = f.live;
    final now = clock.now();
    final start = DateTime.fromMillisecondsSinceEpoch(live.workoutStart, isUtc: true);
    final elapsed = now.difference(start);
    final shown = elapsed.isNegative ? Duration.zero : elapsed;

    // The workout time only where gym mode shows it (its setting).
    final showTime = ref.watch(gymStateProvider.select((s) => s.showWorkoutDuration));
    final bar = FreyaTopBar(
      elapsed: showTime ? _clock(shown) : null,
      elapsedLabel: t.elapsed(shown.inMinutes),
      // Out of reach: struck through, as gym mode's sign when the watch isn't with the workout.
      status: f.reachable ? Icons.watch_rounded : Icons.watch_off_outlined,
      statusColor: f.reachable ? c.accentBright : c.secondaryLabel,
      statusLabel: f.reachable ? watchLeadsSign(pt) : watchLeadsOutOfReach(pt),
      actions: [
        FreyaSquareButton(
          icon: Icons.more_horiz_rounded,
          tooltip: t.menu,
          onPressed: f.canAct ? () => _menu(f) : null,
        ),
        FreyaSquareButton(
          icon: Icons.close_rounded,
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => _close(f),
        ),
      ],
    );

    _seed(f);
    final rest = live.rest;
    final restLeft = rest == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(rest.endsAt, isUtc: true).difference(now);
    final unsent = f.unsent;
    final banners = [
      if (!f.led) _Banner(text: watchLeadsReadOnly(pt), icon: Icons.system_update_rounded),
      if (f.notice == WatchFollowNotice.notSent)
        _Banner(
          text: watchLeadsNotSent(pt),
          icon: Icons.sync_problem_rounded,
          actions: [
            if (!f.sending && unsent != null && unsent.op != WatchLinkOp.log)
              (label: watchLeadsDrop(pt), onPressed: _follow.drop),
            if (!f.sending) (label: t.tryAgain, onPressed: _follow.retry),
          ],
        )
      else if (!f.reachable)
        _Banner(text: watchLeadsOutOfReach(pt), icon: Icons.watch_off_outlined),
      if (f.notice == WatchFollowNotice.lastSetNotLogged)
        _Banner(text: watchLeadsLastSetNotLogged(pt), icon: Icons.error_outline_rounded),
      if (live.paused) _Banner(text: watchLeadsPaused(pt), icon: Icons.pause_rounded),
    ];

    final setKey = live.setKey;
    final plan = setKey == null ? null : _planSet(live, setKey);

    // The watch keeps its rest until ▶ is tapped there (or here): over, it waits on "Começar", as gym mode's rest page.
    if (rest != null && restLeft != null) {
      return _restPage(c, f, rest, restLeft, bar, banners, plan);
    }

    // After the last set, or the watch asking "end?": the one thing left is to end it, at once (no second
    // question). The watch sends no set key in either, so "all sets done" only when the phone's plan shows every
    // set done; otherwise it is the watch's question.
    if (setKey == null || live.phase == WatchLinkPhase.endPrompt) {
      final day = _dayKeys(live);
      final allDone = day != null && day.isNotEmpty && day.every(live.done.contains);
      return _page(
        c,
        key: 'all-done',
        bar: bar,
        title: allDone ? watchLeadsAllDone(pt) : watchLeadsEndTitle(pt),
        children: banners,
        button: FreyaPrimaryButton(
          key: const ValueKey('watch-follow-end'),
          onPressed: f.canAct ? _follow.end : null,
          label: watchLeadsEnd(pt),
        ),
      );
    }

    final lb = _values.weightUnit == 2;
    final n = _setNumber(setKey);
    final keys = plan?.keys ?? const <String>[];
    final i18n = AppLocalizations.of(context);
    final repUnit = plan?.repUnit;
    // The plan's exercise, when it is the one the watch shows (the names match; a swap on the watch shows another).
    final planned = plan?.exercise;
    final own = planned != null && live.exercise != null && live.exercise == plan?.name
        ? planned
        : null;
    return _page(
      c,
      key: 'set',
      bar: bar,
      // The watch's exercise (plan §2.8): a swapped exercise or an older copy on the watch is logged to that one.
      title: live.exercise ?? plan?.name ?? t.workout,
      children: [
        // Which set it is, as gym mode's log page: the diamonds and "3/4" (the total from the phone's plan); as its
        // header, no larger than 1.6x.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.6,
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 20,
            runSpacing: 8,
            children: [
              Semantics(
                label: keys.isEmpty ? '$n' : i18n.workoutNotificationSetOf(n, keys.length),
                excludeSemantics: true,
                child: Row(
                  key: const ValueKey('watch-follow-set-of'),
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    if (keys.length <= 6)
                      for (final k in keys)
                        FreyaSetDot(done: live.done.contains(k), current: k == setKey),
                    Text(
                      keys.isEmpty ? '$n' : '$n/${keys.length}',
                      style: freyaNumberStyle(
                        17,
                        color: c.secondaryLabel,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              // The plan's set and its type ("(DROPSET)"), as gym mode's log page.
              if (plan?.target case final target?)
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: target,
                        semanticsLabel: t.plannedSet(target),
                        style: freyaNumberStyle(17, color: c.label, weight: FontWeight.w600),
                      ),
                      if (plan?.typeLabel case final type?) TextSpan(text: type),
                    ],
                  ),
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
                ),
            ],
          ),
        ),
        // Gym mode's header spacing (its log page): 4 before the comment, 10 before the plates, 24 before the numbers.
        if (plan != null && plan.comment.isNotEmpty) ...[
          const SizedBox(height: 4),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.6,
            child: Text(
              plan.comment,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
            ),
          ),
        ],
        if (own != null && own.showPlateCalculator) ...[
          const SizedBox(height: 10),
          // In gym mode's header, no larger than 1.6x
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.6,
            child: Align(alignment: AlignmentDirectional.centerStart, child: _plates(c)),
          ),
        ],
        const SizedBox(height: 24),
        ...banners,
        // Gym mode's tiles: tap the number to type it, − / + by the plan's steps.
        _pair(
          FreyaStepperTile(
            label: repUnit ?? i18n.repetitions,
            short: repUnit ?? FreyaTexts.repsShort,
            value: _values.reps,
            step: plan?.repStep ?? 1,
            unitForSpeech: repUnit ?? t.repetitions,
            enabled: f.canAct,
            onChanged: (v) => _editFor(setKey, () => _with(reps: v)),
          ),
          FreyaStepperTile(
            label: '${i18n.weight} (${lb ? FreyaTexts.lb : FreyaTexts.kg})',
            short: lb ? FreyaTexts.lb : FreyaTexts.kg,
            value: _values.weight,
            step: plan?.weightStep ?? 1.25,
            unitForSpeech: lb ? t.pounds : t.kilos,
            enabled: f.canAct,
            onChanged: (v) => _editFor(setKey, () => _with(weight: v)),
          ),
        ),
        const SizedBox(height: 16),
        // Gym mode's RiR control (one tap sets, a second clears, +½).
        FreyaRirPicker(
          // A new set starts closed ("+ RiR"), also when no rest comes between
          key: ValueKey('watch-follow-rir-$setKey'),
          value: _values.rir,
          planned: plan?.usesRir ?? false,
          enabled: f.canAct,
          onChanged: (v) => _editFor(setKey, () => _with(rir: () => v)),
        ),
        // Gym mode's "Última vez", for the plan's exercise only: after a swap on the watch it would be another's.
        if (own != null) ...[
          const SizedBox(height: 16),
          _pastLogs(f, setKey, own, plan?.repUnitId ?? REP_UNIT_REPETITIONS_ID),
        ],
      ],
      // Gym mode's check button; VoiceOver reads "Registrar série".
      button: FreyaPrimaryButton(
        key: const ValueKey('watch-follow-log'),
        onPressed: f.canAct && live.canLog ? () => _log(setKey) : null,
        icon: Icons.check_rounded,
        iconOnly: true,
        label: t.saveSet,
      ),
    );
  }

  /// Gym mode's rest page for the watch's rest: no visible title (the top bar says "Descanso"), the ring over its rune
  /// pattern at 40 % of the free height, "A seguir" below; +30 s and ▶▶ at 2:3, one above the other with large text;
  /// over: a green ring and ▶ "Começar série".
  Widget _restPage(
    FreyaColors c,
    WatchFollow f,
    WatchLinkRest rest,
    Duration restLeft,
    Widget bar,
    List<Widget> banners,
    _PlanSet? plan,
  ) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final live = f.live;
    final setKey = live.setKey;
    final over = restLeft.inSeconds <= 0;
    final left = over ? 0 : restLeft.inSeconds;
    final progress = over || rest.total <= 0 ? 1.0 : (1 - left / rest.total).clamp(0.0, 1.0);
    final time = _clock(Duration(seconds: left));
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    final screen = MediaQuery.sizeOf(context);
    final bigText = _bigText(context);
    final size = bigText
        ? math.min(screen.width - 120, screen.height * 0.3)
        : math.min(300.0 * (1 + (textScale - 1) * 0.35), screen.width - 56);
    final upNext = setKey == null
        ? null
        : FreyaUpNextCard(
            name: live.exercise ?? plan?.name ?? t.workout,
            setNumber: _setNumber(setKey),
            sets: [for (final k in plan?.keys ?? const <String>[]) live.done.contains(k)],
            current: plan?.keys.indexOf(setKey) ?? -1,
            setText: plan?.target,
          );
    final extend = FreyaSecondaryButton(
      onPressed: f.canAct ? _follow.addRest : null,
      label: i18n.workoutNotificationExtendRest(_restExtension.inSeconds),
      spoken: t.moreSeconds(_restExtension.inSeconds),
    );
    final skip = over
        ? FreyaPrimaryButton(
            onPressed: f.canAct ? _follow.skipRest : null,
            label: t.startSet,
            iconOnly: true,
            icon: Icons.play_arrow_rounded,
            color: c.success,
            foregroundColor: c.onSuccess,
          )
        : FreyaPrimaryButton(
            onPressed: f.canAct ? _follow.skipRest : null,
            label: t.skipRest,
            iconOnly: true,
            icon: Icons.fast_forward_rounded,
          );
    return ColoredBox(
      key: const ValueKey('watch-follow-rest'),
      color: c.groupedBackground,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, label: t.rest, child: bar),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  const gap = 32.0;
                  final cards = upNext == null ? 0.0 : 120 * textScale;
                  // Banners (out of reach, paused, …) come first; the ring then starts below them.
                  final topGap = banners.isEmpty
                      ? math.max(12.0, (box.maxHeight - size - gap - cards) * 0.4)
                      : 12.0;
                  return FreyaScrollMore(
                    child: Stack(
                      children: [
                        if (banners.isEmpty)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: 0,
                            height: topGap + size + 24,
                            child: FreyaRunePattern(
                              focus: Offset(box.maxWidth / 2, topGap + size / 2),
                              radius: size / 2,
                            ),
                          ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(20, topGap, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ...banners,
                              Center(
                                child: FreyaRestRing(
                                  size: size,
                                  progress: progress,
                                  over: over,
                                  time: time,
                                  label: over ? t.restOver : t.restLeft(time),
                                ),
                              ),
                              const SizedBox(height: gap),
                              ?upNext,
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const FreyaToastFloor(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: bigText || over
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        skip,
                        if (!over) ...[const SizedBox(height: 12), extend],
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(flex: 2, child: extend),
                        const SizedBox(width: 12),
                        Expanded(flex: 3, child: skip),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Gym mode's checks before a set is saved (its log page): a wrong number is said, nothing is sent.
  Future<void> _log(String setKey) async {
    final error = validateWorkoutLogCrossField(
      repetitions: _values.reps,
      weight: _values.weight,
      i18n: AppLocalizations.of(context),
    );
    if (error != null) {
      showFreyaToast(context, error, worked: false);
      return;
    }
    // As gym mode, which vibrates once the set is saved: once the watch has logged it, not for "não registrada" or
    // "não enviado".
    if (await _follow.log(setKey, _values) == WatchSettle.applied) {
      HapticFeedback.mediumImpact();
    }
  }

  /// Gym mode's plates button (its log page): the plates for the weight on screen.
  Widget _plates(FreyaColors c) => ActionChip(
    tooltip: FreyaTexts.of(context).plates,
    label: FreyaIcon(Icons.album_outlined, size: 20, color: c.label),
    onPressed: () {
      final w = _values.weight;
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
  );

  /// Gym mode's "Última vez" for [exercise] in the watch's routine; a tapped set fills the numbers of the set on
  /// screen. Its weight only in the watch's unit (the watch refuses a set in another one), its reps only in the set's
  /// unit [repUnitId] (30 seconds aren't 30 reps). Off while the buttons are.
  Widget _pastLogs(WatchFollow f, String setKey, Exercise exercise, int repUnitId) {
    final live = f.live;
    final s = ref.watch(gymStateProvider);
    final past = ref.watch(
      pastExerciseLogsProvider(
        routineId: live.routineId,
        exerciseId: exercise.id,
        weeksBack: s.logScopeWeeks,
        distinct: s.showDistinctLogs,
      ),
    );
    final logs = [...?past.value]..sort((a, b) => b.date.compareTo(a.date));
    if (logs.isEmpty) {
      return const SizedBox.shrink();
    }
    return FreyaPastLogsCard(
      logs: logs,
      onCopy: !f.canAct
          ? null
          : (l) => _editFor(
              setKey,
              () => WatchLinkValues(
                reps: (l.repetitionsUnitId ?? REP_UNIT_REPETITIONS_ID) == repUnitId
                    ? l.repetitions
                    : _values.reps,
                weight: l.weightUnitId == _values.weightUnit ? l.weight : _values.weight,
                rir: l.rir,
                weightUnit: _values.weightUnit,
              ),
            ),
    );
  }

  /// Side by side as on the log page; one above the other with large text.
  Widget _pair(Widget a, Widget b) => _bigText(context)
      ? Column(children: [a, const SizedBox(height: 12), b])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: b),
          ],
        );

  /// [rir] as a getter, so it can be cleared (null): RiR is optional, reps and weight only step.
  WatchLinkValues _with({num? reps, num? weight, num? Function()? rir}) => WatchLinkValues(
    reps: reps ?? _values.reps,
    weight: weight ?? _values.weight,
    rir: rir == null ? _values.rir : rir(),
    weightUnit: _values.weightUnit,
  );

  /// The top bar stays; the rest scrolls; the button stays at the bottom, with gym mode's toasts above it (its log
  /// page). The title is display-sized: past 1.6x it would push the numbers away (gym mode's header).
  Widget _page(
    FreyaColors c, {
    required String key,
    required Widget bar,
    required String title,
    required List<Widget> children,
    required Widget button,
  }) {
    return ColoredBox(
      key: ValueKey('watch-follow-$key'),
      color: c.groupedBackground,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar,
            Expanded(
              child: SingleChildScrollView(
                key: PageStorageKey('watch-follow-$key-scroll'),
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.6,
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            style: Theme.of(
                              context,
                            ).textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                    ...children,
                  ],
                ),
              ),
            ),
            const FreyaToastFloor(),
            Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: button),
          ],
        ),
      ),
    );
  }
}

bool _bigText(BuildContext context) => MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;

/// The set's number in its key (`<slotEntryId>:<n>`, counted from 1 like gym mode's).
int _setNumber(String setKey) => int.tryParse(setKey.split(':').last) ?? 1;

/// "1:05", "12:30", "1:02:03".
String _clock(Duration d) {
  final s = d.inSeconds;
  final two = NumberFormat('00');
  return s >= 3600
      ? '${s ~/ 3600}:${two.format(s ~/ 60 % 60)}:${two.format(s % 60)}'
      : '${s ~/ 60}:${two.format(s % 60)}';
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.icon, this.actions = const []});

  final String text;
  final IconData icon;
  final List<({String label, VoidCallback onPressed})> actions;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: FreyaChamferCard(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(child: Icon(icon, color: c.accentBright)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyLarge)),
                ],
              ),
              if (actions.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      for (final a in actions)
                        TextButton(onPressed: a.onPressed, child: FreyaLinkLabel(a.label)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
