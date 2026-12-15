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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/app_lock/channel.dart';
import 'package:wger/lamaral/app_lock/controller.dart';
import 'package:wger/lamaral/app_lock/strings.dart';
import 'package:wger/lamaral/strings.dart';

/// The Flutter half of the lock (the native cover is the other): shown by FreyaAppShell over the app, which is
/// itself excluded from semantics and offstage while locked.
class FreyaLockOverlay extends ConsumerWidget {
  const FreyaLockOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked = ref.watch(freyaAppLockControllerProvider.select((s) => s.locked));
    if (!locked) {
      return const SizedBox.shrink();
    }
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    return Positioned.fill(
      child: Material(
        key: const Key('freyaLockOverlay'),
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock, size: 48),
                const SizedBox(height: 16),
                Text(appLockLockedTitle(pt), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 24),
                ElevatedButton(
                  key: const Key('freyaLockUnlock'),
                  onPressed: () =>
                      unawaited(ref.read(freyaAppLockControllerProvider.notifier).unlock()),
                  child: Text(appLockUnlockButton(pt)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// null = can evaluate; otherwise why not.
final freyaAppLockAvailabilityProvider = FutureProvider.autoDispose<FreyaLockAuthResult?>(
  (ref) => ref.read(freyaAppLockChannelProvider).canEvaluate(),
);

/// Settings tile "Bloquear com Face ID" (hook H6). Each change needs one authentication (C10b).
class FreyaAppLockTile extends ConsumerStatefulWidget {
  const FreyaAppLockTile({super.key});

  @override
  ConsumerState<FreyaAppLockTile> createState() => _FreyaAppLockTileState();
}

class _FreyaAppLockTileState extends ConsumerState<FreyaAppLockTile> {
  bool _busy = false;

  Future<void> _toggle(bool on) async {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    setState(() => _busy = true);
    final ok = await ref
        .read(freyaAppLockControllerProvider.notifier)
        .setEnabledByUser(on, reason: appLockToggleReason(pt));
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(appLockToggleFailed(pt))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pt = freyaIsPt(Localizations.maybeLocaleOf(context));
    final lock = ref.watch(freyaAppLockControllerProvider);
    final availability = ref.watch(freyaAppLockAvailabilityProvider);
    final reason = availability.asData?.value;
    final usable = availability.hasValue && reason == null && lock.ready;
    final help = switch (reason) {
      FreyaLockAuthResult.passcodeNotSet => appLockNoPasscode(pt),
      null => appLockTileHelp(pt),
      _ => appLockUnavailable(pt),
    };
    return SwitchListTile(
      key: const Key('freyaAppLockTile'),
      secondary: const Icon(Icons.lock_outline),
      title: Text(appLockTileTitle(pt)),
      subtitle: Text(help),
      isThreeLine: true,
      value: lock.enabled,
      onChanged: (!usable || _busy) ? null : _toggle,
    );
  }
}
