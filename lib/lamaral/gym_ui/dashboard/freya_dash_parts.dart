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

// The small parts the Dashboard's cards share: rows that open something, loading and "try again" states, the line chart.

import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// "Ter, 29 dez" / "Tue, Dec 29".
String freyaLongDate(BuildContext context, DateTime day) {
  final format = FreyaTexts.of(context).dayPattern;
  return freyaCapital(
    DateFormat(format, formatLocale(context).toString()).format(day).replaceAll('.', ''),
  );
}

/// "amanhã", "sex" within the week, then "12 jan"; [spoken]: "sexta-feira". Both are calendar days (date-only UTC).
String freyaDayFrom(BuildContext context, DateTime day, DateTime today, {bool spoken = false}) {
  final days = DateTime.utc(day.year, day.month, day.day).difference(today).inDays;
  final locale = formatLocale(context).toString();
  return switch (days) {
    0 => FreyaTexts.of(context).today,
    1 => FreyaTexts.of(context).tomorrow,
    < 7 => DateFormat(spoken ? 'EEEE' : 'EEE', locale).format(day).replaceAll('.', ''),
    _ => spoken ? freyaSpokenDate(context, day) : freyaShortDate(context, day),
  };
}

/// "22 dez" / "Dec 22".
String freyaShortDate(BuildContext context, DateTime day) => DateFormat(
  FreyaTexts.of(context).shortDatePattern,
  formatLocale(context).toString(),
).format(day).replaceAll('.', '');

