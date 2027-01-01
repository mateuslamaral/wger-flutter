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
import 'package:mockito/mockito.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_repository.dart';
import 'package:wger/features/measurements/models/measurement_category.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/screens/measurement_entries_screen.dart';
import 'package:wger/features/measurements/screens/weight_screen.dart';
import 'package:wger/features/measurements/widgets/weight_form.dart';

import '../../../../test_data/body_weight.dart';
import '../../../features/account/widgets/forms_test.mocks.dart' show MockUserProfileRepository;
import '../finders.dart';
import '../freya_a11y.dart';
import 'body_fixture.dart';

const _route = MeasurementEntriesScreen.routeName;

Finder _more(String value) => find.byTooltip(RegExp('Mais, ${RegExp.escape(value)}'));

void main() {
  testBody('weight: newest value, every entry with its day, and the lines named', (t) async {
    await pumpBody(t, WeightScreen.routeName, height: 1400);
    expect(find.text('77,6\u00A0kg'), findsWidgets);
    expect(find.text('Ter, 29 dez'), findsOneWidget);
    expect(spoken('terça-feira, 29 de dezembro'), findsOneWidget);
    for (final line in ['Valores', 'Média 7\u00A0d', 'Tendência', 'Plano']) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    expect(spoken('média de 7 dias'), findsOneWidget);
    // Neither renamed nor deleted
    expect(find.byTooltip('Mais'), findsNothing);
  });

  testBody('entries are shown as they were entered, in the unit of the profile', (t) async {
    await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          testBodyWeightCategoryId: [
            bodyEntry(testBodyWeightCategoryId, 82.25, 1),
            bodyEntry(testBodyWeightCategoryId, 176.4, 2, unit: 'lb'),
          ],
        },
      ),
    );
    expect(find.text('82,25\u00A0kg'), findsOneWidget);
    expect(find.text('80,01\u00A0kg'), findsOneWidget);
  });

  testBody('the weight is edited in its own form, with its entry', (t) async {
    await pumpBody(t, WeightScreen.routeName, height: 1400);
    // Not the newest: a new entry starts with that one's value
    await t.tap(_more('77,9\u00A0kg, domingo'));
    await t.pumpAndSettle();
    await t.tap(find.text('Editar'));
    await t.pumpAndSettle();
    expect(find.byType(WeightForm), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '77,9'), findsOneWidget);
  });

  for (final (type, caption) in [
    (ChartType.delta, 'mudança por semana'),
    (ChartType.distribution, 'distribuição'),
    (ChartType.line, null),
  ]) {
    testBody('a chart of ${type.name} says what it shows', (t) async {
      await pumpBody(
        t,
        _route,
        arguments: 'pulso',
        overrides: (b) => bodyOverrides(b, categories: [bodyPulse.copyWith(chartType: type)]),
      );
      if (caption != null) {
        expect(find.text('Frequência cardíaca em repouso, $caption'), findsOneWidget);
      }
      expect(find.text('Valores'), caption == null ? findsOneWidget : findsNothing);
    });
  }

  testBody('the weight page that did not load can be tried again', (t) async {
    var fail = true;
    await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) {
        final o = bodyOverrides(b);
        when(b.repo.watchOfficialBodyWeightCategory()).thenAnswer(
          (_) => fail ? Stream.error(Exception('x')) : Stream.value(getBodyWeightCategory()),
        );
        return o;
      },
    );
    expect(find.text('Não carregou'), findsOneWidget);
    fail = false;
    await t.tap(spoken('Tentar de novo').first);
    // No time passes: Riverpod tries again by itself a little later
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.text('Registrar'), findsOneWidget);
  });

  testBody('the weight page without the profile can be tried again', (t) async {
    var fail = true;
    final profiles = MockUserProfileRepository();
    when(profiles.watchDrift()).thenAnswer(
      (_) => fail
          ? Stream.error(Exception('x'))
          : Stream.value(UserProfile(id: 1, weightUnitStr: 'kg')),
    );
    await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) {
        final o = bodyOverrides(b);
        return [
          for (final x in o)
            if (!'$x'.startsWith('userProfileProvider')) x,
          userProfileRepositoryProvider.overrideWithValue(profiles),
        ];
      },
    );
    expect(find.text('Não carregou'), findsOneWidget);
    fail = false;
    await t.tap(spoken('Tentar de novo').first);
    // No time passes: Riverpod tries again by itself a little later
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.text('Registrar'), findsOneWidget);
  });

  testBody('an entry of another year has its year', (t) async {
    await pumpBody(
      t,
      _route,
      arguments: 'cintura',
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          'cintura': [bodyEntry('cintura', 84, 400)],
        },
      ),
    );
    expect(find.text('Seg, 24 nov 2025'), findsOneWidget);
    expect(spoken('segunda-feira, 24 de novembro de 2025'), findsOneWidget);
    expect(find.byTooltip(RegExp('2025')), findsOneWidget);
  });

  testBody('logging and editing open the form of the measurement', (t) async {
    final b = await pumpBody(t, _route, arguments: 'cintura');
    await t.tap(find.text('Registrar'));
    await t.pumpAndSettle();
    expect(lastBodyForm(b), 'Registrar Cintura');
    b.navigator.currentState!.pop();
    await t.pumpAndSettle();
    await t.tap(_more('84\u00A0cm'));
    await t.pumpAndSettle();
    await t.tap(find.text('Editar'));
    await t.pumpAndSettle();
    expect(lastBodyForm(b), 'Editar');
    // Without its entry the form would log a second one
    expect(find.widgetWithText(TextFormField, '84'), findsOneWidget);
  });

  testBody('an entry is deleted only after the question', (t) async {
    final b = await pumpBody(t, _route, arguments: 'cintura');
    when(b.repo.deleteLocalDrift(any)).thenAnswer((_) async {});
    await t.tap(_more('84\u00A0cm'));
    await t.pumpAndSettle();
    await t.tap(find.text('Excluir'));
    await t.pumpAndSettle();
    verifyNever(b.repo.deleteLocalDrift(any));
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(b.repo.deleteLocalDrift('cintura-12')).called(1);
  });

  testBody('what another app wrote says so, and warns before it is deleted', (t) async {
    await pumpBody(t, _route, arguments: 'gordura');
    expect(spoken('De outro app'), findsWidgets);
    await t.tap(_more('17,7\u00A0%').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Excluir'));
    await t.pumpAndSettle();
    expect(find.text('O app de origem pode desfazer mudanças neste registro'), findsOneWidget);
  });

  testBody('a calculated one can be neither logged nor changed', (t) async {
    await pumpBody(t, _route, arguments: 'imc');
    expect(find.text('Do seu peso e da altura no seu perfil'), findsOneWidget);
    expect(spoken('Calculada'), findsWidgets);
    expect(find.text('Registrar'), findsNothing);
    expect(find.byTooltip(RegExp('Mais, ')), findsNothing);
    expect(find.text('Ter, 29 dez'), findsOneWidget);
  });

  testBody('a group: its reading, its parts, and a part opens its own page', (t) async {
    final b = await pumpBody(t, _route, arguments: 'pressao', height: 1400);
    expect(find.text('112/72\u00A0mmHg'), findsWidgets);
    expect(find.text('112\u00A0mmHg'), findsOneWidget);
    // Two values need no second line
    expect(find.textContaining('Sistólica\u00A0'), findsNothing);
    expect(find.byTooltip(RegExp('Mais, ')), findsNothing);
    await t.tap(find.text('Diastólica'));
    await t.pumpAndSettle();
    expect(b.pushed.last, (name: _route, arguments: 'dia'));
  });

  testBody("a night's parts stand in their own order", (t) async {
    await pumpBody(t, _route, arguments: 'sono', height: 1400);
    expect(
      find.text('Leve\u00A04:10 · Profundo\u00A01:20 · REM\u00A01:40 · Vigília\u00A00:20'),
      findsOneWidget,
    );
  });

  testBody('each part has a colour of its own, and a pair without readings too', (t) async {
    Set<Color?> dots() => {
      for (final d in t.widgetList<DecoratedBox>(find.byType(DecoratedBox)))
        if (d.decoration case BoxDecoration(
          shape: BoxShape.circle,
          :final color?,
        ) when color != Colors.transparent)
          color,
    };
    final b = await pumpBody(t, _route, arguments: 'sono', height: 1400);
    final error = Theme.of(t.element(find.text('Vigília'))).colorScheme.error;
    expect(dots(), hasLength(4));
    expect(dots(), isNot(contains(error)));
    b.navigator.currentState!.pop();
    await t.pumpAndSettle();
    // One bar from value to value
    b.navigator.currentState!.pushNamed(_route, arguments: 'pressao');
    await t.pumpAndSettle();
    expect(dots(), isEmpty);
  });

  testBody('two values never measured together are two lines with a colour each', (t) async {
    await pumpBody(
      t,
      _route,
      arguments: 'pressao',
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          'sis': [bodyEntry('sis', 120, 2), bodyEntry('sis', 118, 6)],
          'dia': [bodyEntry('dia', 80, 3), bodyEntry('dia', 78, 8)],
        },
      ),
    );
    final row = find.ancestor(of: find.text('Sistólica'), matching: find.byType(Row)).last;
    expect(
      find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w is DecoratedBox && (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      ),
      findsOneWidget,
    );
  });

  testBody("a group's name and chart are its kind's: it can only be deleted", (t) async {
    await pumpBody(t, _route, arguments: 'sono');
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    expect(find.text('Excluir medida'), findsOneWidget);
    expect(find.text('Editar medida'), findsNothing);
  });

  testBody('deleting the measurement asks, then leaves its page', (t) async {
    final b = await pumpBody(t, _route, arguments: 'cintura');
    when(b.repo.deleteLocalDriftCategory(any)).thenAnswer((_) async {});
    await t.tap(find.byTooltip('Mais'));
    await t.pumpAndSettle();
    await t.tap(find.text('Excluir medida'));
    await t.pumpAndSettle();
    expect(find.text('Todos os registros dela também são excluídos.'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('delete-button')));
    await t.pumpAndSettle();
    verify(b.repo.deleteLocalDriftCategory('cintura')).called(1);
    expect(find.text('home'), findsOneWidget);
  });

  testBody('a measurement that is gone closes its page', (t) async {
    await pumpBody(t, _route, arguments: 'nope');
    expect(find.text('home'), findsOneWidget);
  });

  testBody('a long history is read page by page', (t) async {
    final b = await pumpBody(
      t,
      WeightScreen.routeName,
      overrides: (b) => bodyOverrides(
        b,
        entries: {
          testBodyWeightCategoryId: [
            for (var i = 0; i < 120; i++) bodyEntry(testBodyWeightCategoryId, 80, i),
          ],
        },
      ),
    );
    verify(b.repo.watchEntries(any, limit: 50)).called(1);
    verifyNever(b.repo.watchEntries(any, limit: 100));
    await t.drag(find.byType(Scrollable).first, const Offset(0, -2600));
    await t.pumpAndSettle();
    verify(b.repo.watchEntries(any, limit: 100)).called(1);
    for (var i = 0; i < 4; i++) {
      await t.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await t.pumpAndSettle();
    }
    expect(find.text('Ter, 1 set'), findsOneWidget); // the oldest, 119 days ago
    verifyNever(b.repo.watchEntries(any, limit: 200));
  });

  testBody('entries that did not load can be tried again', (t) async {
    var fail = true;
    await pumpBody(
      t,
      _route,
      arguments: 'cintura',
      overrides: (b) {
        final o = bodyOverrides(b);
        when(b.repo.watchEntries(any, limit: anyNamed('limit'))).thenAnswer(
          (_) => fail
              ? Stream<List<MeasurementEntry>>.error(Exception('x'))
              : Stream.value([bodyEntry('cintura', 84, 12)]),
        );
        return o;
      },
    );
    expect(find.text('Não carregou'), findsOneWidget);
    fail = false;
    await t.tap(spoken('Tentar de novo').first);
    // No time passes: Riverpod tries again by itself a little later
    await t.pump();
    await t.pump();
    await t.pump();
    expect(find.text('Qui, 17 dez'), findsOneWidget);
  });

  for (final (id, scale, width) in [
    ('sono', 1.0, 375.0),
    ('sono', 2.0, 375.0),
    ('pressao', 3.1, 320.0),
    ('gordura', 3.1, 320.0),
    ('imc', 2.0, 375.0),
  ]) {
    testBody('$id fits and can be touched at $scale on $width pt', (t) async {
      await pumpBody(t, _route, arguments: id, textScale: scale, width: width, height: 2400);
      expect(t.takeException(), isNull);
      await expectTouchable(t);
    });
  }
}
