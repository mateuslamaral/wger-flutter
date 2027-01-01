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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/auth/screens/auth_screen.dart';
import 'package:wger/lamaral/gym_ui/more/freya_login_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/passkeys/passkey_login.dart';

import '../../../helpers/fake_connectivity.dart';
import '../../reminders/helpers.dart' show freshPrefs;
import 'more_fixture.dart';

/// A button too low for its text squeezes it and says nothing.
void _whole(WidgetTester tester, Finder text) {
  final box = tester.renderObject<RenderBox>(text);
  expect(box.size.height, greaterThanOrEqualTo(box.getMinIntrinsicHeight(box.size.width)));
}

void main() {
  installFakeConnectivity();
  setUp(freshPrefs);

  const button = Key('actionButton');

  testMore('the login is Freya, with the form of upstream', (tester) async {
    await pumpMore(tester, AuthScreen.routeName, loggedIn: false);
    expect(find.byType(FreyaLoginPage), findsOneWidget);
    expect(find.text('Freya'), findsOneWidget);
    expect(find.byKey(const Key('inputUsername')), findsOneWidget);
    expect(find.byKey(const Key('inputPassword')), findsOneWidget);
  });

  testMore('the eye of the password says what it does', (tester) async {
    await pumpMore(tester, AuthScreen.routeName, loggedIn: false);
    await tester.tap(find.byTooltip('Mostrar senha'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ocultar senha'), findsOneWidget);
  });

  testMore('the button shows its whole text at 200 %, on the crimson white can be read on', (
    tester,
  ) async {
    await pumpMore(
      tester,
      AuthScreen.routeName,
      loggedIn: false,
      textScale: 2,
      width: 375,
      height: 667,
    );
    final text = find.descendant(of: find.byKey(button), matching: find.text('Entrar'));
    _whole(tester, text);
    expect(
      tester.widget<ElevatedButton>(find.byKey(button)).style!.backgroundColor!.resolve({}),
      freyaColors(Brightness.dark).accent,
    );
    expect(tester.takeException(), isNull);
  });

  testMore('so do the passkey button and the one of the server', (tester) async {
    await pumpMore(
      tester,
      AuthScreen.routeName,
      loggedIn: false,
      textScale: 2,
      width: 375,
      height: 2000,
      overrides: [freyaPasskeyLoginEligibleProvider.overrideWith((_, _) async => true)],
    );
    _whole(tester, find.text('Entrar com chave-senha'));
    await tester.tap(find.byKey(const Key('advancedButton')));
    await tester.pumpAndSettle();
    final done = find.byKey(const Key('advancedDoneButton'));
    _whole(tester, find.descendant(of: done, matching: find.byType(Text)));
  });

  testMore('what does not fit the page can be scrolled to', (tester) async {
    await pumpMore(
      tester,
      AuthScreen.routeName,
      loggedIn: false,
      textScale: 2,
      width: 375,
      height: 500,
    );
    final last = find.byKey(const Key('advancedButton'));
    expect(tester.getBottomLeft(last).dy, greaterThan(500));
    await tester.drag(find.byType(FreyaLoginPage), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(last).dy, lessThanOrEqualTo(500));
  });
}
