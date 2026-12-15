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
import 'package:wger/lamaral/theme/freya_theme.dart';

import 'freya_gym.dart';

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
    final i18n = AppLocalizations.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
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
        if (gymState.alertOnCountdownEnd) {
          HapticFeedback.vibrate();
          SystemSound.play(SystemSoundType.alert);
        }
      }
    } else {
      shownSeconds = math.min(600, now.difference(startedAt).inSeconds);
      over = false;
      progress = 0;
    }

    final ringColor = over ? c.success : c.progress;
    final timeText = ElapsedWorkoutTimer.format(Duration(seconds: shownSeconds));
    final totalText = duration == null
        ? null
        : ElapsedWorkoutTimer.format(end!.difference(startedAt));

    // 280 pt at the default text size; it grows with Dynamic Type (up to the screen width), never shrinks.
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    final screen = MediaQuery.sizeOf(context);
    final size = math.min(280.0 * (1 + (textScale - 1) * 0.35), screen.width - 48);
    // Ring centre at about 40 % of the page height (V1.1): measured from the top of the scroll area, below the
    // top bar (estimated from its two text lines).
    final topBar = 20 + MediaQuery.textScalerOf(context).scale(17 + 13) * 1.25;
    final topGap = math.max(8.0, screen.height * 0.40 - topBar - size / 2);
    final ring = Semantics(
      label: over ? 'Descanso terminado' : 'Descanso, faltam $timeText',
      excludeSemantics: true,
      child: Builder(
        builder: (context) {
          return SizedBox.square(
            dimension: size,
            child: CustomPaint(
              painter: _RingPainter(
                progress: progress,
                color: ringColor,
                track: c.fill,
                stroke: 14,
              ),
              child: Padding(
                padding: EdgeInsets.all(size * 0.16),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (over)
                        Icon(Icons.check_rounded, size: 56, color: c.success)
                      else
                        Text(timeText, style: freyaNumberStyle(72, color: c.label)),
                      const SizedBox(height: 4),
                      Text(
                        over
                            ? 'Descanso terminado'
                            : (totalText == null ? i18n.pause : 'de $totalText'),
                        style: text.bodySmall!.copyWith(
                          color: over ? c.label : c.secondaryLabel,
                          fontSize: over ? 17 : 13,
                          fontWeight: over ? FontWeight.w600 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );

    final bigText = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
    final canExtend = duration != null;
    final extend = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: c.fill,
        foregroundColor: c.label,
        minimumSize: const Size.fromHeight(56),
      ),
      onPressed: () => notifier.extendRest(REST_EXTENSION),
      child: Text(i18n.workoutNotificationExtendRest(REST_EXTENSION.inSeconds)),
    );
    final skip = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: over ? c.success : c.accent,
        foregroundColor: over
            ? (Theme.of(context).brightness == Brightness.dark ? Colors.black : Colors.white)
            : c.onAccent,
        minimumSize: const Size.fromHeight(56),
      ),
      onPressed: notifier.skipRest,
      child: Text(over ? 'Começar série' : 'Pular descanso', textAlign: TextAlign.center),
    );

    return ColoredBox(
      color: c.groupedBackground,
      child: Column(
        children: [
          FreyaGymTopBar(title: i18n.pause),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, math.min(topGap, box.maxHeight * 0.5), 16, 16),
                  child: Column(
                    children: [
                      ring,
                      const SizedBox(height: 24),
                      _UpNextCard(widget.slotKey),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: bigText || !canExtend || over
                ? Column(
                    mainAxisSize: MainAxisSize.min,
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

/// "A seguir": the set after this rest. Nothing after the day's last set.
class _UpNextCard extends ConsumerWidget {
  const _UpNextCard(this.slotKey);

  final String slotKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final gymState = ref.watch(gymStateProvider);
    final current = gymState.getSlotPageByKey(slotKey);
    final next = current == null ? null : gymState.getNextLogPage(current.pageIndex);
    if (next == null) {
      return const SizedBox.shrink();
    }
    final data = next.setConfigData!;
    final name = data.exercise.getTranslation(Localizations.localeOf(context).languageCode).name;
    final total = gymState
        .getPageByIndex(next.pageIndex)
        ?.slotPages
        .where((e) => e.type == SlotPageType.log)
        .length;
    final setText =
        freyaSetText(context, data.repetitions, data.weight, data.weightUnit?.name) ??
        data.textRepr;
    final body = text.bodyLarge!;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'A SEGUIR',
                style: text.bodySmall!.copyWith(color: c.secondaryLabel, letterSpacing: 0.4),
              ),
              const SizedBox(height: 4),
              Text(name, style: text.headlineSmall),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(
                  children: [
                    if (total != null)
                      TextSpan(
                        text:
                            '${AppLocalizations.of(context).workoutNotificationSetOf(next.setIndex + 1, total)} · ',
                      ),
                    TextSpan(
                      text: setText,
                      style: freyaNumberStyle(body.fontSize!, color: c.label),
                    ),
                  ],
                ),
                style: body,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
    required this.stroke,
  });

  final double progress;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, base..color = track);
    // The remaining rest: a full ring at the start that runs down; full and green once over.
    final remaining = progress >= 1 ? 1.0 : 1 - progress;
    if (remaining > 0) {
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * remaining, false, base..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color || old.track != track;
}
