"""20_hooks: the shared hook layer H1–H9 + the three Swift appends (freya-SHARED-CONTRACT.md v3).

Only this file may touch the shared anchors. 20_hooks.py never changes per feature. Features add tagged lines to
the committed snippets (DG4), e.g.
  freya_widgets.swift:  `    FreyaWorkoutWidget() // @feature(live_activity)`
  freya_plugins.swift:  `    if #available(iOS 16.2, *) { FreyaWorkoutActivityPlugin.register(with: registry) } // @feature(live_activity)`
append_file drops the tagged lines of disabled features, so an off feature's types are never named.
Every anchor is quoted from pristine HEAD and must match exactly once.
"""
from patchlib import append_file, insert_after, insert_before, replace

MAIN = 'lib/main.dart'
CTRL = 'lib/features/routines/notifications/workout_notification_controller.dart'
SERVICE = 'lib/features/routines/notifications/workout_notification_service.dart'
SETTINGS = 'lib/features/account/widgets/settings.dart'
L10N_IMPORT = "import 'package:wger/l10n/generated/app_localizations.dart';\n"

# H1 — the Freya runtime (router + enabled features), kept alive by MainApp
insert_after(MAIN, "import 'package:wger/l10n/localizations_delegates.dart';\n",
             "import 'package:wger/lamaral/lamaral.dart'; // lamaral:hooks:h1-import\n",
             'lamaral:hooks:h1-import')
insert_after(MAIN, "    ref.watch(workoutNotificationControllerProvider);\n",
             "    // lamaral:hooks:h1-watch Freya runtime: router + enabled features (lib/lamaral)\n"
             "    ref.watch(freyaProvider);\n",
             'lamaral:hooks:h1-watch')

# H2 — gym-mode state fan-out + #1409 passthrough (restVisible)
insert_after(CTRL, L10N_IMPORT,
             "import 'package:wger/lamaral/surfaces.dart'; // lamaral:hooks:h2-import\n",
             'lamaral:hooks:h2-import')
insert_after(CTRL, "  final _restActivity = RestLiveActivity();\n",
             "  late final FreyaWorkoutSurfaces _freya = FreyaWorkoutSurfaces(_ref); // lamaral:hooks:h2-field\n",
             'lamaral:hooks:h2-field')
replace(CTRL,
        "    _restActivity.update(\n"
        "      state,\n"
        "      visible: _ref.read(gymModeVisibleProvider),\n"
        "      label: i18n.pause,\n"
        "    );\n",
        "    _restActivity.update(\n"
        "      state,\n"
        "      visible: _freya.restVisible(_ref.read(gymModeVisibleProvider)), // lamaral:hooks:h2-call\n"
        "      label: i18n.pause,\n"
        "    );\n"
        "    _freya.onState(\n"
        "      FreyaGymSnapshot(\n"
        "        state: state,\n"
        "        visible: _ref.read(gymModeVisibleProvider),\n"
        "        inForeground: inForeground,\n"
        "        resumed: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,\n"
        "        i18n: i18n,\n"
        "        locale: locale,\n"
        "      ),\n"
        "    );\n",
        'lamaral:hooks:h2-call')
insert_after(CTRL, "      await _queue;\n",
             "      await _freya.flush(); // lamaral:hooks:h2-flush\n",
             'lamaral:hooks:h2-flush')

# H3 — Freya's plugins on the main engine, after the whole #1409 registration block (unconditional)
insert_after('ios/Runner/AppDelegate.swift',
             "    if #available(iOS 16.2, *),\n"
             "      let registrar = engineBridge.pluginRegistry.registrar(forPlugin: \"RestActivityPlugin\") {\n"
             "      RestActivityPlugin.register(with: registrar)\n"
             "    }\n",
             "    FreyaPlugins.register(with: engineBridge.pluginRegistry) // lamaral:hooks:h3\n",
             'lamaral:hooks:h3')

