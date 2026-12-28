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

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/app_lock/module.dart';
import 'package:wger/lamaral/gym_ui/module.dart';
import 'package:wger/lamaral/live_activity/module.dart';
import 'package:wger/lamaral/passkeys/module.dart';
import 'package:wger/lamaral/reminders/module.dart';
import 'package:wger/lamaral/router.dart';
import 'package:wger/lamaral/surfaces.dart';
import 'package:wger/lamaral/watch/module.dart';
import 'package:wger/lamaral/widget/module.dart';

/// One per feature, in `lib/lamaral/<f>/module.dart` as `const <F>Module()`. Every member has a no-op default,
/// so a later plan can add a capability without breaking others.
abstract class FreyaFeatureModule {
  const FreyaFeatureModule();

  /// The features.conf name, e.g. 'reminders' (logs, tests, the roster cross-check).
  String get name;

  /// The feature's roster const, e.g. `bool get enabled => FreyaFeatures.reminders;` (convention 2 as amended in
  /// v3).
  bool get enabled;

  /// Called once by freyaProvider when enabled. Keep providers alive with ref.listen only, never ref.watch
  /// (a watch would rebuild freyaProvider and recreate the router).
  ///
  /// Synchronous by contract: freyaProvider catches only what start throws synchronously. Async work started here
  /// must handle its own errors (`unawaited(work().catchError(...))` or try/catch inside); never leave a future
  /// that can throw unawaited, or the error escapes as an uncaught zone error.
  void start(Ref ref) {}

  /// Called once by freyaProvider when NOT enabled: best-effort cleanup of an earlier build in which the feature
  /// was on (reminders: cancel its scheduled ids incl. repeating R8; widget: clear what Dart can reach). Must not
  /// throw; a MissingPluginException (native side stripped because the feature is off) is caught and logged at
  /// fine.
  Future<void> janitor(Ref ref) async {}

  /// Register or override router target handlers (called once per router, after the defaults).
  void registerRoutes(FreyaRouter router) {}

  /// Tiles for the Freya settings section (hook H6), in roster order.
  List<Widget> settingsTiles(BuildContext context) => const [];

  /// A gym-mode surface fed by hook H2. Null = none.
  FreyaWorkoutSurface? createWorkoutSurface(Ref ref) => null;

  /// Allow-list of the FIXED notification / lock-screen bodies the feature's Dart code produces (e.g. reminder
  /// texts), checked by LockScreenPolicy at schedule time. Not a render check of SwiftUI widget/activity views.
  /// Features with dynamic lock-screen content (Live Activity) return [] and police that content with their own
  /// byte caps + sentinel-weight test instead.
  List<String> get lockScreenTexts => const [];

  /// A widget FreyaAppShell (hook H7) stacks above the whole app, e.g. the app lock's overlay. Null = none.
  Widget? appOverlay(BuildContext context, WidgetRef ref) => null;

  /// Asked before an explicit logout (hook H9, lib/lamaral/logout.dart): false cancels it. Use for a warning the
  /// user must confirm, e.g. the watch's "N séries do relógio ainda não sincronizadas serão apagadas" (W-D11).
  /// Must not throw (an error counts as true, logged).
  Future<bool> confirmLogout(BuildContext context, WidgetRef ref) async => true;

  /// True while this feature hides the app (app lock). Watched by freyaUiLockedProvider: the app goes offstage
  /// and freyaAuthGateProvider reads pending, so router targets wait (erratum v3.3-c). Use ref.watch.
  bool locksUi(Ref ref) => false;
}

/// Every feature module that has landed, in features.conf order, UNCONDITIONALLY (convention 2 as amended in v3:
/// the v2 review's guarded `if (FreyaFeatures.x) const XModule(),` would keep an off feature's janitor from ever
/// running). Each feature adds one line:
///
///     const RemindersModule(),
///
/// freyaProvider calls `enabled ? start(ref) : janitor(ref)` on each. A getter on purpose: as a const list the
/// inner `const` trips unnecessary_const, and as a final variable the list trips prefer_const_declarations.
List<FreyaFeatureModule> get freyaModules => [
  // Feature module lines go here.
  const RemindersModule(),
  const LiveActivityModule(),
  const WidgetModule(),
  const PasskeysModule(),
  const AppLockModule(),
  const WatchModule(),
  const GymUiModule(),
];

/// Tests override the module list here; tearDown resets it to null.
@visibleForTesting
List<FreyaFeatureModule>? debugFreyaModules;

/// debugFreyaModules ?? freyaModules.
List<FreyaFeatureModule> get activeFreyaModules => debugFreyaModules ?? freyaModules;

/// activeFreyaModules where enabled: the modules that start, route, render tiles, get surfaces and lock-screen
/// texts.
Iterable<FreyaFeatureModule> get runningFreyaModules => activeFreyaModules.where((m) => m.enabled);
