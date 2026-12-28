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
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/notifications/workout_notification_content.dart';
import 'package:wger/l10n/generated/app_localizations.dart';

void main() {
  final ptBr = lookupAppLocalizations(const Locale('pt', 'BR'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('pt_BR gym strings are the Freya fixes', () {
    expect(ptBr.pause, 'Descanso');
    expect(ptBr.workoutNotificationSetOf(2, 4), 'Série 2 de 4');
    expect(ptBr.setNr('2'), 'Série 2');
    expect(ptBr.gymModeStickySetValuesHelp, isNot(contains('conjunto')));
    expect(ptBr.workoutNotificationLogSet, 'Registrar série planejada');
    expect(ptBr.workoutNotificationSkipRest, 'Pular');
    expect(ptBr.workoutNotificationNotLoggedTitle, 'Série não registrada');
    expect(ptBr.workoutNotificationNotLoggedBody, 'Abra o modo academia para continuar o treino');
  });

  test('English stays upstream', () {
    expect(en.pause, 'Pause');
    expect(en.workoutNotificationSetOf(2, 4), 'Set 2 of 4');
    expect(en.workoutNotificationLogSet, 'Log planned set');
    expect(en.workoutNotificationSkipRest, 'Skip');
    expect(en.workoutNotificationNotLoggedTitle, 'Set not logged');
    expect(en.workoutNotificationNotLoggedBody, 'Open gym mode to continue the workout');
  });

  test('Freya naming (identity ARB port)', () {
    expect(ptBr.newToWger, 'É nova(o) na Freya?');
    expect(en.newToWger, 'New to Freya?');
    expect(ptBr.customServerUrl, 'URL do servidor');
    expect(en.customServerUrl, 'Server URL');
  });

  test('notification labels pick up the fixes', () {
    final labels = WorkoutNotificationLabels.of(ptBr);
    expect(labels.logSet, 'Registrar série planejada');
    expect(labels.notLoggedTitle, 'Série não registrada');
  });
}