# H4 — Freya's widgets in the extension's bundle
replace('ios/RestActivity/RestWidget.swift',
        "  var body: some Widget { WgerRestWidget() }\n",
        "  var body: some Widget {\n"
        "    WgerRestWidget()\n"
        "    FreyaWidgets.all // lamaral:hooks:h4\n"
        "  }\n",
        'lamaral:hooks:h4')

# H5 — foreground notification taps (freya: payloads only) to the router
insert_after(SERVICE, L10N_IMPORT,
             "import 'package:wger/lamaral/router.dart'; // lamaral:hooks:h5-import\n",
             'lamaral:hooks:h5-import')
insert_before(SERVICE,
              "          onDidReceiveBackgroundNotificationResponse: workoutNotificationBackgroundHandler,\n",
              "          onDidReceiveNotificationResponse: freyaNotificationTap, // lamaral:hooks:h5-tap\n",
              'lamaral:hooks:h5-tap')

# H6 — the Freya settings section, after Apple Health in the "Data" block
insert_after(SETTINGS, L10N_IMPORT,
             "import 'package:wger/lamaral/settings_section.dart'; // lamaral:hooks:h6-import\n",
             'lamaral:hooks:h6-import')
insert_after(SETTINGS, "            const HealthSyncSettingsTile(),\n",
             "            const FreyaSettingsSection(), // lamaral:hooks:h6-section\n",
             'lamaral:hooks:h6-section')

# H7 — the Freya app shell around MaterialApp's child: module overlays (app lock) + offstage while locked
insert_before(MAIN, "import 'package:wger/theme/dynamic_color.dart';\n",
             "import 'package:wger/lamaral/shell.dart'; // lamaral:hooks:h7-import\n",
             'lamaral:hooks:h7-import')
replace(MAIN,
        "              builder: (context, child) => LegacyMaterialScope(ink: false, child: child!),\n",
        "              // lamaral:hooks:h7-shell Freya app shell (lib/lamaral/shell.dart)\n"
        "              builder: (context, child) =>\n"
        "                  FreyaAppShell(child: LegacyMaterialScope(ink: false, child: child!)),\n",
        'lamaral:hooks:h7-shell')

# S1–S3 — Swift appends (tag-filtered by features.conf)
append_file('ios/RestActivity/RestAttributes.swift', 'swift/freya_shared_attributes.swift',
            'lamaral:hooks:swift-shared', require_imports={'ActivityKit', 'Foundation'})
append_file('ios/RestActivity/RestActivityPlugin.swift', 'swift/freya_plugins.swift',
            'lamaral:hooks:swift-plugins', require_imports={'ActivityKit', 'Flutter'})
append_file('ios/RestActivity/RestWidget.swift', 'swift/freya_widgets.swift',
            'lamaral:hooks:swift-widgets', require_imports={'SwiftUI', 'WidgetKit'})

# H8 — work that must run in didFinishLaunching, before the Flutter engine (watch plan v5 §3.3 "h4"; renumbered H8
# because H4 is the widget bundle): e.g. WCSession activation so a background, scene-less launch still writes the
# watch's transfers to disk. FreyaEarlyLaunch is an empty enum unless a feature adds a tagged line.
insert_after('ios/Runner/AppDelegate.swift',
             "    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?\n"
             "  ) -> Bool {\n",
             "    FreyaEarlyLaunch.run() // lamaral:hooks:h8-early\n",
             'lamaral:hooks:h8-early')
append_file('ios/RestActivity/RestActivityPlugin.swift', 'swift/freya_early_launch.swift',
            'lamaral:hooks:swift-early', require_imports={'Flutter'})

# H9 — pre-logout confirmations (watch W-D11: "N séries do relógio ainda não sincronizadas serão apagadas"): every
# explicit logout button asks the running modules first; a false answer cancels the logout.
DRAWER = 'lib/core/widgets/app_bar.dart'
UNREACHABLE = 'lib/core/powersync_unreachable_screen.dart'
insert_after(DRAWER, L10N_IMPORT,
             "import 'package:wger/lamaral/logout.dart'; // lamaral:hooks:h9-import-drawer\n",
             'lamaral:hooks:h9-import-drawer')
