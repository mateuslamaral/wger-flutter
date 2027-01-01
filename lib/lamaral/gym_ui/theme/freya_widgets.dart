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

// Freya direction A "neon runic" building blocks (health design/freya/direction-A-spec.md):
// chamfered cards, the one glow, the rune pattern, the two buttons and the top bar.

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

/// The glow: two crimson shadows (blur 24 + blur 6), only on the hero and the primary button.
/// Off in light mode (no glow colour), under Increase Contrast and Invert Colors. Flutter does not expose iOS
/// Reduce Transparency; it needs a platform read (known gap, plan §13).
bool freyaGlowEnabled(BuildContext context) {
  final c = FreyaColors.of(context);
  return c.hasGlow && !MediaQuery.highContrastOf(context) && !MediaQuery.invertColorsOf(context);
}

/// The two shadows in [color] (default: the theme glow); empty when [freyaGlowEnabled] is false.
List<BoxShadow> freyaGlowShadows(BuildContext context, {Color? color, double strength = 1}) {
  if (!freyaGlowEnabled(context)) {
    return const [];
  }
  final g = color ?? FreyaColors.of(context).glow;
  return [
    BoxShadow(color: g.withValues(alpha: 0.5 * strength), blurRadius: 24, spreadRadius: 1),
    BoxShadow(color: g.withValues(alpha: 0.7 * strength), blurRadius: 6),
  ];
}

/// A card or panel with chamfered corners and the crimson edge line.
class FreyaChamferCard extends StatelessWidget {
  const FreyaChamferCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.cut = freyaCut,
    this.onTap,
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double cut;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final shape = freyaChamfer(c, cut: cut);
    final content = Padding(padding: padding, child: child);
    return Material(
      color: color ?? c.card,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(customBorder: shape, onTap: onTap, child: content),
    );
  }
}

/// Thin crimson rune lines (chevrons and an Algiz fork) converging on [focus], behind the hero only.
/// Decorative: no semantics, no hit testing. Fades out towards the bottom so it never runs under text.
class FreyaRunePattern extends StatelessWidget {
  const FreyaRunePattern({super.key, required this.focus, required this.radius});

  /// The hero's centre, in this widget's coordinates.
  final Offset focus;

  /// The hero's radius; the lines stop short of it.
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    if (MediaQuery.highContrastOf(context)) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: CustomPaint(
          size: Size.infinite,
          painter: _RunePainter(color: c.pattern, focus: focus, radius: radius),
        ),
      ),
    );
  }
}

class _RunePainter extends CustomPainter {
  _RunePainter({required this.color, required this.focus, required this.radius});

  final Color color;
  final Offset focus;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = focus.dx;
    final cy = focus.dy;
    final r = radius + 18;
    // Fade to nothing below the hero: the info card and buttons sit there.
    final fadeEnd = math.min(h, cy + r + 40);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..isAntiAlias = true
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color, color, color.withValues(alpha: 0)],
        stops: [0, (cy / fadeEnd).clamp(0.0, 1.0), 1],
      ).createShader(Rect.fromLTWH(0, 0, w, fadeEnd));

    final path = Path();
    void line(double x1, double y1, double x2, double y2) => path
      ..moveTo(x1, y1)
      ..lineTo(x2, y2);

    final top = cy - r;
    // Algiz fork above the hero: a stem from the top edge and two arms opening upwards.
    line(cx, 0, cx, top - 6);
    line(cx, top * 0.55, cx - r * 0.55, 0);
    line(cx, top * 0.55, cx + r * 0.55, 0);
    // An inverted chevron cradling the hero's top.
    line(cx - r * 1.15, 0, cx, top + r * 0.2);
    line(cx + r * 1.15, 0, cx, top + r * 0.2);
    // Side chevrons pointing at the hero, with a short horizontal tick.
    for (final s in [-1.0, 1.0]) {
      final tip = cx + s * (r + 10);
      final edge = s < 0 ? 0.0 : w;
      line(edge, cy - r * 0.95, tip, cy);
      line(edge, cy + r * 0.95, tip, cy);
      line(edge, cy, tip + s * 22, cy);
      // Outer diagonals that frame the corners.
      line(edge, cy - r * 1.7, cx + s * r * 0.55, top - r * 0.75);
    }
    // Clip out the hero itself: lines never cross the ring.
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addOval(Rect.fromCircle(center: focus, radius: radius + 6)),
    );
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RunePainter old) =>
      old.color != color || old.focus != focus || old.radius != radius;
}

const _buttonRadius = BorderRadius.all(Radius.circular(14));

