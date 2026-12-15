// Scratch (spike/screens): settings, profile, Freya screens.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/models/account.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/account_repository.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/account/widgets/forms.dart';
import 'package:wger/features/account/widgets/settings.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/l10n/localizations_delegates.dart';
import 'package:wger/lamaral/app_lock/controller.dart';
import 'package:wger/lamaral/app_lock/module.dart';
import 'package:wger/lamaral/lamaral.dart';
import 'package:wger/lamaral/passkeys/passkey_settings_screen.dart';
import 'package:wger/lamaral/reminders/reminders.dart';
import 'package:wger/lamaral/shell.dart';
import 'package:wger/lamaral/widget/settings_tile.dart';

import '../../features/account/widgets/forms_test.mocks.dart';
import '../../helpers/fake_auth_environment.dart';
import '../../helpers/fake_auth_notifier.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import '../app_lock/app_lock_test.dart' show FakeNative, MemoryLockStore;
import '../passkeys/helpers.dart';
import '../passkeys/manage_test.dart' show authenticators, webauthn, totp, codes, loggedIn;
import '../reminders/helpers.dart' hide loggedIn;
import 'shot.dart';
import 'shot_globals.dart';

final mon = DateTime.utc(2026, 12, 14);
final thu = DateTime.utc(2026, 12, 17);

Widget opener(WidgetBuilder b, {Object? args}) => Builder(
  builder: (context) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(settings: RouteSettings(arguments: args), builder: b),
        ),
        child: const Text('OPEN'),
      ),
    ),
  ),
);

Future<void> open(WidgetTester tester) async {
  await tester.tap(find.text('OPEN'));
  await settle(tester);
}

