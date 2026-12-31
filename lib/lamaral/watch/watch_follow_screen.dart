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
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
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

class _WatchFollowScreenState extends ConsumerState<WatchFollowScreen> with WidgetsBindingObserver {
  Timer? _ask;
  Timer? _tick;
  bool _front = true;

  /// The set the numbers below were seeded for (its key), and the numbers as the phone shows them.
  String? _seededFor;
  WatchLinkValues _values = const WatchLinkValues(reps: null, weight: null, rir: null);

  WatchFollowNotifier get _follow => ref.read(watchFollowProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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

  /// The watch's draft for a set new on screen; the phone's own numbers stay while the same set shows.
  void _seed(WatchLinkLive live) {
    if (_seededFor == live.setKey) {
      return;
    }
    _seededFor = live.setKey;
    _values = live.draft ?? const WatchLinkValues(reps: null, weight: null, rir: null);
    _follow.holding(false);
  }

  void _edit(WatchLinkValues v) {
    setState(() => _values = v);
    _follow.holding(true);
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
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(watchLeadsCancel(pt)),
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

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(watchFollowProvider);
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
      status: Icons.watch_rounded,
      statusColor: c.accentBright,
      statusLabel: watchLeadsSign(pt),
      actions: [
        if (!f.ended)
          FreyaSquareButton(
            icon: Icons.more_horiz_rounded,
            tooltip: t.menu,
            onPressed: f.canAct ? () => _menu(f) : null,
          ),
        FreyaSquareButton(
          icon: Icons.close_rounded,
          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );

    if (f.ended) {
      return _page(
        c,
        key: 'ended',
        bar: bar,
        title: watchLeadsEnded(pt),
        children: [
          if (f.notice == WatchFollowNotice.lastSetNotLogged)
            _Banner(text: watchLeadsLastSetNotLogged(pt), icon: Icons.error_outline_rounded),
          _Hint(watchLeadsEndedHint(pt)),
        ],
        button: FreyaPrimaryButton(
          onPressed: () => ref.read(freyaGymLinkProvider).closeWatchFollow(),
          label: t.close,
        ),
      );
    }

    _seed(live);
    final rest = live.rest;
    final restLeft = rest == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(rest.endsAt, isUtc: true).difference(now);
    final banners = [
      if (!f.led) _Banner(text: watchLeadsReadOnly(pt), icon: Icons.system_update_rounded),
      if (f.notice == WatchFollowNotice.notSent)
        _Banner(
          text: watchLeadsNotSent(pt),
          icon: Icons.sync_problem_rounded,
          action: f.sending ? null : (label: t.tryAgain, onPressed: _follow.retry),
        )
      else if (!f.reachable)
        _Banner(text: watchLeadsOutOfReach(pt), icon: Icons.watch_off_outlined),
      if (f.notice == WatchFollowNotice.lastSetNotLogged)
        _Banner(text: watchLeadsLastSetNotLogged(pt), icon: Icons.error_outline_rounded),
      if (live.paused) _Banner(text: watchLeadsPaused(pt), icon: Icons.pause_rounded),
    ];

    if (restLeft != null && !restLeft.isNegative) {
      final i18n = AppLocalizations.of(context);
      return _page(
        c,
        key: 'rest',
        bar: bar,
        title: t.rest,
        children: [
          ...banners,
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Semantics(
              label: t.restLeft(_clock(restLeft)),
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _clock(restLeft),
                  maxLines: 1,
                  softWrap: false,
                  style: freyaNumberStyle(72, color: c.label),
                ),
              ),
            ),
          ),
          if (live.exercise != null) _Hint(live.exercise!),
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

    final setKey = live.setKey;
    final lb = _values.weightUnit == 2;
    final number = NumberFormat.decimalPattern(formatLocale(context).toString());
    return _page(
      c,
      key: 'set',
      bar: bar,
      title: live.exercise ?? t.workout,
      children: [
        ...banners,
        _Hint('${watchLeadsHint(pt)} ${watchLeadsSetsDone(pt, live.done.length)}'),
        if (setKey != null) ...[
          _pair(
            _Stepper(
              label: FreyaTexts.repsShort,
              short: FreyaTexts.repsShort,
              value: _values.reps == null ? '–' : number.format(_values.reps),
              enabled: f.canAct,
              onMinus: () => _edit(_with(reps: math.max(0, (_values.reps ?? 0) - 1))),
              onPlus: () => _edit(_with(reps: (_values.reps ?? 0) + 1)),
            ),
            _Stepper(
              label: '${t.weight} (${lb ? FreyaTexts.lb : FreyaTexts.kg})',
              short: lb ? FreyaTexts.lb : FreyaTexts.kg,
              value: _values.weight == null ? '–' : number.format(_values.weight),
              enabled: f.canAct,
              onMinus: () =>
                  _edit(_with(weight: math.max(0, (_values.weight ?? 0) - (lb ? 5 : 2.5)))),
              onPlus: () => _edit(_with(weight: (_values.weight ?? 0) + (lb ? 5 : 2.5))),
            ),
          ),
          const SizedBox(height: 12),
          _Stepper(
            label: FreyaTexts.rir,
            short: FreyaTexts.rir,
            value: _values.rir == null ? '–' : number.format(_values.rir),
            enabled: f.canAct,
            onMinus: () => _edit(_with(rir: math.max(0, (_values.rir ?? 0) - 1))),
            onPlus: () => _edit(_with(rir: (_values.rir ?? -1) + 1)),
          ),
        ],
      ],
      button: FreyaPrimaryButton(
        onPressed: setKey != null && f.canAct && live.canLog
            ? () => _follow.log(setKey, _values)
            : null,
        label: t.saveSet,
      ),
    );
  }

  /// Side by side as on the log page; one above the other with large text.
  Widget _pair(Widget a, Widget b) => MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35
      ? Column(children: [a, const SizedBox(height: 12), b])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: b),
          ],
        );

  WatchLinkValues _with({num? reps, num? weight, num? rir}) => WatchLinkValues(
    reps: reps ?? _values.reps,
    weight: weight ?? _values.weight,
    rir: rir ?? _values.rir,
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
    final bigText = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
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
                      padding: const EdgeInsets.only(top: 12, bottom: 8),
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

/// "1:05", "12:30", "1:02:03".
String _clock(Duration d) {
  final s = d.inSeconds;
  final two = NumberFormat('00');
  return s >= 3600
      ? '${s ~/ 3600}:${two.format(s ~/ 60 % 60)}:${two.format(s % 60)}'
      : '${s ~/ 60}:${two.format(s % 60)}';
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyLarge?.copyWith(color: FreyaColors.of(context).secondaryLabel),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.icon, this.action});

  final String text;
  final IconData icon;
  final ({String label, VoidCallback onPressed})? action;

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
              if (action != null)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: action!.onPressed,
                    child: FreyaLinkLabel(action!.label),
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

  /// Read by VoiceOver and in the buttons' names ("Peso (kg)"); [short] is shown ("KG").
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
                  short.toUpperCase(),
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
