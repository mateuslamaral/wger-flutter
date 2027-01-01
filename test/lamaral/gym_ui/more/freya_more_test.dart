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

// What the group changes in upstream's own pages: the form's page (the profile) and About.

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/widgets/about.dart';
import 'package:wger/features/account/widgets/forms.dart';
import 'package:wger/lamaral/gym_ui/more/freya_more.dart';

import '../../../helpers/fake_connectivity.dart';
import '../../reminders/helpers.dart' show freshPrefs;
import 'more_fixture.dart';

void main() {
  installFakeConnectivity();
  setUp(freshPrefs);

  FormScreenArguments profile() => const FormScreenArguments('Meu perfil', UserProfileForm());

  testMore('the profile begins at the top of its page', (tester) async {
    await pumpMore(tester, FormScreen.routeName, arguments: profile());
    expect(tester.getRect(find.text('atleta')).top, lessThan(160));
  });

  testMore('at 200 % the profile scrolls down to its button', (tester) async {
    await pumpMore(
      tester,
      FormScreen.routeName,
      arguments: profile(),
      textScale: 2,
      width: 375,
      height: 667,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.text('Salvar')).top, greaterThan(667));
    await tester.dragFrom(const Offset(180, 400), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Salvar')).bottom, lessThanOrEqualTo(667));
  });

  testMore("About has Freya's icon and Portuguese texts, and fits at 200 %", (tester) async {
    await pumpMore(
      tester,
      AboutPage.routeName,
      textScale: 2,
      width: 320,
      height: 5000,
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(FreyaAppIcon), findsOneWidget);
    for (final text in ['Sobre e suporte', 'Ver licenças', 'Termos e política de privacidade']) {
      expect(find.text(text), findsOneWidget);
    }
  });
}
