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

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// Apple's drawing for each of Material's icons, and how much larger or smaller it has to be to look the same size.
final freyaAppleIcons = <IconData, (IconData, double)>{
  Icons.add_comment_outlined: (CupertinoIcons.plus_bubble, 1),
  Icons.add_rounded: (CupertinoIcons.plus, 0.9),
  Icons.album_outlined: (CupertinoIcons.smallcircle_circle, 1),
  Icons.arrow_downward_rounded: (CupertinoIcons.arrow_down, 0.88),
  Icons.arrow_forward_rounded: (CupertinoIcons.arrow_right, 0.88),
  Icons.arrow_upward_rounded: (CupertinoIcons.arrow_up, 0.88),
  Icons.bedtime_outlined: (CupertinoIcons.moon, 0.95),
  Icons.check_circle_rounded: (CupertinoIcons.checkmark_circle_fill, 1),
  Icons.check_rounded: (CupertinoIcons.checkmark_alt, 1.08),
  Icons.chevron_left: (CupertinoIcons.chevron_left, 0.75),
  Icons.chevron_left_rounded: (CupertinoIcons.chevron_left, 0.72),
  Icons.chevron_right: (CupertinoIcons.chevron_right, 0.75),
  Icons.chevron_right_rounded: (CupertinoIcons.chevron_right, 0.72),
  Icons.close: (CupertinoIcons.xmark, 0.88),
  Icons.close_rounded: (CupertinoIcons.xmark, 0.88),
  Icons.cloud_download_outlined: (CupertinoIcons.cloud_download, 1),
  Icons.cloud_queue: (CupertinoIcons.cloud, 1.03),
  Icons.cloud_upload_outlined: (CupertinoIcons.cloud_upload, 1),
  Icons.delete_outline_rounded: (CupertinoIcons.trash, 0.95),
  Icons.edit_calendar_rounded: (CupertinoIcons.calendar, 1),
  Icons.edit_rounded: (CupertinoIcons.pencil, 1.2),
  Icons.expand_less_rounded: (CupertinoIcons.chevron_up, 0.72),
  Icons.expand_more_rounded: (CupertinoIcons.chevron_down, 0.72),
  Icons.fast_forward_rounded: (CupertinoIcons.forward_fill, 0.75),
  Icons.keyboard_arrow_down_rounded: (CupertinoIcons.chevron_down, 0.8),
  Icons.list_alt_rounded: (CupertinoIcons.list_bullet, 1),
  Icons.menu: (CupertinoIcons.line_horizontal_3, 1),
  Icons.more_horiz_rounded: (CupertinoIcons.ellipsis, 0.95),
  Icons.photo_outlined: (CupertinoIcons.photo, 1),
  Icons.play_arrow_rounded: (CupertinoIcons.play_fill, 0.75),
  Icons.refresh: (CupertinoIcons.arrow_clockwise, 0.82),
  Icons.refresh_rounded: (CupertinoIcons.arrow_clockwise, 0.82),
  Icons.remove_rounded: (CupertinoIcons.minus, 0.9),
  Icons.schedule_rounded: (CupertinoIcons.clock, 0.97),
  Icons.search_rounded: (CupertinoIcons.search, 0.95),
  Icons.settings: (CupertinoIcons.gear_alt, 1.05),
  Icons.settings_outlined: (CupertinoIcons.gear_alt, 1.05),
  Icons.sports_score_rounded: (CupertinoIcons.flag_fill, 0.85),
  Icons.swap_horiz_rounded: (CupertinoIcons.arrow_right_arrow_left, 0.88),
  Icons.swap_vert_rounded: (CupertinoIcons.arrow_up_arrow_down, 0.88),
  Icons.timer_outlined: (CupertinoIcons.stopwatch, 0.95),
  Icons.tune_rounded: (CupertinoIcons.slider_horizontal_3, 1),
  Icons.undo_rounded: (CupertinoIcons.arrow_uturn_left, 0.92),
  Icons.warning_amber_rounded: (CupertinoIcons.exclamationmark_triangle, 0.95),
  Icons.warning_rounded: (CupertinoIcons.exclamationmark_triangle_fill, 1),
};

/// Material's, because Apple's set has no good match.
final freyaKeptIcons = <IconData>{
  Icons.alarm_off,
  Icons.broken_image_outlined,
  Icons.calculate_outlined,
  Icons.cloud_done_outlined,
  Icons.cloud_off,
  Icons.cloud_off_rounded,
  Icons.cloud_sync_outlined,
  Icons.emoji_events_outlined,
  Icons.event_repeat_rounded,
  Icons.history_rounded,
  Icons.monitor_heart_outlined,
  Icons.monitor_weight_outlined,
  Icons.restaurant_rounded,
  Icons.sentiment_dissatisfied_rounded,
  Icons.sentiment_neutral_rounded,
  Icons.sentiment_satisfied_alt_rounded,
  Icons.straighten_rounded,
  Icons.sync_problem,
  // The watch link's state in gym mode's top bar (CupertinoIcons has no watch).
  Icons.watch_off_outlined,
  Icons.watch_rounded,
};

/// Freya's own drawing stands for these.
final freyaDrawnIcons = <IconData>{Icons.fitness_center_rounded};

/// [size] at the user's text size, up to [max] times.
double freyaIconSize(BuildContext context, double size, {double max = 2}) =>
    size * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, max);

/// An icon as large as the text beside it: it grows with the user's text size, up to [max] times. [icon] is Material's
/// name for it; it is drawn the way Apple does where there is a match. It is an [Icon], so that upstream's tests still
/// find the ones that stand in its screens.
class FreyaIcon extends Icon {
  const FreyaIcon(
    IconData super.icon, {
    super.key,
    double? size,
    Color? color,
    super.semanticLabel,
    this.max = 2,
  }) : _size = size,
       _color = color;

  // Not Icon's own: its build would take them before the text size counts.
  final double? _size;
  final Color? _color;
  final double max;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon!;
    final theme = IconTheme.of(context);
    final side = freyaIconSize(context, _size ?? theme.size ?? 24, max: max);
    final color = _color ?? theme.color!;
    if (freyaDrawnIcons.contains(icon)) {
      return Semantics(
        label: semanticLabel,
        child: FreyaDumbbellIcon(size: side * 0.85, color: color),
      );
    }
    final apple = freyaAppleIcons[icon];
    if (apple == null) {
      return IconTheme.merge(
        data: IconThemeData(size: side, color: color),
        child: Builder(builder: (context) => super.build(context)),
      );
    }
    final (drawing, factor) = apple;
    // As wide as Material's, whatever the drawing's own size
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox.square(
        dimension: side,
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: side * 1.3,
          maxHeight: side * 1.3,
          child: Center(
            child: Icon(drawing, size: side * factor, color: color, semanticLabel: semanticLabel),
          ),
        ),
      ),
    );
  }
}