insert_after(DRAWER,
             "            onTap: () async {\n"
             "              final navigator = Navigator.of(context);\n",
             "              // lamaral:hooks:h9-drawer Freya pre-logout confirmations (lib/lamaral/logout.dart)\n"
             "              if (!await freyaConfirmLogout(context, ref)) {\n"
             "                return;\n"
             "              }\n",
             'lamaral:hooks:h9-drawer')
insert_after(UNREACHABLE, L10N_IMPORT,
             "import 'package:wger/lamaral/logout.dart'; // lamaral:hooks:h9-import-unreachable\n",
             'lamaral:hooks:h9-import-unreachable')
replace(UNREACHABLE,
        "              onPressed: () async {\n"
        "                final navigator = Navigator.of(context);\n"
        "                await ref.read(authProvider.notifier).logout();\n",
        "              onPressed: () async {\n"
        "                final navigator = Navigator.of(context);\n"
        "                // lamaral:hooks:h9-unreachable Freya pre-logout confirmations (lib/lamaral/logout.dart)\n"
        "                if (!await freyaConfirmLogout(context, ref)) {\n"
        "                  return;\n"
        "                }\n"
        "                await ref.read(authProvider.notifier).logout();\n",
        'lamaral:hooks:h9-unreachable')

# H10 — the app's sync status without errors a later sync has outlived (PowerSync 2.6.1 keeps an upload error after
# the empty-queue retry recovers, e.g. "JWT has expired" after a token renewal). Unconditional, like H3.
PS = 'lib/database/powersync/powersync.dart'
insert_after(PS, "import 'package:wger/core/network/wger_base.dart';\n",
             "import 'package:wger/lamaral/sync_status.dart'; // lamaral:hooks:h10-import\n",
             'lamaral:hooks:h10-import')
replace(PS,
        "final _syncStatusInternal = StreamProvider<SyncStatus?>((ref) {\n"
        "  return Stream.fromFuture(\n"
        "    ref.watch(powerSyncInstanceProvider.future),\n"
        "  ).asyncExpand<SyncStatus?>((db) => db.statusStream).startWith(null);\n",
        "final _syncStatusInternal = StreamProvider<SyncStatus?>((ref) {\n"
        "  // lamaral:hooks:h10 drop errors a later sync has outlived (lib/lamaral/sync_status.dart)\n"
        "  return Stream.fromFuture(\n"
        "    ref.watch(powerSyncInstanceProvider.future),\n"
        "  ).asyncExpand<SyncStatus?>((db) => freyaHideOutlivedSyncErrors(db.statusStream)).startWith(null);\n",
        'lamaral:hooks:h10')
# H11 — the Dashboard's measurements carousel as tall as its tallest card, so no card scrolls inside the list and takes
# its vertical drags (lib/lamaral/dashboard_fit.dart). Unconditional, like H3.
MEAS = 'lib/core/widgets/dashboard/widgets/measurements.dart'
insert_after(MEAS, L10N_IMPORT,
             "import 'package:wger/lamaral/dashboard_fit.dart'; // lamaral:hooks:h11-import\n",
             'lamaral:hooks:h11-import')
replace(MEAS,
        "                            .map<Widget>((item) => CategoriesCard(item, elevation: 0))\n",
        "                            // lamaral:hooks:h11-card report a card taller than its box\n"
        "                            .map<Widget>(\n"
        "                              (item) => FreyaFitCarouselCard(\n"
        "                                child: CategoriesCard(item, elevation: 0),\n"
        "                              ),\n"
        "                            )\n",
        'lamaral:hooks:h11-card')
replace(MEAS,
        "                          aspectRatio: 1.1,\n",
        "                          aspectRatio: 1.1,\n"
        "                          // lamaral:hooks:h11-height null keeps the upstream box (width / 1.1)\n"
        "                          height: ref.watch(freyaDashboardCarouselHeightProvider),\n",
        'lamaral:hooks:h11-height')
