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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.7

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/widget/strings.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

bool _ptOf(BuildContext context) => freyaIsPt(Localizations.maybeLocaleOf(context));

bool _isIos() => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// The tile's subtitle for a status (iOS only; elsewhere the widget can't exist).
String freyaWidgetTileSubtitle(bool pt, FreyaWidgetStatus s, {required bool ios}) {
  if (!ios || !s.available) {
    return widgetTileUnavailable(pt);
  }
  if (!s.supported) {
    return widgetTileNeedsIos17(pt);
  }
  return widgetTileCount(pt, s.placed, s.weightOn);
}

/// Settings → Freya → "Widget da Tela de Início".
class FreyaWidgetSettingsTile extends ConsumerWidget {
  const FreyaWidgetSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pt = _ptOf(context);
    final status = ref.watch(freyaWidgetStatusProvider);
    return ListTile(
      key: const ValueKey('freya-widget-tile'),
      leading: const Icon(Icons.widgets_outlined),
      title: Text(widgetTileTitle(pt)),
      subtitle: Text(freyaWidgetTileSubtitle(pt, status, ios: _isIos())),
      onTap: () => unawaited(
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => const FreyaWidgetSheet(),
        ),
      ),
    );
  }
}

/// Status, "Atualizar widget agora", how to add it, the privacy text and the not-medical footer.
class FreyaWidgetSheet extends ConsumerWidget {
  const FreyaWidgetSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pt = _ptOf(context);
    final s = ref.watch(freyaWidgetStatusProvider);
    final now = clock.now();
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widgetTileTitle(pt), style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(freyaWidgetTileSubtitle(pt, s, ios: _isIos())),
            Text(widgetSheetLastWrite(pt, s.lastWrite, now)),
            Text(widgetSheetDaysFetched(pt, s.daysFetchedAt, now)),
            Text(widgetSheetWeightOn(pt, s.weightOn)),
            if (s.lastError == 'app-group')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  widgetSheetError(pt),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('freya-widget-refresh'),
              icon: const Icon(Icons.refresh),
              label: Text(widgetSheetRefresh(pt)),
              onPressed: () => unawaited(ref.read(freyaWidgetSyncProvider).refreshNow()),
            ),
            const SizedBox(height: 16),
            Text(widgetSheetHowTo(pt)),
            const SizedBox(height: 12),
            Text(widgetSheetPrivacy(pt)),
            const SizedBox(height: 12),
            Text(widgetSheetNotMedical(pt), style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
