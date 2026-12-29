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

// Freya (lamaral fork) — hook H11 (tool/lamaral/patches/20_hooks.py)

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Height of the Dashboard's measurements carousel, once a card has shown it needs more than the upstream box
/// (width / 1.1); null until then.
///
/// Upstream gives the carousel a fixed height and lets each chart card scroll inside it. A card taller than its box
/// takes every vertical drag that starts on it, so the Dashboard stops following the finger and bounces back
/// (Mateus, build 2026122804). With the carousel as tall as its tallest card, the card has nothing to scroll, does
/// not accept the drag, and the Dashboard scrolls.
///
/// Kept for the whole run and never lowered: the card is disposed when it scrolls far off, and a box that shrank and
/// grew again would move the list under the finger.
final freyaDashboardCarouselHeightProvider =
    NotifierProvider<FreyaDashboardCarouselHeight, double?>(
      FreyaDashboardCarouselHeight.new,
    );

class FreyaDashboardCarouselHeight extends Notifier<double?> {
  @override
  double? build() => null;

  /// Raises the height to [needed] (never lowers it).
  void fit(double needed) {
    if (state == null || needed > state!) {
      state = needed;
    }
  }
}

/// Wraps one card of the carousel: when the card's own vertical scroll view has content past its box, asks for the
/// box to grow by that much.
class FreyaFitCarouselCard extends ConsumerWidget {
  const FreyaFitCarouselCard({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (context, box) => NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          final overflow = n.metrics.maxScrollExtent - n.metrics.minScrollExtent;
          // depth 0: the card's own scroll view, not one nested further inside it.
          if (n.depth == 0 &&
              n.metrics.axis == Axis.vertical &&
              overflow > precisionErrorTolerance &&
              box.hasBoundedHeight) {
            ref
                .read(freyaDashboardCarouselHeightProvider.notifier)
                .fit((box.maxHeight + overflow).ceilToDouble());
          }
          return false;
        },
        child: child,
      ),
    );
  }
}
