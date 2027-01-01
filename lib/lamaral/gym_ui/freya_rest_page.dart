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

// Freya rest page, health runbooks/freya-visual-redesign-PLAN.md §3.1. Replaces upstream's TimerCountdownWidget
// and TimerWidget (timer.dart) with the same gym-state calls: startTimerIfNeeded, skipRest, extendRest.

import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/elapsed_time.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';
import 'package:wger/lamaral/gym_ui/progression/target_rows.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

import 'freya_gym.dart';
import 'freya_log_page.dart';

/// The ring's size next to the card "daqui pra frente": the usual one, and the smallest.
const _ringWithCard = 230.0;
const _smallestRing = 140.0;

class FreyaRestPage extends ConsumerStatefulWidget {
  const FreyaRestPage(this.controller, this.slotKey, {super.key});

  // Kept for symmetry with upstream's pages; navigation goes through the gym state.
  final PageController controller;
  final String slotKey;

  @override
  ConsumerState<FreyaRestPage> createState() => _FreyaRestPageState();
}

class _FreyaRestPageState extends ConsumerState<FreyaRestPage> {
  late final Timer _uiTimer;

  /// As upstream: the end the alert was played for, so each rest (also an extended one) alerts once.
  DateTime? _alertedFor;

  /// The cards under the ring, and how tall they were drawn: the ring takes what they leave.
  final _cards = GlobalKey();
  double _cardsHeight = 0;
  bool _targetFirst = false;

  /// The number of rows [_cardsHeight] is for. Until the card "daqui pra frente" is measured it is laid out unseen, so
  /// it appears in its place.
  int _measuredRows = 0;
  bool _placed = false;

  void _measureCards(int rows) {
    final height = _cards.currentContext?.size?.height;
    if (mounted &&
        height != null &&
        (rows != _measuredRows || (height - _cardsHeight).abs() > 0.5)) {
      setState(() {
        _cardsHeight = height;
        _measuredRows = rows;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    final gymState = ref.read(gymStateProvider);
    final end = _endTime(gymState);
    _alertedFor = end != null && end.isBefore(clock.now()) ? end : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(gymStateProvider.notifier).startTimerIfNeeded(widget.slotKey);
      }
    });
    _uiTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _uiTimer.cancel();
    super.dispose();
  }

  Duration? _duration(GymModeState s) {
    final slotPage = s.getSlotPageByKey(widget.slotKey);
    return slotPage == null ? null : s.restDurationFor(slotPage);
  }

  DateTime? _endTime(GymModeState s) {
    final duration = _duration(s);
    if (duration == null) {
      return null;
    }
    return (s.progressOf(widget.slotKey).timerStartedAt ?? clock.now()).add(duration);
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    final c = FreyaColors.of(context);
    final gymState = ref.watch(gymStateProvider);
    final notifier = ref.read(gymStateProvider.notifier);

    final duration = _duration(gymState);
    final now = clock.now();
    final startedAt = gymState.progressOf(widget.slotKey).timerStartedAt ?? now;
    final end = _endTime(gymState);

    // Countdown (planned rest) or count-up (no rest configured), as upstream's two widgets.
    final int shownSeconds;
    final double progress;
    final bool over;
    if (end != null) {
      final remaining = end.difference(now).inSeconds;
      shownSeconds = math.max(0, remaining);
      over = remaining <= 0;
      final total = end.difference(startedAt).inSeconds;
      progress = over || total <= 0 ? 1 : 1 - shownSeconds / total;
      if (over && _alertedFor != end) {
        _alertedFor = end;
        // With the watch link, gym mode's stored rest vibrates once on any page (FreyaRestAlarm) instead.
        if (gymState.alertOnCountdownEnd && !FreyaFeatures.watch) {
          HapticFeedback.vibrate();
          SystemSound.play(SystemSoundType.alert);
        }
      }
    } else {
      shownSeconds = math.min(600, now.difference(startedAt).inSeconds);
      over = false;
      progress = 0;
    }

    final timeText = ElapsedWorkoutTimer.format(Duration(seconds: shownSeconds));

    // 300 pt at the default text size; it grows with Dynamic Type (up to the screen width), never shrinks.
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    final screen = MediaQuery.sizeOf(context);
    // With large text the ring gives up height so the "A seguir" card stays above the buttons.
    final bigTextRing = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
    final targets = ref.watch(freyaTargetRowsProvider(widget.slotKey)).value ?? const [];
    final fullSize = bigTextRing
        ? math.min(screen.width - 120, screen.height * 0.3)
        : math.min(300.0 * (1 + (textScale - 1) * 0.35), screen.width - 56);
    if (targets.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureCards(targets.length));
    }
    Widget ringOf(double size) => FreyaRestRing(
      size: size,
      progress: progress,
      over: over,
      time: timeText,
      label: over
          ? t.restOver
          : duration == null
          ? t.restElapsed(timeText)
          : t.restLeft(timeText),
    );