# The phone Dashboard builds every card once (at most six) instead of a lazy list: a card that scrolled far off was
# disposed, came back in its shorter loading state, and the list corrected its scroll offset under the finger.
DASH = 'lib/core/dashboard.dart'
replace(DASH,
        "              ? ListView.builder(\n"
        "                  padding: const EdgeInsets.all(10),\n"
        "                  itemBuilder: (context, index) => _getDashboardWidget(visibleWidgets[index]),\n"
        "                  itemCount: visibleWidgets.length,\n"
        "                )\n",
        "              // lamaral:hooks:h11-list every card stays built, so none comes back at another height\n"
        "              ? SingleChildScrollView(\n"
        "                  padding: const EdgeInsets.all(10),\n"
        "                  child: Column(\n"
        "                    crossAxisAlignment: CrossAxisAlignment.stretch,\n"
        "                    children: [for (final w in visibleWidgets) _getDashboardWidget(w)],\n"
        "                  ),\n"
        "                )\n",
        'lamaral:hooks:h11-list')

# H12 — the Dashboard order Mateus chose (2026-12-29): today's workout first, trophies last, every card still movable
# by hand. New installs get it as the default; an order saved before is moved once (lib/lamaral/dashboard_order.dart).
SETTINGS_NOTIFIER = 'lib/core/app_settings_notifier.dart'
insert_after(SETTINGS_NOTIFIER, L10N_IMPORT,
             "import 'package:wger/lamaral/dashboard_order.dart'; // lamaral:hooks:h12-import\n",
             'lamaral:hooks:h12-import')
replace(SETTINGS_NOTIFIER,
        "  DashboardWidget.values.map((widget) => DashboardItem(widget)),\n",
        "  // lamaral:hooks:h12-default today's workout first, trophies last\n"
        "  freyaDashboardOrder(DashboardWidget.values).map((widget) => DashboardItem(widget)),\n",
        'lamaral:hooks:h12-default')
replace(SETTINGS_NOTIFIER,
        "      dashboardItems: _readDashboardItems(stored),\n",
        "      // lamaral:hooks:h12-once an order saved before Freya's is moved once, then left to the user\n"
        "      dashboardItems: await freyaApplyDashboardOrderOnce(\n"
        "        _prefs,\n"
        "        stored,\n"
        "        _readDashboardItems(stored),\n"
        "      ),\n",
        'lamaral:hooks:h12-once')
# The flag comes with the settings' single read (no extra read on the Dashboard's path)
insert_after(SETTINGS_NOTIFIER, "  PREFS_VERBOSE_LOGGING,\n",
             "  freyaDashboardOrderAppliedKey, // lamaral:hooks:h12-key\n",
             'lamaral:hooks:h12-key')
# A corrupt stored arrangement falls back to the default (Freya's order), not the enum order
replace(SETTINGS_NOTIFIER,
        "      return DashboardWidget.values.map((w) => DashboardItem(w)).toList();\n",
        "      return List.of(defaultDashboardItems); // lamaral:hooks:h12-fallback\n",
        'lamaral:hooks:h12-fallback')
# Any arrangement he saves by hand also marks the move as done, so a failed flag write at start can't move his cards
# back once on the next start.
insert_after(SETTINGS_NOTIFIER,
             "    await _prefs.setString(PREFS_DASHBOARD_CONFIG, jsonEncode(serializable));\n",
             "    await _prefs.setBool(freyaDashboardOrderAppliedKey, true); // lamaral:hooks:h12-manual\n",
             'lamaral:hooks:h12-manual')

