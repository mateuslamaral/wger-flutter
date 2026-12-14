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

import 'package:app_links/app_links.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/keys.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/widgets/sync_status_dialog.dart';
import 'package:wger/features/account/widgets/settings.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/gym_mode.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/modules.dart';
import 'package:wger/lamaral/router.dart';

export 'feature_roster.dart';
export 'modules.dart';
export 'privacy.dart';
export 'router.dart';
export 'settings_section.dart';
export 'shared/training_days.dart';
export 'strings.dart';
export 'surfaces.dart';

final _logger = Logger('Freya.runtime');

/// How long a link waits for the routine list before giving up.
const _routinesTimeout = Duration(seconds: 5);

/// Where links and launch payloads come from.
class FreyaRouterSources {
  const FreyaRouterSources({this.links, this.initialLink, this.launchPayload});

  /// iOS/Android: AppLinks().uriLinkStream / getInitialLink, FLN getNotificationAppLaunchDetails (payload only if
  /// didNotificationLaunchApp). Web/desktop: none.
  factory FreyaRouterSources.platform() {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.android)) {
      return const FreyaRouterSources();
    }
    final appLinks = AppLinks();
    return FreyaRouterSources(
      links: appLinks.uriLinkStream,
      initialLink: appLinks.getInitialLink,
      launchPayload: () async {
        final details = await FlutterLocalNotificationsPlugin().getNotificationAppLaunchDetails();
        if (details == null || !details.didNotificationLaunchApp) {
          return null;
        }
        return details.notificationResponse?.payload;
      },
    );
  }

  final Stream<Uri>? links;
  final Future<Uri?> Function()? initialLink;
  final Future<String?> Function()? launchPayload;
}

final freyaRouterSourcesProvider = Provider<FreyaRouterSources>(
  (ref) => FreyaRouterSources.platform(),
);

/// The navigator the router pushes on (overridable in tests).
final freyaNavigatorProvider = Provider<NavigatorState? Function()>(
  (ref) =>
      () => navigatorKey.currentState,
);

/// authProvider: loading → pending, loggedIn → open, anything else → closed.
final freyaAuthGateProvider = Provider<FreyaAuthGate>((ref) {
  final auth = ref.watch(authProvider);
  if (!auth.hasValue) {
    return auth.hasError ? FreyaAuthGate.closed : FreyaAuthGate.pending;
  }
  return auth.value!.status == AuthStatus.loggedIn ? FreyaAuthGate.open : FreyaAuthGate.closed;
});

/// What the default gym handler does with a gym link (DG9).
sealed class FreyaGymDecision {
  const FreyaGymDecision();
}

/// Gym mode is already visible: a link never replaces a running session.
final class FreyaGymNoop extends FreyaGymDecision {
  const FreyaGymNoop();
}

final class FreyaGymOpen extends FreyaGymDecision {
  const FreyaGymOpen(this.args);

  final GymModeArguments args;
}

final class FreyaGymRoutineOnly extends FreyaGymDecision {
  const FreyaGymRoutineOnly(this.routineId);

  final int routineId;
}

final class FreyaGymHome extends FreyaGymDecision {
  const FreyaGymHome();
}

/// Pure resolver used by the gym handler. Iteration = the explicit one, else upstream's rule
/// `routine.getIteration(date: now) ?? 1`; the (iteration, day) pair must exist in dayDataGym, because
/// GymModeState.dayDataGym takes `.first` of it.
FreyaGymDecision freyaResolveGym(
  FreyaGymTarget t, {
  required bool gymVisible,
  required Routine? routine,
  required DateTime now,
}) {
  if (gymVisible) {
    return const FreyaGymNoop();
  }
  if (routine == null) {
    return const FreyaGymHome();
  }
  final iteration = t.iteration ?? routine.getIteration(date: now) ?? 1;
  final exists = routine.dayDataGym.any((d) => d.iteration == iteration && d.day?.id == t.dayId);
  return exists
      ? FreyaGymOpen(GymModeArguments(t.routineId, t.dayId, iteration))
      : FreyaGymRoutineOnly(t.routineId);
}

void _home(Ref ref, NavigatorState nav, FreyaTarget t) {
  nav.popUntil((route) => route.isFirst);
}

/// Listens (not just reads) while waiting: Riverpod 3 pauses providers nobody listens to, so a bare read of
/// the future could wait forever on a cold start before any screen watches the routines.
Future<Routine?> _findRoutine(Ref ref, int id) async {
  final sub = ref.listen(routinesRiverpodProvider.future, (_, _) {});
  try {
    final state = await sub.read().timeout(_routinesTimeout);
    return state.findByIdOrNull(id);
  } finally {
    sub.close();
  }
}