/// "5 d", then "3 mai"; stands beside the icon for the last time.
String freyaShortAgo(BuildContext context, DateTime date) {
  DateTime cut(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  final days = cut(clock.now()).difference(cut(date)).inDays;
  if (days <= 0) {
    return FreyaTexts.of(context).today;
  }
  if (days <= 30) {
    return FreyaTexts.shortDays(days);
  }
  final short = freyaShortDate(context, date);
  return date.year == clock.now().year ? short : '$short ${date.year}';
}

/// "hoje", "ontem", "há 5 dias", then "em 3 de maio" (upstream's relativeDate isn't translated).
String freyaAgo(BuildContext context, DateTime date) {
  DateTime cut(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  final now = clock.now();
  final days = cut(now).difference(cut(date)).inDays;
  final t = FreyaTexts.of(context);
  final format = date.year == now.year ? t.spokenDatePattern : t.spokenDateYearPattern;
  return switch (days) {
    <= 0 => t.today,
    1 => t.yesterday,
    <= 30 => t.daysAgo(days),
    _ => t.onDate(DateFormat(format, formatLocale(context).toString()).format(date)),
  };
}

String freyaCapital(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// The date in full, for VoiceOver.
String freyaSpokenDate(BuildContext context, DateTime day) => DateFormat(
  FreyaTexts.of(context).spokenDayPattern,
  formatLocale(context).toString(),
).format(day);

/// "52 min", "1h 5min".
String freyaDurationText(Duration d) => d.inHours == 0
    ? FreyaTexts.minutes(d.inMinutes)
    : FreyaTexts.hoursMinutes(d.inHours, d.inMinutes.remainder(60));

/// "◆ 18  ↺ 52 min": the sets, and how long it took the last time.
class FreyaFacts extends StatelessWidget {
  const FreyaFacts(this.sets, {super.key, this.last});

  final int sets;
  final Duration? last;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    return Wrap(
      spacing: 18,
      runSpacing: 4,
      children: [
        FreyaFact('$sets', sets: true, label: FreyaTexts.of(context).sets(sets)),
        if (last != null)
          FreyaFact(
            freyaDurationText(last!),
            icon: Icons.history_rounded,
            label: t.lastTime(t.spokenDuration(last!)),
          ),
      ],
    );
  }
}

/// The Dashboard's card: 12 pt below it, content as wide as the card.
class FreyaDashCard extends StatelessWidget {
  const FreyaDashCard({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: FreyaChamferCard(
      padding: padding ?? const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );
}

/// A whole row that opens something, at least 44 pt high, with a chevron. [note] stands before the chevron, or below
/// the title where they don't fit side by side.
class FreyaLinkRow extends StatelessWidget {
  const FreyaLinkRow({
    super.key,
    required this.title,
    required this.onTap,
    this.note,
    this.titleLabel,
    this.noteLabel,
    this.style,
    this.header = false,
    this.icon,
    this.noteStyle,
  });

  final TextStyle? noteStyle;

  /// In place of the title, which VoiceOver still says.
  final IconData? icon;

  final String title;
  final String? note;

  /// What VoiceOver says instead, where the screen has only a number.
  final String? titleLabel;
  final String? noteLabel;
  final TextStyle? style;
  final VoidCallback onTap;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      button: true,
      header: header,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    if (icon != null)
                      FreyaFact(
                        title,
                        icon: icon,
                        label: titleLabel,
                        size: 24,
                        style: style ?? text.titleMedium,
                      )
                    else
                      Text(title, semanticsLabel: titleLabel, style: style ?? text.titleMedium),
                    if (note != null && noteStyle != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(note!, semanticsLabel: noteLabel, style: noteStyle),
                      )
                    else if (note != null)
                      Text(
                        note!,
                        semanticsLabel: noteLabel,
                        style: noteStyle ?? text.bodyMedium!.copyWith(color: c.secondaryLabel),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              FreyaIcon(Icons.chevron_right_rounded, color: c.secondaryLabel, size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

/// A card with a title, a line of text and at most one button: nothing there yet, or something went wrong.
class FreyaNoteCard extends StatelessWidget {
  const FreyaNoteCard({
    super.key,
    required this.title,
    this.text = '',
    this.titleLabel,
    this.caption,
    this.button,
    this.buttonLabel,
    this.icon,
    this.onPressed,
    this.primary = false,
    this.hero = false,
    this.sign,
    this.iconOnly = false,
    this.trailing,
  });

  /// The card's icon before its title.
  final IconData? sign;

  /// What VoiceOver says for a title that is only a sign.
  final String? titleLabel;
  final bool iconOnly;
  final Widget? trailing;

  final String? caption;
  final String title;
  final String text;
  final String? button;

  /// What VoiceOver says in place of a short [button].
  final String? buttonLabel;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;

  /// The title as large as a workout's name.
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final style = Theme.of(context).textTheme;
    return FreyaDashCard(
      children: [
        if (caption != null)
          Text(caption!, style: style.bodyMedium!.copyWith(color: c.secondaryLabel)),
        Row(
          children: [
            if (sign case final icon?) ...[
              FreyaIcon(
                icon,
                size: hero ? 30 : 24,
                color: c.secondaryLabel,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Semantics(
                header: true,
                child: caption == null && !hero
                    ? Text(title, semanticsLabel: titleLabel, style: style.titleMedium)
                    : Text(
                        title,
                        semanticsLabel: titleLabel,
                        style: freyaHeroStyle(context),
                        textScaler: freyaTitleScaler(context),
                      ),
              ),
            ),
            ?trailing,
          ],
        ),
        if (text.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(text, style: style.bodyMedium!.copyWith(color: c.secondaryLabel)),
        ],
        if (button != null) ...[
          const SizedBox(height: 14),
          if (primary)
            FreyaPrimaryButton(
              onPressed: onPressed,
              label: button!,
              spoken: buttonLabel,
              icon: icon,
              iconOnly: iconOnly,
            )
          else
            FreyaSecondaryButton(
              onPressed: onPressed,
              label: button!,
              spoken: buttonLabel,
              icon: icon,
              iconOnly: iconOnly,
            ),
        ],
      ],
    );
  }
}

/// The first card's big line.
TextStyle freyaHeroStyle(BuildContext context) =>
    Theme.of(context).textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w800, height: 1.15);

/// Titles are large already: past 1.6 their words would break in the middle (iOS holds its large titles back too).
TextScaler freyaTitleScaler(BuildContext context) =>
    MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.6);

/// Grey bars where the content will be. Still, so nothing on the page moves by itself.
class FreyaLoadingCard extends StatelessWidget {
  const FreyaLoadingCard({super.key, required this.title, this.heights = const [28, 16, 56]});

  final String title;
  final List<double> heights;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Semantics(
      container: true,
      label: FreyaTexts.of(context).loading(title),
      excludeSemantics: true,
      child: FreyaDashCard(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
          ),
          for (final (i, h) in heights.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: i == heights.length - 1 ? 1 : 0.6 + 0.15 * i,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.fill,
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                  ),
                  child: SizedBox(height: h),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A line through [values] with a dot on the last one. Decoration: the numbers stand beside it.
class FreyaSpark extends StatelessWidget {
  const FreyaSpark(this.values, {super.key});

  final List<num> values;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: const Size(112, 40),
      painter: _SparkPainter(values, FreyaColors.of(context).accentBright),
    ),
  );
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color);

  final List<num> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) {
      return;
    }
    const pad = 5.0;
    final low = values.reduce(math.min);
    final span = values.reduce(math.max) - low;
    final h = size.height - 2 * pad;
    Offset at(int i) => Offset(
      pad + (size.width - 2 * pad) * i / (values.length - 1),
      pad + (span == 0 ? h / 2 : h * (1 - (values[i] - low) / span)),
    );
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      )
      ..drawCircle(at(values.length - 1), 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values || old.color != color;
}
