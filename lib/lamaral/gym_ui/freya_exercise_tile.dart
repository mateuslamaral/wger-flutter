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

import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';

/// An exercise of the end page: its name and heaviest set, and all its sets on a tap.
class FreyaExerciseTile extends StatefulWidget {
  const FreyaExerciseTile({
    super.key,
    required this.name,
    required this.heaviest,
    required this.children,
  });

  final String name;

  /// "62,5 kg".
  final String heaviest;
  final List<Widget> children;

  @override
  State<FreyaExerciseTile> createState() => _FreyaExerciseTileState();
}

class _FreyaExerciseTileState extends State<FreyaExerciseTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    return ExpansionTile(
      title: Text(widget.name, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(
        t.heaviest(widget.heaviest),
        semanticsLabel: t.heaviestSpoken(widget.heaviest),
      ),
      trailing: FreyaIcon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
      onExpansionChanged: (open) => setState(() => _open = open),
      children: widget.children,
    );
  }
}
