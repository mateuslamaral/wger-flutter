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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md

import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

/// The app's sign for a set: the diamond of the set page, [open] while still to do.
class FreyaSetIcon extends StatelessWidget {
  const FreyaSetIcon({
    super.key,
    this.size = 11,
    this.open = false,
    this.color,
    this.inText = false,
  });

  final double size;
  final bool open;
  final Color? color;

  /// Inside a text, which makes it larger itself.
  final bool inText;

  @override
  Widget build(BuildContext context) {
    final c = color ?? FreyaColors.of(context).secondaryLabel;
    final side = inText ? size : freyaIconSize(context, size);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side * 0.2),
      child: Transform.rotate(
        angle: 0.7854,
        child: Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            color: open ? null : c,
            border: Border.all(color: c, width: 1.5),
          ),
        ),
      ),
    );
  }
}

/// A number with its icon: "◆ 18", "↺ 52 min". VoiceOver says [label].
class FreyaFact extends StatelessWidget {
  const FreyaFact(
    this.text, {
    super.key,
    this.icon,
    this.sets = false,
    this.label,
    this.style,
    this.color,
    this.size = 18,
  });

  final String text;
  final IconData? icon;

  /// The number of sets: their diamond in place of an icon.
  final bool sets;
  final String? label;
  final TextStyle? style;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Semantics(
      label: label,
      excludeSemantics: label != null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sets) FreyaSetIcon(color: color),
          if (icon != null) FreyaIcon(icon!, size: size, color: color ?? c.secondaryLabel),
          if (text.isNotEmpty) ...[
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                text,
                style:
                    style ??
                    Theme.of(context).textTheme.bodyMedium!.copyWith(color: c.secondaryLabel),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A square button with an icon, as high as the big one beside it.
class FreyaIconTile extends StatelessWidget {
  const FreyaIconTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        child: Material(
          color: c.fill,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            side: BorderSide(color: c.label.withValues(alpha: 0.08)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: FreyaIcon(icon, color: c.label, size: 28, max: 1.5),
            ),
          ),
        ),
      ),
    );
  }
}
