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
// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-direction-A-PLAN.md

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/account/widgets/settings.dart';
import 'package:wger/features/account/widgets/settings/data_privacy.dart';
import 'package:wger/features/account/widgets/settings/health_sync.dart';
import 'package:wger/features/account/widgets/settings/image_cache.dart';
import 'package:wger/features/account/widgets/settings/language.dart';
import 'package:wger/features/account/widgets/settings/theme.dart';
import 'package:wger/features/account/widgets/settings/verbose_logging.dart';
import 'package:wger/features/health/providers/health_repository.dart';
import 'package:wger/features/health/providers/health_sync.dart';
import 'package:wger/features/routines/screens/settings_plates_screen.dart';
import 'package:wger/lamaral/gym_ui/more/freya_settings_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import '../../../helpers/fake_connectivity.dart';
import '../../reminders/helpers.dart' show freshPrefs, initTz;
import 'more_fixture.dart';

class _Health extends HealthSyncNotifier {
  _Health(this._availability);

  final HealthPlatformAvailability _availability;

  @override
  HealthSyncState build() => const HealthSyncState();

  @override
  Future<HealthPlatformAvailability> availability() async => _availability;
}

void main() {
  installFakeConnectivity();
  setUpAll(initTz);
  setUp(() {
    freshPrefs();
    // The size of the image cache is read from a folder of the system
    final folder = Directory.systemTemp.createTempSync('freya');
    addTearDown(() => folder.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });

  Future<More> pump(
    WidgetTester tester, {
    double textScale = 1,
    double width = 393,
    HealthPlatformAvailability health = HealthPlatformAvailability.unsupported,
  }) => pumpMore(
    tester,
    SettingsPage.routeName,
    textScale: textScale,
    width: width,
    height: 7000,
    overrides: [healthSyncProvider.overrideWith(() => _Health(health))],
  );

  testMore("every row of upstream's page is there, in cards by subject", (tester) async {
    await pump(tester);
    expect(find.byType(FreyaSettingsPage), findsOneWidget);
    for (final row in [
      SettingsLanguage,
      SettingsTheme,
      SettingsDataPrivacy,
      SettingsImageCache,
      SettingsVerboseLogging,
    ]) {
      expect(
        find.descendant(of: find.byType(FreyaChamferCard), matching: find.byType(row)),
        findsOneWidget,
        reason: '$row',
      );
    }
    expect(find.text('Freya'), findsOneWidget);
    expect(find.text('Lembretes'), findsOneWidget);
    expect(find.text('Aparência'), findsOneWidget);
    expect(find.text('Privacidade e dados'), findsOneWidget);
    expect(find.text('Manter dados ao sair'), findsOneWidget);
    // Apple Health draws nothing here, and leaves no empty card
    expect(find.byType(HealthSyncSettingsTile), findsNothing);
    expect(find.byType(FreyaChamferCard), findsNWidgets(3));
  });

  testMore('Apple Health has its card where there is one', (tester) async {
    await pump(tester, health: HealthPlatformAvailability.available);
    expect(find.byType(FreyaChamferCard), findsNWidgets(4));
    expect(find.text('Saúde'), findsOneWidget);
    expect(find.text('Sincronizar dados de saúde'), findsOneWidget);
  });

  testMore('VoiceOver hears every card by its title, and what the bin does', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, health: HealthPlatformAvailability.available);
    for (final title in ['Freya', 'Aparência', 'Saúde', 'Privacidade e dados']) {
      expect(find.semantics.byLabel(title), isSemantics(isHeader: true), reason: title);
    }
    expect(
      find.semantics.byLabel(RegExp(r'^Idioma do aplicativo\n')),
      isSemantics(hasTapAction: true),
    );
    expect(find.byTooltip('Limpar imagens'), findsOneWidget);
    semantics.dispose();
  });

  testMore('the plates open their page', (tester) async {
    final m = await pump(tester);
    await tester.tap(find.text('Anilhas disponíveis'));
    await tester.pumpAndSettle();
    expect(m.pushed.last.name, ConfigurePlatesScreen.routeName);
  });

  testMore('at 200 % the page is drawn, and the language is chosen below its name', (tester) async {
    await pump(tester, textScale: 2, width: 320);
    expect(tester.takeException(), isNull);
    final name = tester.getRect(find.text('Idioma do aplicativo'));
    final choice = find.byKey(const ValueKey('appLanguageDropdown'));
    expect(tester.getRect(choice).top, greaterThanOrEqualTo(name.bottom));
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deutsch').last);
    await tester.pumpAndSettle();
    expect(find.text('Deutsch'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testMore('at normal size name and choice stand beside each other', (tester) async {
    await pump(tester);
    expect(
      tester.getRect(find.byKey(const ValueKey('themeModeDropdown'))).left,
      greaterThan(tester.getRect(find.text('Tema')).right),
    );
  });
}
