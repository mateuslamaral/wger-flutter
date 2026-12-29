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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §14 (`Desligar relógio`), W-D11
// (logout warning); SECURITY-REVIEW W-F4

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/review.dart';
import 'package:wger/lamaral/watch/strings.dart';

bool _ptOf(BuildContext context) => freyaIsPt(Localizations.maybeLocaleOf(context));

/// Hook H9 for the watch (W-D11): with unsynced watch sets, `N séries do relógio ainda não sincronizadas serão
/// apagadas` · `Sair e apagar` / `Cancelar`; on confirm every watch file goes and `wipe:"all"` is sent. With none,
/// no dialog: the phone files go and only the routine is wiped (the watch keeps anything it never delivered).
Future<bool> watchConfirmLogout(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(freyaWatchSyncProvider);
  if (!sync.platformSupported) {
    return true;
  }
  final n = await sync.logoutCount();
  if (n.isEmpty) {
    await sync.onLogoutConfirmed(wipeAll: false);
    return true;
  }
  if (!context.mounted) {
    return false;
  }
  final pt = _ptOf(context);
  // Only what the phone itself would delete turns the logout into `wipe:"all"`. Sets that only the watch reports
  // stay there, as before the report existed: the dialog then says so and the logout wipes just the routine.
  final wipeAll = n.sets + n.sessions > 0 || n.sessionOpen;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('watch-logout-warning'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (n.sets + n.sessions > 0) Text(watchLogoutWarning(pt, n.sets, sessions: n.sessions)),
          if (n.watchUnsent > 0 || n.watchUnknown)
            Padding(
              padding: EdgeInsets.only(top: n.sets + n.sessions > 0 ? 8 : 0),
              child: Text(
                switch ((wipeAll, n.watchUnknown)) {
                  (true, true) => watchLogoutOnWatchUnknown(pt),
                  (true, false) => watchLogoutOnWatch(pt, n.watchUnsent),
                  (false, true) => watchLogoutWatchKeepsUnknown(pt),
                  (false, false) => watchLogoutWatchKeeps(pt, n.watchUnsent),
                },
                key: const ValueKey('watch-logout-on-watch'),
              ),
            ),
          if (n.sessionOpen)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                watchLogoutSessionOpen(pt),
                key: const ValueKey('watch-logout-session-open'),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(watchCancel(pt))),
        TextButton(
          key: const ValueKey('watch-logout-confirm'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(wipeAll ? watchLogoutConfirm(pt) : watchLogoutPlain(pt)),
        ),
      ],
    ),
  );
  if (ok != true) {
    return false;
  }
  await sync.onLogoutConfirmed(wipeAll: wipeAll);
  return true;
}

/// `Desligar relógio` (plan §14): at 0 unconfirmed items it confirms and sends `wipe:"all"`; otherwise it shows the
/// count and offers `Revisar`.
Future<void> showWatchTurnOff(BuildContext context, WidgetRef ref) async {
  final sync = ref.read(freyaWatchSyncProvider);
  await sync.refresh(export: false);
  if (!context.mounted) {
    return;
  }
  final pt = _ptOf(context);
  if (ref.read(freyaWatchStatusProvider).sessionOpen) {
    await _sessionOpenDialog(context, pt);
    return;
  }
  final left = ref.read(freyaWatchStatusProvider).unconfirmed;
  if (left > 0) {
    final review = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('watch-turn-off-pending'),
        title: Text(watchTurnOff(pt)),
        content: Text(watchUnconfirmed(pt, left)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(watchCancel(pt))),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(watchReviewTitle(pt)),
          ),
        ],
      ),
    );
    if (review == true && context.mounted) {
      unawaited(
        Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const WatchReviewScreen())),
      );
    }
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('watch-turn-off-confirm'),
      title: Text(watchTurnOff(pt)),
      content: Text(watchTurnOffBody(pt)),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(watchCancel(pt))),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(watchTurnOffConfirm(pt)),
        ),
      ],
    ),
  );
  if (ok != true) {
    return;
  }
  final r = await sync.turnOff();
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          r.sessionOpen
              ? watchTurnOffSessionOpen(pt)
              : r.unconfirmed == 0
              ? watchTurnedOff(pt)
              : watchUnconfirmed(pt, r.unconfirmed),
        ),
      ),
    );
  }
}

Future<void> _sessionOpenDialog(BuildContext context, bool pt) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    key: const ValueKey('watch-turn-off-session-open'),
    title: Text(watchTurnOff(pt)),
    content: Text(watchTurnOffSessionOpen(pt)),
    actions: [
      TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK')),
    ],
  ),
);