/// The one primary action: crimson (core to bright edge), white label, the glow. [color] swaps the crimson for
/// a "done" green (rest over).
class FreyaPrimaryButton extends StatelessWidget {
  const FreyaPrimaryButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.color,
    this.foregroundColor,
    this.iconOnly = false,
    this.spoken,
  });

  /// What VoiceOver says in place of a short [label].
  final String? spoken;

  /// The icon alone; VoiceOver says [label].
  final bool iconOnly;
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;
  final Color? color;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final enabled = onPressed != null;
    final base = enabled ? (color ?? c.accent) : c.fill;
    final fg = enabled ? (foregroundColor ?? c.onAccent) : c.secondaryLabel;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = color == null && dark ? Color.lerp(c.accent, c.accentBright, 0.35)! : base;
    final text =
        Theme.of(
          context,
        ).textTheme.labelLarge!.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: freyaButtonTextSize,
        );
    return Semantics(
      // Never one with the page's title
      container: true,
      button: true,
      enabled: enabled,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: _buttonRadius,
          boxShadow: enabled ? freyaGlowShadows(context, color: color ?? c.glow) : const [],
        ),
        child: Material(
          borderRadius: _buttonRadius,
          clipBehavior: Clip.antiAlias,
          color: base,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [top, base],
              ),
            ),
            child: InkWell(
              onTap: onPressed,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Center(
                    child: _Label(
                      label: label,
                      spoken: spoken,
                      icon: icon,
                      style: text,
                      color: fg,
                      iconOnly: iconOnly,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The secondary action: dark, flat, a faint edge.
class FreyaSecondaryButton extends StatelessWidget {
  const FreyaSecondaryButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.compact = false,
    this.iconOnly = false,
    this.spoken,
  });

  /// The icon alone; VoiceOver says [label].
  final bool iconOnly;

  final VoidCallback? onPressed;
  final String label;

  /// What VoiceOver says in place of a short [label].
  final String? spoken;
  final IconData? icon;

  /// Smaller text, for a sentence inside a card.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final fg = onPressed == null ? c.secondaryLabel : c.label;
    final text =
        Theme.of(
          context,
        ).textTheme.labelLarge!.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          fontSize: compact ? 17 : freyaButtonTextSize,
        );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: Material(
        color: c.fill,
        shape: RoundedRectangleBorder(
          borderRadius: _buttonRadius,
          side: BorderSide(color: c.label.withValues(alpha: 0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 16, vertical: 12),
              child: Center(
                child: _Label(
                  label: label,
                  spoken: spoken,
                  icon: icon,
                  style: text,
                  color: fg,
                  iconOnly: iconOnly,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label({
    required this.label,
    required this.icon,
    required this.style,
    required this.color,
    this.iconOnly = false,
    this.spoken,
  });

  final bool iconOnly;
  final String label;
  final String? spoken;
  final IconData? icon;
  final TextStyle style;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    if (iconOnly && icon != null) {
      return FreyaIcon(
        icon,
        color: color,
        size: 32,
        max: 1.5,
        semanticLabel: label,
      );
    }
    final t = Text(
      label,
      semanticsLabel: spoken,
      style: style,
      textAlign: TextAlign.center,
      // At the largest accessibility sizes "Começar" would break inside the word.
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 2.4),
    );
    if (icon == null) {
      return t;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FreyaIcon(icon, color: color, size: 24),
        const SizedBox(width: 8),
        Flexible(child: t),
      ],
    );
  }
}

/// A square icon button (44 pt minimum) on the fill colour: the top bar's close and menu.
class FreyaSquareButton extends StatelessWidget {
  const FreyaSquareButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;

  /// Null: disabled (dimmed, and VoiceOver says so).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final side = 44 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    final enabled = onPressed != null;
    // On its own for VoiceOver, also beside a title that is one
    return Semantics(
      container: true,
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          enabled: enabled,
          // Its name is the tooltip's: with a label too, VoiceOver says it twice
          excludeSemantics: true,
          // excludeSemantics takes the InkWell's own away.
          onTap: onPressed,
          child: Material(
            color: c.fill,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Radius.circular(12)),
              side: BorderSide(color: c.label.withValues(alpha: 0.08)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: SizedBox.square(
                dimension: side,
                child: FreyaIcon(
                  icon,
                  color: enabled ? c.label : c.secondaryLabel,
                  size: 22,
                  max: 1.3,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The top bar: an elapsed chip (clock icon + [elapsed], then the [status] icon) at the left, square buttons at the
/// right.
class FreyaTopBar extends StatelessWidget {
  const FreyaTopBar({
    super.key,
    this.elapsed,
    this.elapsedLabel,
    this.status,
    this.statusColor,
    this.statusLabel,
    required this.actions,
  });

  /// The elapsed time ("32:10"); null (and no [status]) hides the chip.
  final String? elapsed;

  /// What VoiceOver reads for the chip ("Treino, 32 minutos").
  final String? elapsedLabel;

  /// An icon after the time in the chip (the watch link's state), with [statusLabel] read after the time and shown
  /// on a long press; the chip shows for it alone when the time is hidden.
  final IconData? status;
  final Color? statusColor;
  final String? statusLabel;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          // The chip takes the room the buttons leave; at 3x text the time scales down inside it (gym build
          // 2026-12-29: it overflowed by 26 pt).
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: elapsed == null && status == null
                  ? null
                  : Semantics(
                      label: [
                        if (elapsed != null) elapsedLabel ?? elapsed,
                        if (status != null) ?statusLabel,
                      ].join('. '),
                      excludeSemantics: true,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: c.fill,
                          borderRadius: const BorderRadius.all(Radius.circular(12)),
                          border: Border.all(color: c.label.withValues(alpha: 0.08)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (elapsed case final shown?) ...[
                              FreyaIcon(Icons.schedule_rounded, size: 20, color: c.secondaryLabel),
                              const SizedBox(width: 8),
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    shown,
                                    style: freyaNumberStyle(
                                      17,
                                      color: c.label,
                                      weight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            if (status case final icon?) ...[
                              if (elapsed != null) const SizedBox(width: 10),
                              Tooltip(
                                message: statusLabel ?? '',
                                child: FreyaIcon(
                                  icon,
                                  key: const ValueKey('freya-top-bar-status'),
                                  size: 20,
                                  color: statusColor ?? c.secondaryLabel,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          // The chip never touches the first button, however wide large text makes it
          for (var i = 0; i < actions.length; i++) ...[
            const SizedBox(width: 8),
            actions[i],
          ],
        ],
      ),
    );
  }
}

/// A flat dumbbell drawn in code: Material's fitness_center glyph reads as an arrow ("↔") once rotated flat.
class FreyaDumbbellIcon extends StatelessWidget {
  const FreyaDumbbellIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size(size * 1.4, size), painter: _DumbbellPainter(color)),
  );
}

class _DumbbellPainter extends CustomPainter {
  _DumbbellPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final p = Paint()..color = color;
    final cy = h / 2;
    RRect bar(double x, double bw, double bh) => RRect.fromRectAndRadius(
      Rect.fromLTWH(x, cy - bh / 2, bw, bh),
      Radius.circular(bw * 0.35),
    );
    // Handle across the middle.
    canvas.drawRect(Rect.fromLTWH(w * 0.2, cy - h * 0.06, w * 0.6, h * 0.12), p);
    for (final mirror in [false, true]) {
      double x(double v, double bw) => mirror ? w - v - bw : v;
      // Inner big plate, outer small plate, end cap.
      canvas.drawRRect(bar(x(w * 0.2, w * 0.11), w * 0.11, h * 0.8), p);
      canvas.drawRRect(bar(x(w * 0.08, w * 0.1), w * 0.1, h * 0.56), p);
      canvas.drawRRect(bar(x(0, w * 0.06), w * 0.06, h * 0.22), p);
    }
  }

  @override
  bool shouldRepaint(_DumbbellPainter old) => old.color != color;
}

/// A text link's label: the text in the label colour, then a crimson chevron (audit A-009). Use inside TextButton.
class FreyaLinkLabel extends StatelessWidget {
  const FreyaLinkLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(text)),
        const SizedBox(width: 2),
        ExcludeSemantics(
          child: FreyaIcon(Icons.chevron_right_rounded, color: c.accentBright, size: 22),
        ),
      ],
    );
  }
}

/// Its content scrolls. While there is more below, the last bit fades out and the scroll bar shows, so a text that is cut
/// there doesn't look like the end.
class FreyaScrollMore extends StatefulWidget {
  const FreyaScrollMore({super.key, required this.child});

  final Widget child;

  @override
  State<FreyaScrollMore> createState() => _FreyaScrollMoreState();
}

class _FreyaScrollMoreState extends State<FreyaScrollMore> {
  /// Less than this is only the empty space at the end.
  static const _tail = 14.0;
  static const _fade = 32.0;

  final _scroll = ScrollController();
  bool _more = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _look(ScrollMetrics m) {
    final more = m.extentAfter > _tail;
    if (more != _more) {
      // The metrics can come in the middle of a layout
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _more = more);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: (n) => _look(n.metrics),
    child: NotificationListener<ScrollUpdateNotification>(
      onNotification: (n) => _look(n.metrics),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (box) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white,
            Colors.white,
            Colors.white.withValues(alpha: _more ? 0 : 1),
          ],
          stops: [0, 1 - (_fade / math.max(box.height, _fade)), 1],
        ).createShader(box),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: _more,
          child: SingleChildScrollView(controller: _scroll, child: widget.child),
        ),
      ),
    ),
  );
}
