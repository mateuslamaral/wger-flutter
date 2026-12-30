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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §5, §14

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/database/powersync/database.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/watch/export_sync.dart';
import 'package:wger/lamaral/watch/gym_link.dart';
import 'package:wger/lamaral/watch/import.dart';
import 'package:wger/lamaral/watch/paths.dart';
import 'package:wger/lamaral/watch/protocol.dart';
import 'package:wger/lamaral/watch/settings_tile.dart';
import 'package:wger/lamaral/watch/turn_off.dart';

final _logger = Logger('Freya.watch.module');

/// The Apple Watch link, phone side (plan §5): routine export to the watch, the inbox import with the local
/// ledger and server-confirmed acks, Revisar, the opt-in, `Desligar relógio` and the logout warning.
class WatchModule extends FreyaFeatureModule {
  const WatchModule();

  @override
  String get name => 'watch';

  @override
  bool get enabled => FreyaFeatures.watch;

  /// Keeps the controller and gym mode's side of Together alive (listen, never watch).
  @override
  void start(Ref ref) {
    ref.listen(freyaWatchSyncProvider, (_, _) {});
    ref.listen(freyaGymLinkProvider, (_, _) {});
  }

  /// watch=off (plan §14, contract item 11): drain `freya_watch/inbox/` with the same pure-Dart import (no native
  /// channel), then delete `freya_watch/`. Never throws.
  @override
  Future<void> janitor(Ref ref) async {
    try {
      final paths = await ref.read(freyaWatchPathsProvider.future);
      if (!paths.root.existsSync()) {
        return;
      }
      String? owner;
      try {
        final a = await ref.read(authProvider.future).timeout(const Duration(seconds: 20));
        if (a.status == AuthStatus.loggedIn) {
          owner = watchOwnerTag(a.serverUrl, a.credential?.userId);
        }
      } catch (e) {
        _logger.fine('watch janitor: auth not ready (${e.runtimeType})');
      }
      final optIn = await ref.read(freyaWatchOptInStoreProvider).read();
      await watchDrainAndDelete(
        paths: paths,
        db: ref.read(driftPowerSyncDatabase),
        owner: owner,
        optedIn: owner != null && optIn == owner,
      );
      await ref.read(freyaWatchOptInStoreProvider).write(null);
    } catch (e) {
      _logger.fine('watch janitor failed (${e.runtimeType})');
    }
  }

  @override
  List<Widget> settingsTiles(BuildContext context) => const [FreyaWatchSettingsTiles()];

  /// W-D11 / hook H9.
  @override
  Future<bool> confirmLogout(BuildContext context, WidgetRef ref) =>
      watchConfirmLogout(context, ref);

  // lockScreenTexts: [] (contract v3 convention 5): the watch feature's Dart code schedules no notification and
  // updates no lock-screen surface. The watch's own texts (xcstrings, intent results) are Swift-side and are
  // policed there (plan §7.2, W-F7).
  // createWorkoutSurface: none (gym mode on the phone is unchanged, plan §5).
}
