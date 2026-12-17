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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §4, §5, §3.5; SECURITY-REVIEW W-F5

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/review.dart';
import 'package:wger/lamaral/watch/strings.dart';
import 'package:wger/lamaral/watch/turn_off.dart';

/// Settings → Freya: `Usar o Apple Watch` (opt-in, off by default), the session banner, other-account data,
/// `Iniciar no relógio`, `Revisar (n)` and `Desligar relógio`.
class FreyaWatchSettingsTiles extends ConsumerWidget {
  const FreyaWatchSettingsTiles({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    final s = ref.watch(freyaWatchStatusProvider);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SwitchListTile(
          key: const ValueKey('freya-watch-opt-in'),
          secondary: const Icon(Icons.watch_outlined),
          title: Text(watchOptIn(pt)),
          subtitle: Text(watchOptInHint(pt)),
          value: s.optedIn,
          onChanged: s.loggedIn
              ? (on) => unawaited(ref.read(freyaWatchSyncProvider).setOptIn(on))
              : null,
        ),
        if (s.sessionOpen)
          ListTile(
            key: const ValueKey('freya-watch-session-open'),
            leading: Icon(Icons.fitness_center, color: theme.colorScheme.primary),
            title: Text(watchSessionOpen(pt)),
          ),
        for (final name in s.mismatchNames)
          ListTile(
            leading: Icon(Icons.info_outline, color: theme.colorScheme.error),
            title: Text(
              watchOtherAccount(pt, name.isEmpty ? watchOtherAccountUnknown(pt) : name),
            ),
          ),
        if (s.optedIn)
          ListTile(
            key: const ValueKey('freya-watch-start'),
            leading: const Icon(Icons.play_circle_outline),
            title: Text(watchStart(pt)),
            onTap: () => unawaited(_start(context, ref, pt)),
          ),
        if (s.optedIn || s.review > 0)
          ListTile(
            key: const ValueKey('freya-watch-review'),
            leading: const Icon(Icons.rule),
            title: Text(watchReview(pt, s.review)),
            onTap: () => unawaited(
              Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => const WatchReviewScreen())),
            ),
          ),
        if (s.optedIn || s.unconfirmed > 0)
          ListTile(
            key: const ValueKey('freya-watch-turn-off'),
            leading: const Icon(Icons.watch_off_outlined),
            title: Text(watchTurnOff(pt)),
            subtitle: s.unconfirmed > 0 ? Text(watchUnconfirmed(pt, s.unconfirmed)) : null,
            onTap: () => unawaited(showWatchTurnOff(context, ref)),
          ),
      ],
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref, bool pt) async {
    final r = await ref.read(freyaWatchSyncProvider).startOnWatch();
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(switch (r) {
          WatchStartResult.started => watchStarted(pt),
          WatchStartResult.unavailable => watchUnavailable(pt),
          WatchStartResult.notInstalled => watchNotInstalled(pt),
        }),
      ),
    );
  }
}
