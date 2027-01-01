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
// The hooks of the routine and exercise pages in upstream's screens (90_gym_ui.py U13); null keeps upstream's.

import 'package:material_ui/material_ui.dart';
import 'package:wger/features/exercises/models/exercise.dart';

import 'freya_exercise_page.dart';
import 'freya_routine_page.dart';
import 'freya_routines_page.dart';

Widget? freyaRoutinesPage() => const FreyaRoutinesPage();
Widget? freyaRoutinePage(Object? routineId) =>
    routineId is int ? FreyaRoutinePage(routineId) : null;
Widget? freyaExercisePage(Object? exercise) =>
    exercise is Exercise ? FreyaExercisePage(exercise) : null;
