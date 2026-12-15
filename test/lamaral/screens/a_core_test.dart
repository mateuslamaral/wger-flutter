// Scratch (spike/screens): dashboard, login, MFA.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/network/secure_token_storage.dart';
import 'package:wger/core/shared_preferences.dart';
import 'package:wger/features/auth/screens/auth_screen.dart';
import 'package:wger/features/auth/screens/mfa_challenge_screen.dart';
import 'package:wger/lamaral/reminders/settings.dart' show kPrefDays, kPrefDaysSince;

import '../../helpers/fake_auth_environment.dart';
import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import '../../screenshots/screenshots_01_dashboard.dart';
import '../passkeys/helpers.dart';
import 'shot.dart';

http.Response _config() => http.Response(
  jsonEncode({
    'status': 200,
    'data': {
      'mfa': {
        'supported_types': ['totp', 'recovery_codes', 'webauthn'],
        'passkey_login_enabled': true,
      },
    },
  }),
  200,
);

void main() {
  installFakeConnectivity();
  installFakeAuthEnvironment();
  late RecordingBackend backend;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    backend = RecordingBackend((r) => r.url.path == '/allauth/app/v1/config' ? _config() : null);
  });

  shot('03-dashboard', (tester, v) async {
    // Training days Tue/Thu/Sat, so the direction A week hero has a week to show.
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData({
      kPrefDays: '2,4,6',
      kPrefDaysSince: '2026-11-01',
    });
    await tester.pumpWidget(boundary(createDashboardScreen(locale: ptBR)));
    await settle(tester);
    await snap(tester, '03a-dashboard');
    await tester.drag(
      find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
      const Offset(0, -1500),
    );
    await settle(tester);
    await snap(tester, '03b-dashboard-scrolled');
    await tester.tap(find.byIcon(Icons.settings).first);
    await settle(tester);
    await snap(tester, '03c-dashboard-account-menu');
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);
    final tabs = [
      (Icons.fitness_center, '25-tab-training'),
      (Icons.restaurant, '26-tab-nutrition'),
      (Icons.area_chart, '27-tab-measurements'),
      (Icons.photo_library, '28-tab-gallery'),
    ];
    for (final t in tabs) {
      await tester.tap(find.byIcon(t.$1).last);
      await settle(tester);
      await snap(tester, t.$2);
    }
    // The week hero's today provider keeps a midnight timer: dispose the container before the test ends.
    final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }, autoCapture: false);

  shot('01-login', (tester, v) async {
    fakePasskeyChannel();
    await PreferenceHelper.asyncPref.setString(PREFS_LAST_SERVER, json.encode({'serverUrl': ourServer}));
    await tester.pumpWidget(
      boundary(
        testApp(
          const AuthScreen(),
          overrides: [
            authHttpClientProvider.overrideWithValue(backend.client),
            secureTokenStorageProvider.overrideWithValue(MemorySecureTokenStorage()),
          ],
          locale: ptBR,
        ),
      ),
    );
    await settle(tester);
  });

  for (final f in [
    ('02a-mfa-totp-passkey', ['totp', 'recovery_codes', 'webauthn']),
    ('02b-mfa-passkey-only', ['webauthn']),
  ]) {
    shot(f.$1, (tester, v) async {
      fakePasskeyChannel();
      await tester.pumpWidget(
        boundary(
          testApp(
            Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MfaChallengeScreen(
                        sessionToken: 'flow-1',
                        serverUrl: ourServer,
                        availableFactors: f.$2,
                      ),
                    ),
                  ),
                  child: const Text('OPEN'),
                ),
              ),
            ),
            overrides: [
              authHttpClientProvider.overrideWithValue(backend.client),
              secureTokenStorageProvider.overrideWithValue(MemorySecureTokenStorage()),
            ],
            locale: ptBR,
          ),
        ),
      );
      await tester.tap(find.text('OPEN'));
      await settle(tester);
    }, variants: f.$1.startsWith('02a') ? allVariants : [light1]);
  }
}