Future<void> _openRoutine(Ref ref, NavigatorState nav, int id) async {
  try {
    final routine = await _findRoutine(ref, id);
    if (!nav.mounted) {
      return;
    }
    if (routine == null) {
      nav.popUntil((route) => route.isFirst);
      return;
    }
    unawaited(nav.pushNamed(RoutineScreen.routeName, arguments: id));
  } catch (e, st) {
    _logger.warning('routine link failed', e, st);
  }
}

Future<void> _openGym(Ref ref, NavigatorState nav, FreyaGymTarget t) async {
  try {
    if (ref.read(gymModeVisibleProvider)) {
      return;
    }
    final routine = await _findRoutine(ref, t.routineId);
    if (!nav.mounted) {
      return;
    }
    final decision = freyaResolveGym(
      t,
      gymVisible: ref.read(gymModeVisibleProvider),
      routine: routine,
      now: clock.now(),
    );
    switch (decision) {
      case FreyaGymNoop():
        return;
      case FreyaGymOpen(:final args):
        unawaited(nav.pushNamed(GymModeScreen.routeName, arguments: args));
      case FreyaGymRoutineOnly(:final routineId):
        unawaited(nav.pushNamed(RoutineScreen.routeName, arguments: routineId));
      case FreyaGymHome():
        nav.popUntil((route) => route.isFirst);
    }
  } catch (e, st) {
    _logger.warning('gym link failed', e, st);
  }
}

/// Defaults (DG9, DG10):
/// - routine → RoutineScreen(id) if the routine exists (routinesRiverpodProvider.future, 5 s timeout), else home;
/// - gym → DG9 (visible → no-op; resolve + validate iteration → GymModeScreen; else RoutineScreen; unknown → home);
/// - weight → WeightScreen; sync → showDialog(SyncStatusDialog());
/// - settings → SettingsPage;
/// - week, settings/reminders, home → pop to first route (until a module registers week / settings/reminders).
/// Handlers read routines + gym visibility from the Ref they are called with.
Map<String, FreyaRouteHandler> freyaDefaultRouteHandlers() => {
  'routine': (ref, nav, t) =>
      unawaited(_openRoutine(ref, nav, (t as FreyaRoutineTarget).routineId)),
  'gym': (ref, nav, t) => unawaited(_openGym(ref, nav, t as FreyaGymTarget)),
  'weight': (ref, nav, t) => unawaited(nav.pushNamed(WeightScreen.routeName)),
  'sync': (ref, nav, t) =>
      unawaited(showDialog<void>(context: nav.context, builder: (_) => const SyncStatusDialog())),
  'settings': (ref, nav, t) => unawaited(nav.pushNamed(SettingsPage.routeName)),
  'week': _home,
  'settings/reminders': _home,
  'home': _home,
};

/// The Freya runtime MainApp keeps alive (hook H1).
class FreyaRuntime {
  const FreyaRuntime({required this.router});

  final FreyaRouter router;
}

/// Read once by MainApp (H1). Nobody edits it (convention 2). In order:
/// 1. build the router with the default handlers;
/// 2. each enabled module: `registerRoutes(router)`, then `start(ref)` (errors logged, never thrown);
/// 3. each disabled module: `unawaited(janitor(ref))` (errors logged, never thrown);
/// 4. `ref.listen(freyaAuthGateProvider, …, fireImmediately: true)`;
/// 5. `unawaited(router.start())`; `ref.onDispose(router.dispose)`.
final freyaProvider = Provider<FreyaRuntime>((ref) {
  final sources = ref.read(freyaRouterSourcesProvider);
  final router = FreyaRouter(
    ref: ref,
    navigator: ref.read(freyaNavigatorProvider),
    handlers: freyaDefaultRouteHandlers(),
    links: sources.links,
    initialLink: sources.initialLink,
    launchPayload: sources.launchPayload,
  );
  for (final m in activeFreyaModules) {
    if (m.enabled) {
      try {
        m.registerRoutes(router);
        m.start(ref);
      } catch (e, st) {
        _logger.warning('module ${m.name} failed to start', e, st);
      }
    } else {
      unawaited(_runJanitor(m, ref));
    }
  }
  ref.listen<FreyaAuthGate>(
    freyaAuthGateProvider,
    (_, gate) => router.setAuth(gate),
    fireImmediately: true,
  );
  unawaited(router.start());
  ref.onDispose(() => unawaited(router.dispose()));
  return FreyaRuntime(router: router);
});

Future<void> _runJanitor(FreyaFeatureModule m, Ref ref) async {
  try {
    await m.janitor(ref);
  } on MissingPluginException catch (e) {
    _logger.fine('janitor of ${m.name}: native side absent ($e)');
  } catch (e, st) {
    _logger.fine('janitor of ${m.name} failed', e, st);
  }
}