    final bigText = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
    final canExtend = duration != null;
    final extend = FreyaSecondaryButton(
      onPressed: () => notifier.extendRest(REST_EXTENSION),
      label: i18n.workoutNotificationExtendRest(REST_EXTENSION.inSeconds),
      spoken: t.moreSeconds(REST_EXTENSION.inSeconds),
    );
    final skip = over
        ? FreyaPrimaryButton(
            onPressed: notifier.skipRest,
            label: t.startSet,
            iconOnly: true,
            icon: Icons.play_arrow_rounded,
            color: c.success,
            foregroundColor: c.onSuccess,
          )
        : FreyaPrimaryButton(
            onPressed: notifier.skipRest,
            label: t.skipRest,
            iconOnly: true,
            icon: Icons.fast_forward_rounded,
          );

    return ColoredBox(
      color: c.groupedBackground,
      child: Column(
        children: [
          FreyaGymTopBar(title: t.rest),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                // Ring and card share the free height: 40 % of what is left above the ring, the rest below the card
                // (alone, the card's height is estimated from the text size).
                final hasTargets = targets.isNotEmpty;
                // Only the first time: later rows come and go in place
                final unseen = hasTargets && _measuredRows == 0;
                final cards = hasTargets && !unseen ? _cardsHeight : 120 * textScale;
                final gap = hasTargets ? 20.0 : 32.0;
                // With the update button the ring shrinks until both cards show; where even that isn't
                // enough (a small iPhone, large text) that card goes first.
                final left = box.maxHeight - 12 - gap - cards - 16;
                final wanted = hasTargets ? left.clamp(_smallestRing, _ringWithCard) : fullSize;
                // It stays first once it was, so no button moves away under a finger.
                _targetFirst = hasTargets && !unseen && (_targetFirst || left < _smallestRing);
                final upNext = _UpNextCard(widget.slotKey, key: const ValueKey('next'));
                final target = FreyaTargetCard(
                  widget.slotKey,
                  padding: EdgeInsets.only(
                    top: _targetFirst ? 0 : 14,
                    bottom: _targetFirst ? 14 : 0,
                  ),
                );
                final targetCard = Opacity(
                  key: const ValueKey('target'),
                  opacity: unseen ? 0 : 1,
                  child: target,
                );
                final placed = _placed;
                _placed = !hasTargets || !unseen;
                return TweenAnimationBuilder<double>(
                  tween: Tween(end: math.min(wanted, fullSize)),
                  duration: MediaQuery.disableAnimationsOf(context) || unseen || !placed
                      ? Duration.zero
                      : const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  builder: (context, size, _) {
                    final topGap = math.max(
                      12.0,
                      (box.maxHeight - size - gap - cards) * 0.4,
                    );
                    return FreyaScrollMore(
                      child: Stack(
                        children: [
                          // The rune pattern spans the page width behind the ring only.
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
                              children: [
                                Center(child: ringOf(size)),
                                SizedBox(height: gap),
                                Column(
                                  key: _cards,
                                  children: _targetFirst
                                      ? [targetCard, upNext]
                                      : [upNext, targetCard],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
          const FreyaToastFloor(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: bigText || !canExtend || over
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      skip,
                      if (canExtend && !over) ...[const SizedBox(height: 12), extend],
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
    );
  }
}

/// "A seguir": the set after this rest, as a chamfered card. Nothing after the day's last set.
class _UpNextCard extends ConsumerWidget {
  const _UpNextCard(this.slotKey, {super.key});

  final String slotKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gymState = ref.watch(gymStateProvider);
    final current = gymState.getSlotPageByKey(slotKey);
    final next = current == null ? null : gymState.getNextLogPage(current.pageIndex);
    if (next == null) {
      return const SizedBox.shrink();
    }
    final data = next.setConfigData!;
    final name = data.exercise.getTranslation(Localizations.localeOf(context).languageCode).name;
    final sets = [
      ...?gymState
          .getPageByIndex(next.pageIndex)
          ?.slotPages
          .where((e) => e.type == SlotPageType.log),
    ];
    final setText =
        freyaSetText(
          context,
          data.repetitions,
          data.weight,
          data.weightUnit?.name,
          repUnit: freyaRepUnit(data.repetitionsUnit),
        ) ??
        data.textRepr;
    final changed = (ref.watch(freyaTargetRowsProvider(slotKey)).value ?? const [])
        .whereType<FreyaTakenRow>()
        .any((r) => r.set.slotEntryId == data.slotEntryId);
    return FreyaUpNextCard(
      name: name,
      setNumber: next.setIndex + 1,
      sets: [for (final s in sets) gymState.progressOf(s.key).done],
      current: sets.indexWhere((s) => s.key == next.key),
      setText: setText,
      changed: changed,
    );
  }
}

/// Gym mode's ring with the rest's time ([time]) in it, or a check once [over]; [progress] from 0 (just started) to 1.
class FreyaRestRing extends StatelessWidget {
  const FreyaRestRing({
    super.key,
    required this.size,
    required this.progress,
    required this.over,
    required this.time,
    required this.label,
  });

  final double size;
  final double progress;
  final bool over;
  final String time;

  /// What VoiceOver reads for it.
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final glow = freyaGlowEnabled(context);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: FreyaRingPainter(
            progress: progress,
            color: over ? c.success : c.accentBright,
            track: c.separator.withValues(alpha: 0.8),
            glow: glow ? (over ? c.success : c.glow) : null,
            stroke: 14,
          ),
          child: Padding(
            padding: EdgeInsets.all(size * 0.15),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (over)
                    FreyaIcon(Icons.check_rounded, size: 120, max: 1, color: c.success)
                  else
                    FreyaIcon(
                      Icons.timer_outlined,
                      size: 34,
                      max: 1,
                      color: c.secondaryLabel,
                    ),
                  if (!over) const SizedBox(height: 4),
                  if (!over) Text(time, style: freyaNumberStyle(92, color: c.label)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gym mode's "A seguir" card: the next set's exercise ([name]), its diamonds ([sets]: done or not, [current] the
/// next one) with "[setNumber]/total", and its planned numbers ([setText]). Without the total ([sets] empty) it shows
/// the number alone.
class FreyaUpNextCard extends StatelessWidget {
  const FreyaUpNextCard({
    super.key,
    required this.name,
    required this.setNumber,
    required this.sets,
    required this.current,
    required this.setText,
    this.changed = false,
  });

  final String name;
  final int setNumber;
  final List<bool> sets;
  final int current;
  final String? setText;
  final bool changed;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final setText = this.setText;
    return Semantics(
      container: true,
      label: t.upNext(
        [
          name,
          if (sets.isEmpty) '$setNumber' else t.setOf(setNumber, sets.length),
          if (changed) t.planChanged,
          ?setText,
        ].join(', '),
      ),
      excludeSemantics: true,
      child: FreyaChamferCard(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height:
                      MediaQuery.textScalerOf(context).scale(text.headlineSmall!.fontSize!) *
                      (text.headlineSmall!.height ?? 1.2),
                  child: FreyaIcon(
                    Icons.arrow_forward_rounded,
                    size: 24,
                    // The exercise's name needs the room
                    max: 1,
                    color: c.secondaryLabel,
                  ),
                ),
                SizedBox(width: freyaBigText(context) ? 6 : 10),
                Expanded(child: Text(name, style: text.headlineSmall)),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                // Wraps at large text on a small iPhone instead of running past the card
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (sets.length <= 6)
                      for (final (i, done) in sets.indexed)
                        FreyaSetDot(done: done, current: i == current),
                    Text(
                      sets.isEmpty ? '$setNumber' : '$setNumber/${sets.length}',
                      style: freyaNumberStyle(20, color: c.secondaryLabel, weight: FontWeight.w600),
                    ),
                  ],
                ),
                if (setText != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      if (changed)
                        FreyaIcon(
                          Icons.event_repeat_rounded,
                          size: 22,
                          color: c.success,
                        ),
                      Flexible(
                        child: Text(setText, style: freyaNumberStyle(24, color: c.label)),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Freya's ring: the rest page's countdown and the end page's sets.
class FreyaRingPainter extends CustomPainter {
  FreyaRingPainter({
    required this.progress,
    required this.color,
    required this.track,
    required this.glow,
    required this.stroke,
  });

  final double progress;
  final Color color;
  final Color track;

  /// The glow colour, or null (light mode, Increase Contrast).
  final Color? glow;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2 + 4);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, base..color = track);
    // The remaining rest: a full ring at the start that runs down; full and green once over.
    final remaining = progress >= 1 ? 1.0 : 1 - progress;
    if (remaining <= 0) {
      return;
    }
    const start = -math.pi / 2;
    final sweep = 2 * math.pi * remaining;
    final g = glow;
    if (g != null) {
      // The glow, as the spec's two shadows: a wide soft halo and a tight one.
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke + 6
          ..strokeCap = StrokeCap.round
          ..color = g.withValues(alpha: 0.55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
      );
      canvas.drawArc(
        rect,
        start,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = g.withValues(alpha: 0.8)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    canvas.drawArc(rect, start, sweep, false, base..color = color);
  }

  @override
  bool shouldRepaint(FreyaRingPainter old) =>
      old.progress != progress || old.color != color || old.track != track || old.glow != glow;
}
