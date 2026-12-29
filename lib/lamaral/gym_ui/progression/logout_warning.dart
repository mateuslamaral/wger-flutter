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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §3

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';

/// Hook H9: warns when a logout would delete targets the server doesn't have yet. Only asks; the queue and the saved
/// copy are deleted when the session really ends.
Future<bool> freyaConfirmUnsentTargets(
  BuildContext context,
  WidgetRef ref,
) async {
  final progression = ref.read(freyaProgressionProvider);
  final n = await progression.unsentCount();
  if (n == 0) {
    progression.signingOut();
    return true;
  }
  if (!context.mounted) {
    return false;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(
        n == null
            ? 'Não deu para verificar as mudanças de meta guardadas neste aparelho. '
                  'As que ainda não foram enviadas serão apagadas.'
            : n == 1
            ? '1 mudança de meta ainda não foi enviada e será apagada.'
            : '$n mudanças de meta ainda não foram enviadas e serão apagadas.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Sair mesmo assim'),
        ),
      ],
    ),
  );
  if (ok ?? false) {
    progression.signingOut();
    return true;
  }
  return false;
}
