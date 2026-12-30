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

// Freya's Dashboard ("Hoje"): one column of cards in the user's own order (settings), the day's workout first. Drawn in
// place of upstream's grid (gym_ui hook `dash` in dashboard.dart); which cards show, and where, stays upstream's.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/core/settings_dashboard_widgets_screen.dart';
import 'package:wger/core/widgets/app_bar.dart';
import 'package:wger/core/widgets/dashboard/calendar.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/reminders/providers.dart';

import '../freya_gym.dart';
import 'freya_dash_parts.dart';
import 'freya_metric_cards.dart';
import 'freya_today_card.dart';

/// The tab's and the page's name.
const freyaDashboardTitle = 'Hoje';

/// Freya's Dashboard with the [visible] cards in their order, or null to keep upstream's.
Widget? freyaDashboard(List<DashboardWidget> visible) => FreyaDashboard(visible);

class FreyaDashboard extends ConsumerStatefulWidget {
  const FreyaDashboard(this.visible, {super.key});

  final List<DashboardWidget> visible;

  @override
  ConsumerState<FreyaDashboard> createState() => _FreyaDashboardState();
}

class _FreyaDashboardState extends ConsumerState<FreyaDashboard> {
  late final AppLifecycleListener _lifecycle;
  late Timer _minute;
  late DateTime _day = _today();

  /// The device's calendar day, which food, weight and the calendar go by.
  static DateTime _today() {
    final now = clock.now();
    return DateTime(now.year, now.month, now.day);
  }

  @override
  void initState() {
    super.initState();
    _minute = _tick();
    _lifecycle = AppLifecycleListener(
      onPause: () => _minute.cancel(),
      onResume: () {
        _minute.cancel();
        _minute = _tick();
        _refresh();
      },
    );
  }

  Timer _tick() => Timer.periodic(const Duration(minutes: 1), (_) => _refresh());

  /// What changes by itself with time: a workout open for too long stops being open, and at midnight all of the page is
  /// about another day (freyaTodayProvider follows by itself only while training days are set).
  void _refresh() {
    ref.invalidate(freyaTodayProvider);
    setState(() => _day = _today());
  }

  @override
  void dispose() {
    _minute.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Iterable<Widget> _cards(DashboardWidget w) => switch (w) {
    // Not const: both read the clock, see _refresh.
    DashboardWidget.routines => [FreyaTodayCard(at: clock.now()), FreyaWeekCard(at: clock.now())],
    DashboardWidget.nutrition => const [FreyaFoodCard()],
    DashboardWidget.weight => const [FreyaWeightCard()],
    DashboardWidget.measurements => const [FreyaMeasurementsCard()],
    DashboardWidget.calendar => const [DashboardCalendarWidget()],
    DashboardWidget.trophies => const [FreyaTrophiesCard()],
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      // Every card stays built (as hook H11): none comes back at another height under the finger.
      child: SingleChildScrollView(
        key: const ValueKey('freya-dashboard'),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Column(
                // A new day: every card anew, the calendar on it.
                key: ValueKey(_day),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Header(),
                  const SizedBox(height: 16),
                  for (final w in widget.visible) ..._cards(w),
                  FreyaDashCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    children: [
                      FreyaLinkRow(
                        title: 'Organizar',
                        style: Theme.of(context).textTheme.bodyLarge,
                        onTap: () => unawaited(
                          Navigator.of(
                            context,
                          ).pushNamed(ConfigureDashboardWidgetsScreen.routeName),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// "Hoje", the date, and upstream's own sync and settings buttons.
/// What the cloud button in the header is called: [label], or in Portuguese, which upstream doesn't have yet.
String freyaSyncName(BuildContext context, String label) {
  if (Localizations.localeOf(context).languageCode != 'pt') {
    return label;
  }
  final i18n = AppLocalizations.of(context);
  return {
        i18n.syncStatusConnected: 'Sincronizado',
        i18n.syncStatusConnecting: 'Conectando',
        i18n.syncStatusDisconnected: 'Sem conexão',
        i18n.syncStatusUploading: 'Enviando',
        i18n.syncStatusDownloading: 'Recebendo',
        i18n.syncStatusSyncing: 'Sincronizando',
        i18n.syncStatusError: 'Erro de sincronização',
      }[label] ??
      label;
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    // Upstream's app bar holds what the buttons do (reconnecting, the settings menu); only its first one, the card
    // settings, moved to the end of the page.
    final actions = (const MainAppBar(freyaDashboardTitle).build(context, ref) as AppBar).actions!;
    final side = 44 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.3);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  freyaDashboardTitle,
                  style: text.headlineLarge!.copyWith(fontWeight: FontWeight.w800, height: 1.1),
                  textScaler: freyaTitleScaler(context),
                ),
              ),
              Text(
                freyaLongDate(context, ref.watch(freyaTodayProvider), short: freyaBigText(context)),
                style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
              ),
            ],
          ),
        ),
        IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              foregroundColor: c.label,
              backgroundColor: c.fill,
              iconSize: 22,
              fixedSize: Size.square(side),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadius.all(Radius.circular(12)),
                side: BorderSide(color: c.label.withValues(alpha: 0.08)),
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in actions.skip(1)) ...[const SizedBox(width: 8), a],
            ],
          ),
        ),
      ],
    );
  }
}
