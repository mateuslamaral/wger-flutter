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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8 (S5)

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/lamaral/app_lock/controller.dart';
import 'package:wger/lamaral/app_lock/strings.dart';
import 'package:wger/lamaral/app_lock/widgets.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/strings.dart';
import 'package:wger/lamaral/surfaces.dart';

final _logger = Logger('FreyaAppLock');

/// "Bloquear com Face ID" (plan §8.2): off by default; native cover + Flutter overlay; router targets wait while
/// locked (locksUi → freyaAuthGateProvider pending).
class AppLockModule extends FreyaFeatureModule {
  const AppLockModule();

  @override
  String get name => 'app_lock';

  @override
  bool get enabled => FreyaFeatures.appLock;

  @override
  void start(Ref ref) {
    ref.listen(freyaAppLockControllerProvider, (_, _) {});
    ref.listen(freyaGymActivityProvider, (_, _) {});
    final controller = ref.read(freyaAppLockControllerProvider.notifier)
      ..unlockReason = () => appLockReason(freyaIsPt(PlatformDispatcher.instance.locale));
    unawaited(
      controller.start().catchError((Object e, StackTrace st) {
        _logger.warning('app lock failed to start', e, st);
      }),
    );
  }

  @override
  bool locksUi(Ref ref) => ref.watch(freyaAppLockControllerProvider.select((s) => s.locked));

  @override
  Widget? appOverlay(BuildContext context, WidgetRef ref) => const FreyaLockOverlay();

  @override
  List<Widget> settingsTiles(BuildContext context) => const [FreyaAppLockTile()];

  @override
  FreyaWorkoutSurface? createWorkoutSurface(Ref ref) => FreyaGymActivitySurface(ref);
}

/// Feeds the gym pause (C10c): gym mode visibility + its last activity (workout start, a rest timer start, a set
/// newly marked done). Never shows anything.
class FreyaGymActivitySurface extends FreyaWorkoutSurface {
  FreyaGymActivitySurface(this._ref);

  final Ref _ref;
  int? _doneCount;

  @override
  void onState(FreyaGymSnapshot s) {
    final st = s.state;
    DateTime? latest = st.workoutStart;
    var done = 0;
    for (final p in st.progress.values) {
      if (p.done) {
        done++;
      }
      final t = p.timerStartedAt;
      if (t != null && t.isAfter(latest!)) {
        latest = t;
      }
    }
    final before = _doneCount;
    _doneCount = done;
    if (before != null && done > before) {
      latest = clock.now();
    }
    try {
      _ref.read(freyaGymActivityProvider.notifier).report(visible: s.visible, activity: latest);
    } catch (e, st) {
      _logger.fine('gym activity not recorded', e, st);
    }
  }

  @override
  Future<void> flush() async {}
}
