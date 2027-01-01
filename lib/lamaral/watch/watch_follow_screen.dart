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
// nothing, alerts nothing (no vibration, notification or Live Activity: the watch has the workout and its alarm).

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rest_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rir_picker.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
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
  bool usesRir,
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

  /// The watch's draft for the set on screen, until the phone edits it; a new set starts from its draft again.
  void _seed(WatchLinkLive live) {
    if (_seededFor != live.setKey) {
      _seededFor = live.setKey;
      _edited = false;
      _values = live.draft ?? const WatchLinkValues(reps: null, weight: null, rir: null);
      _follow.holding(false);
      return;
    }
    final draft = live.draft;
    if (!_edited && draft != null) {
      _values = draft;
    }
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
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(FreyaTexts.of(ctx).menu),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('pause'),
            child: Text(f.live.paused ? watchLeadsResume(pt) : watchLeadsPause(pt)),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('end'),
            child: Text(watchLeadsEnd(pt)),
          ),
        ],
      ),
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
      usesRir: data?.rir != null,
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

    final bar = FreyaTopBar(
      elapsed: _clock(shown),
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

    _seed(live);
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

    if (rest != null && restLeft != null && !restLeft.isNegative) {
      final i18n = AppLocalizations.of(context);
      final left = restLeft.inSeconds;
      final progress = rest.total <= 0 ? 0.0 : (1 - left / rest.total).clamp(0.0, 1.0);
      final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
      final screen = MediaQuery.sizeOf(context);
      final size = _bigText(context)
          ? math.min(screen.width - 120, screen.height * 0.3)
          : math.min(300.0 * (1 + (textScale - 1) * 0.35), screen.width - 56);
      return _page(
        c,
        key: 'rest',
        bar: bar,
        title: t.rest,
        children: [
          ...banners,
          const SizedBox(height: 12),
          Center(
            child: FreyaRestRing(
              size: size,
              progress: progress,
              over: false,
              time: _clock(Duration(seconds: left)),
              label: t.restLeft(_clock(Duration(seconds: left))),
            ),
          ),
          const SizedBox(height: 20),
          if (setKey != null)
            FreyaUpNextCard(
              name: live.exercise ?? plan?.name ?? t.workout,
              setNumber: _setNumber(setKey),
              sets: [for (final k in plan?.keys ?? const <String>[]) live.done.contains(k)],
              current: plan?.keys.indexOf(setKey) ?? -1,
              setText: plan?.target,
            ),
        ],
        button: Row(
          children: [
            Expanded(
              child: FreyaSecondaryButton(
                onPressed: f.canAct ? _follow.addRest : null,
                label: i18n.workoutNotificationExtendRest(_restExtension.inSeconds),
                spoken: t.moreSeconds(_restExtension.inSeconds),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FreyaPrimaryButton(
                onPressed: f.canAct ? _follow.skipRest : null,
                label: t.skipRest,
                iconOnly: true,
                icon: Icons.fast_forward_rounded,
              ),
            ),
          ],
        ),
      );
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
    final number = NumberFormat.decimalPattern(formatLocale(context).toString());
    final n = _setNumber(setKey);
    final keys = plan?.keys ?? const <String>[];
    final i18n = AppLocalizations.of(context);
    final repUnit = plan?.repUnit;
    return _page(
      c,
      key: 'set',
      bar: bar,
      // The watch's exercise (plan §2.8): a swapped exercise or an older copy on the watch is logged to that one.
      title: live.exercise ?? plan?.name ?? t.workout,
      children: [
        // Which set it is, as gym mode's log page: the diamonds and "3/4" (the total from the phone's plan).
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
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
                      style: freyaNumberStyle(17, color: c.secondaryLabel, weight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              if (plan?.target case final target?)
                Text(
                  target,
                  semanticsLabel: t.plannedSet(target),
                  style: freyaNumberStyle(17, color: c.label, weight: FontWeight.w600),
                ),
            ],
          ),
        ),
        ...banners,
        _pair(
          _Stepper(
            label: repUnit ?? i18n.repetitions,
            short: (repUnit ?? FreyaTexts.repsShort).toUpperCase(),
            value: _values.reps == null ? '–' : number.format(_values.reps),
            enabled: f.canAct,
            onMinus: () => _edit(_with(reps: math.max(0, (_values.reps ?? 0) - 1))),
            onPlus: () => _edit(_with(reps: (_values.reps ?? 0) + 1)),
          ),
          _Stepper(
            label: '${t.weight} (${lb ? FreyaTexts.lb : FreyaTexts.kg})',
            short: (lb ? FreyaTexts.lb : FreyaTexts.kg).toUpperCase(),
            value: _values.weight == null ? '–' : number.format(_values.weight),
            enabled: f.canAct,
            onMinus: () =>
                _edit(_with(weight: math.max(0, (_values.weight ?? 0) - (lb ? 5 : 2.5)))),
            onPlus: () => _edit(_with(weight: (_values.weight ?? 0) + (lb ? 5 : 2.5))),
          ),
        ),
        const SizedBox(height: 12),
        // Gym mode's RiR control (one tap sets, a second clears, +½).
        FreyaRirPicker(
          value: _values.rir,
          planned: plan?.usesRir ?? false,
          enabled: f.canAct,
          onChanged: (v) => _edit(_with(rir: () => v)),
        ),
      ],
      // Gym mode's check button; VoiceOver reads "Registrar série".
      button: FreyaPrimaryButton(
        key: const ValueKey('watch-follow-log'),
        onPressed: f.canAct && live.canLog ? () => _follow.log(setKey, _values) : null,
        icon: Icons.check_rounded,
        iconOnly: true,
        label: t.saveSet,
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

  /// The top bar stays; the rest scrolls. The button stays at the bottom, except with large text (it scrolls along,
  /// as on gym mode's rest page): a small iPhone at 3x has no room for a title, a number and a pinned button.
  Widget _page(
    FreyaColors c, {
    required String key,
    required Widget bar,
    required String title,
    required List<Widget> children,
    required Widget button,
  }) {
    final bigText = _bigText(context);
    final pinned = Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), child: button);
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
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 12),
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
                    ...children,
                    if (bigText)
                      Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: button),
                  ],
                ),
              ),
            ),
            if (!bigText) pinned,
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

/// One number in a card, as on gym mode's log page, with − and + (44 pt each): the phone types nothing, so no keyboard
/// and no locale parsing.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.label,
    required this.short,
    required this.value,
    required this.enabled,
    required this.onMinus,
    required this.onPlus,
  });

  /// Read by VoiceOver and in the buttons' names ("Peso (kg)"); [short] is shown as given ("KG", "RiR").
  final String label;
  final String short;
  final String value;
  final bool enabled;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final pt = FreyaTexts.of(context).pt;
    return FreyaChamferCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
      child: Column(
        children: [
          Semantics(
            label: label,
            value: value,
            excludeSemantics: true,
            child: Column(
              children: [
                Text(
                  short,
                  style: text.bodySmall!.copyWith(
                    color: c.secondaryLabel,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(value, style: freyaNumberStyle(60, color: c.label)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              FreyaSquareButton(
                icon: Icons.remove_rounded,
                tooltip: watchLeadsMinus(pt, label),
                onPressed: enabled ? onMinus : null,
              ),
              FreyaSquareButton(
                icon: Icons.add_rounded,
                tooltip: watchLeadsPlus(pt, label),
                onPressed: enabled ? onPlus : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