# H13 — gym mode closed and opened again during a workout: upstream keeps the pages but takes the freshly loaded plan, so
# the next recalculation (a changed setting, an added exercise) undid a swapped exercise. The swaps are remembered and
# applied to that plan; an edit of the routine made in between still arrives.
# In memory only: when iOS ends the app, swapped and added exercises are still lost (the stored progress lacks them).
GYM_STATE = 'lib/features/routines/providers/gym_state_notifier.dart'
insert_after(GYM_STATE, "  final _logger = Logger('GymStateNotifier');\n",
             "\n"
             "  // lamaral:hooks:h13-field the exercises swapped in this workout, in order\n"
             "  final _swaps = <({int from, Exercise to})>[];\n",
             'lamaral:hooks:h13-field')
replace(GYM_STATE,
        "    // set dayId and initial page\n"
        "    state = state.copyWith(\n"
        "      isInitialized: true,\n"
        "      dayId: dayId,\n"
        "      routine: routine,\n",
        "    // lamaral:hooks:h13-resume a resumed workout keeps its swapped exercises in the freshly loaded routine\n"
        "    if (shouldReset) {\n"
        "      _swaps.clear();\n"
        "    }\n\n"
        "    // set dayId and initial page\n"
        "    state = state.copyWith(\n"
        "      isInitialized: true,\n"
        "      dayId: dayId,\n"
        "      routine: _swaps.fold<Routine>(routine, (r, s) => r.replaceExercise(s.from, s.to)),\n",
        'lamaral:hooks:h13-resume')
insert_before(GYM_STATE,
              "    state = state.copyWith(\n"
              "      routine: state.routine.replaceExercise(originalExerciseId, newExercise),\n",
              "    _swaps.add((from: originalExerciseId, to: newExercise)); // lamaral:hooks:h13-swap\n",
              'lamaral:hooks:h13-swap')

# H14 — "Daqui pra frente" (health runbooks/freya-progression-PLAN.md): the targets waiting to be sent are laid over every
# routine the app loads, and a full load reports the server's own numbers first (lib/lamaral/gym_ui/progression/link.dart).
# Does nothing while gym_ui is off: the link stays empty.
ROUTINES = 'lib/features/routines/providers/routines_notifier.dart'
insert_after(ROUTINES, "import 'package:wger/features/routines/providers/workout_session_notifier.dart';\n",
             "import 'package:wger/lamaral/gym_ui/progression/link.dart'; // lamaral:hooks:h14-import\n",
             'lamaral:hooks:h14-import')
insert_after(ROUTINES, "    ref.listen(userProfileProvider, (_, _) => _rehydrate());\n",
             "    ref.listen(freyaProgressionLinkProvider, (_, _) => _rehydrate()); // lamaral:hooks:h14-listen\n",
             'lamaral:hooks:h14-listen')
insert_before(ROUTINES, "    hydrateSetConfigs(routine.dayData);\n",
              "    // lamaral:hooks:h14-overlay targets changed on the phone and not on the server yet\n"
              "    ref.read(freyaProgressionLinkProvider.notifier).layOver(routine);\n",
              'lamaral:hooks:h14-overlay')
insert_before(ROUTINES, "    final routine = await repo.fetchAndSetRoutineFullServer(routineId);\n",
              "    final freyaOwner = ref.read(freyaProgressionLinkProvider.notifier).owner; // lamaral:hooks:h14-owner\n",
              'lamaral:hooks:h14-owner')
insert_after(ROUTINES, "    final routine = await repo.fetchAndSetRoutineFullServer(routineId);\n",
             "    ref\n"
             "        .read(freyaProgressionLinkProvider.notifier)\n"
             "        .routineLoaded(routine, freyaOwner); // lamaral:hooks:h14-loaded\n",
             'lamaral:hooks:h14-loaded')
# The routine editor sent back the `config` it had loaded, which could wipe a newer one. It never edits it, so it leaves
# it out.
replace('lib/features/routines/providers/routines_repository.dart',
        "    await _baseProvider.patch(\n"
        "      entry.toJson(),\n",
        "    await _baseProvider.patch(\n"
        "      entry.toJson()..remove('config'), // lamaral:hooks:h14-config\n",
        'lamaral:hooks:h14-config')
