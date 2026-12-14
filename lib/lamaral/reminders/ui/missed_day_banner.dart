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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/weekly_summary_screen.dart';

/// Wraps the dashboard routines card (private anchor, 30_reminders.py): a missed-day card above it once the
/// first sync of this open is in; otherwise only the child (freya-reminders-PLAN.md §9.2).
class FreyaMissedDayBanner extends ConsumerWidget {
  const FreyaMissedDayBanner({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final banner = ref.watch(missedBannerProvider);
    if (banner == null) {
      return child;
    }
    final l = reminderLangOf(context);
    final scheme = Theme.of(context).colorScheme;
    final onColor = scheme.onErrorContainer;
    final buttonStyle = TextButton.styleFrom(foregroundColor: onColor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          key: const ValueKey('freya-banner'),
          color: scheme.errorContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                iconColor: onColor,
                textColor: onColor,
                leading: const Icon(Icons.event_busy),
                title: Text(bannerMissed(l, banner.missed)),
              ),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('freya-banner-view'),
                    style: buttonStyle,
                    onPressed: () => unawaited(
                      Navigator.of(context).push(
                        FreyaWeeklySummaryScreen.route(weekStart: banner.weekStart),
                      ),
                    ),
                    child: Text(bannerView(l)),
                  ),
                  TextButton(
                    key: const ValueKey('freya-banner-dismiss'),
                    style: buttonStyle,
                    onPressed: () => unawaited(
                      ref
                          .read(bannerDismissalProvider.notifier)
                          .dismiss(BannerDismissal(banner.weekStart, banner.missed)),
                    ),
                    child: Text(bannerDismiss(l)),
                  ),
                ],
              ),
            ],
          ),
        ),
        child,
      ],
    );
  }
}
