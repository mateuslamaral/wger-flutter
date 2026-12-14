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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §5.4

// The Live Activity's own strings (convention 5: top-level functions, no classes). Everything else comes from the
// app's ARB keys (G-fixed PT-BR). PT rule = freyaIsPt.

import 'package:flutter/widgets.dart';
import 'package:wger/lamaral/strings.dart';

bool _pt(String languageCode) => freyaIsPt(Locale(languageCode));

/// A count as written in the language: PT-BR decimal comma ("7,5"), EN point ("7.5"); integers as is.
String _num(String languageCode, num n) => _pt(languageCode) ? '$n'.replaceAll('.', ',') : '$n';

/// "10 rep." / "10 reps"; "7,5 rep." / "7.5 reps"
String laReps(String languageCode, num n) =>
    _pt(languageCode) ? '${_num(languageCode, n)} rep.' : '${_num(languageCode, n)} reps';

/// "8–10 rep." / "8–10 reps"
String laRepsRange(String languageCode, num a, num b) => _pt(languageCode)
    ? '${_num(languageCode, a)}–${_num(languageCode, b)} rep.'
    : '${_num(languageCode, a)}–${_num(languageCode, b)} reps';

/// A warm-up set's label, in place of "Série X de Y" (owner decision 2026-12-14): "Aquecimento" / "Warm-up"
String laWarmUp(String languageCode) => _pt(languageCode) ? 'Aquecimento' : 'Warm-up';

/// "até a falha" / "to failure"
String laTillFailure(String languageCode) => _pt(languageCode) ? 'até a falha' : 'to failure';

/// "7/18 séries" / "7/18 sets"
String laProgress(String languageCode, int done, int total) =>
    _pt(languageCode) ? '$done/$total séries' : '$done/$total sets';

/// "Sem atualização há 45 min" / "No update for 45 min"
String laNoUpdate(String languageCode, int minutes) =>
    _pt(languageCode) ? 'Sem atualização há $minutes min' : 'No update for $minutes min';

/// "52 min"
String laDuration(String languageCode, int minutes) => '$minutes min';