void main() {
  installFakeConnectivity();
  installFakeAuthEnvironment();
  setUpAll(initTz);
  setUp(freshPrefs);

  List<Override> settingsOverrides() {
    final store = MemoryLockStore(true);
    return [
      authProvider.overrideWith(() => FakeAuthNotifier(loggedIn())),
      freyaAppLockStoreProvider.overrideWithValue(store),
      networkStatusProvider.overrideWithValue(true),
      ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo'),
    ];
  }

  shot('16-settings', (tester, v) async {
    FakeNative(enabled: true).install();
    final tmp = '$outDir/../screens-tmpdir';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp,
    );
    fakePasskeyChannel();
    await tester.pumpWidget(
      boundary(
        testApp(opener((_) => const SettingsPage()), overrides: settingsOverrides(), locale: ptBR),
      ),
    );
    await open(tester);
    await ProviderScope.containerOf(tester.element(find.byType(SettingsPage)))
        .read(freyaAppLockControllerProvider.notifier)
        .start();
    await settle(tester);
    await snap(tester, '16a-settings-top');
    await tester.drag(find.byType(ListView).first, const Offset(0, -700));
    await settle(tester);
    await snap(tester, '16b-settings-freya-section');
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await settle(tester);
    await snap(tester, '16c-settings-bottom');
  }, autoCapture: false);

  shot('17-passkeys-settings', (tester, v) async {
    fakePasskeyChannel();
    final backend = RecordingBackend(
      (r) => r.url.path == '/allauth/app/v1/account/authenticators'
          ? authenticators([totp, codes, webauthn(1), webauthn(2, name: 'Freya · iPad')])
          : null,
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaPasskeySettingsScreen()),
          overrides: [
            authProvider.overrideWith(() => FakeAuthNotifier(loggedIn())),
            authHttpClientProvider.overrideWithValue(backend.client),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  });

  shot('17b-passkeys-settings-empty', (tester, v) async {
    fakePasskeyChannel();
    final backend = RecordingBackend(
      (r) => r.url.path == '/allauth/app/v1/account/authenticators' ? authenticators([totp]) : null,
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaPasskeySettingsScreen()),
          overrides: [
            authProvider.overrideWith(() => FakeAuthNotifier(loggedIn())),
            authHttpClientProvider.overrideWithValue(backend.client),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  }, variants: [light1]);

  shot('17c-passkeys-settings-error', (tester, v) async {
    fakePasskeyChannel();
    final backend = RecordingBackend(
      (r) => r.url.path == '/allauth/app/v1/account/authenticators' ? http.Response('boom', 500) : null,
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaPasskeySettingsScreen()),
          overrides: [
            authProvider.overrideWith(() => FakeAuthNotifier(loggedIn())),
            authHttpClientProvider.overrideWithValue(backend.client),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  }, variants: [light1]);

  shot('18-app-lock-cover', (tester, v) async {
    FakeNative(enabled: true).install();
    debugFreyaModules = [const AppLockModule()];
    addTearDown(() => debugFreyaModules = null);
    final c = ProviderContainer(
      overrides: [
        authProvider.overrideWith(() => FakeAuthNotifier(const AuthState(
          status: AuthStatus.loggedIn,
          serverUrl: 'https://health.lamaral.org',
        ))),
        freyaAppLockStoreProvider.overrideWithValue(MemoryLockStore(true)),
        freyaUiLockedProvider.overrideWith(
          (ref) => ref.watch(freyaAppLockControllerProvider.select((s) => s.locked)),
        ),
      ],
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      boundary(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: shotTheme,
            darkTheme: shotDarkTheme,
            themeMode: shotThemeMode,
            locale: ptBR,
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => FreyaAppShell(child: child!),
            home: const Scaffold(body: Center(child: Text('app'))),
          ),
        ),
      ),
    );
    await c.read(freyaAppLockControllerProvider.notifier).start();
    await settle(tester);
  });

  shot('19-widget-settings-sheet', (tester, v) async {
    await tester.pumpWidget(
      boundary(
        testApp(
          const Scaffold(body: FreyaWidgetSettingsTile()),
          container: ProviderContainer.test(),
          locale: ptBR,
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('freya-widget-tile')));
    await settle(tester);
  });

  shot('20-reminders', (tester, v) async {
    final fake = FakeReminderScheduler(permission: true);
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaRemindersScreen()),
          overrides: [
            reminderSchedulerProvider.overrideWithValue(fake),
            ownerTimeZoneProvider.overrideWithValue(null),
            remindersEngineProvider.overrideWith(
              (ref) => RemindersEngine(ref, scheduler: fake, platformSupported: false),
            ),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  });

  shot('21-training-days', (tester, v) async {
    await tester.runAsync(
      () => seedSettings(ReminderSettings(trainingDays: TrainingDays(weekdays: {1, 3, 5}, since: mon))),
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaTrainingDaysScreen()),
          overrides: [ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo')],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  });

  shot('22-weekly-summary', (tester, v) async {
    await tester.runAsync(
      () => seedSettings(ReminderSettings(trainingDays: TrainingDays(weekdays: {1, 3, 5}, since: mon))),
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FreyaWeeklySummaryScreen()),
          overrides: [
            ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo'),
            routinesRiverpodProvider.overrideWith(
              () => StubRoutines([routine(1, addDays(mon, -30), addDays(mon, 30))]),
            ),
            sessionsFrom(Stream.value([sessionOn(mon)])),
            freyaTodayProvider.overrideWith(() => FixedToday(thu)),
            freyaOpenedAtProvider.overrideWith(() => FixedOpenedAt(DateTime.utc(2026, 12, 17, 12))),
            freyaLastSyncedAtProvider.overrideWithValue(DateTime.utc(2026, 12, 17, 13)),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  });

  shot('23-missed-day-banner', (tester, v) async {
    await tester.runAsync(
      () => seedSettings(ReminderSettings(trainingDays: TrainingDays(weekdays: {1, 3}, since: mon))),
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          Scaffold(
            appBar: AppBar(title: const Text('Painel')),
            body: const SingleChildScrollView(
              child: FreyaMissedDayBanner(
                child: Card(child: SizedBox(height: 200, child: Center(child: Text('[cartão da rotina]')))),
              ),
            ),
          ),
          overrides: [
            remindersFeatureOnProvider.overrideWithValue(true),
            ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo'),
            routinesRiverpodProvider.overrideWith(
              () => StubRoutines([routine(1, addDays(mon, -30), addDays(mon, 30))]),
            ),
            sessionsFrom(Stream.value([sessionOn(mon)])),
            freyaTodayProvider.overrideWith(() => FixedToday(thu)),
            freyaOpenedAtProvider.overrideWith(() => FixedOpenedAt(DateTime.utc(2026, 12, 17, 12))),
            freyaLastSyncedAtProvider.overrideWithValue(DateTime.utc(2026, 12, 17, 13)),
          ],
          locale: ptBR,
        ),
      ),
    );
    await settle(tester);
  }, variants: [light1, dark1]);

  shot('24-profile', (tester, v) async {
    final profileRepo = MockUserProfileRepository();
    when(profileRepo.watchDrift()).thenAnswer(
      (_) => Stream.value(UserProfile(id: 1, weightUnitStr: 'kg', height: 178)),
    );
    final accountRepo = MockAccountRepository();
    when(accountRepo.fetchAccount()).thenAnswer(
      (_) async => const Account(
        username: 'membro',
        email: 'membro@example.com',
        emailVerified: true,
        isTrustworthy: true,
      ),
    );
    await tester.pumpWidget(
      boundary(
        testApp(
          opener((_) => const FormScreen(), args: FormScreenArguments('Perfil do usuário', const UserProfileForm())),
          overrides: [
            userProfileRepositoryProvider.overrideWithValue(profileRepo),
            accountRepositoryProvider.overrideWithValue(accountRepo),
            networkStatusProvider.overrideWithValue(true),
          ],
          locale: ptBR,
        ),
      ),
    );
    await open(tester);
  });
}
