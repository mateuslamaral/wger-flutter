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

// Gym mode's RiR control (health runbooks/freya-visual-redesign-PLAN.md §3.2), shared by gym mode's log page and the
// follower's set page (the watch leads) so the two can't drift apart.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// Chips 0 1 2 3 4 and a "+½" toggle: one tap sets, a second tap on the chosen number clears it (null); upstream's
/// half steps (0.5 … 4.5) stay reachable in two taps. When the plan doesn't ask for RiR and none is set, only
/// "+ RiR" shows, which opens the chips.
class FreyaRirPicker extends StatefulWidget {
  const FreyaRirPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.planned = true,
    this.enabled = true,
  });

  /// The set's RiR, or null for none.
  final num? value;

  /// Called with the new RiR, null when cleared.
  final ValueChanged<num?> onChanged;

  /// Whether the plan asks for RiR: the chips show at once.
  final bool planned;

  /// False: shown, nothing can be tapped.
  final bool enabled;

  @override
  State<FreyaRirPicker> createState() => _FreyaRirPickerState();
}

class _FreyaRirPickerState extends State<FreyaRirPicker> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final t = FreyaTexts.of(context);
    final on = widget.enabled;
    if (!widget.planned && widget.value == null && !_open) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: on ? () => setState(() => _open = true) : null,
          icon: const FreyaIcon(Icons.add_rounded),
          label: Text(FreyaTexts.rir, semanticsLabel: t.rirSpoken),
        ),
      );
    }
    final rir = widget.value;
    final whole = rir == null ? null : math.min(4, rir.floor());
    final half = rir != null && rir != rir.floor();
    void set(num? v) => widget.onChanged(v);
    return FreyaChamferCard(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(FreyaTexts.rir, semanticsLabel: t.rirSpoken, style: text.titleSmall),
              ),
              Semantics(
                toggled: half,
                label: t.halfMoreSpoken,
                excludeSemantics: true,
                child: TextButton(
                  style: TextButton.styleFrom(
                    // On: an outlined toggle (the chip below already carries the filled crimson).
                    foregroundColor: c.progress,
                    backgroundColor: half ? c.fill : null,
                    side: half ? BorderSide(color: c.progress, width: 1.5) : null,
                    minimumSize: const Size(56, 44),
                  ),
                  onPressed: !on || whole == null ? null : () => set(half ? whole : whole + 0.5),
                  // 19 pt bold: large text, so crimson on the fill (4.7-4.9:1) meets 4.5:1 (audit A-009).
                  child: Text(FreyaTexts.halfMore, style: freyaNumberStyle(freyaButtonTextSize)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                for (var v = 0; v <= 4; v++) ...[
                  if (v > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Semantics(
                      selected: whole == v,
                      button: true,
                      enabled: on,
                      label: t.rirOf(v),
                      excludeSemantics: true,
                      child: Material(
                        color: whole == v ? c.progress : c.fill,
                        shape: freyaChamfer(
                          c,
                          cut: freyaCutSmall,
                          edge: whole == v ? Colors.transparent : c.label.withValues(alpha: 0.06),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          // "4" (not upstream's "4+" = 4.5): this chip saves 4; 4.5 is the +½ toggle.
                          onTap: on ? () => set(whole == v ? null : (half ? v + 0.5 : v)) : null,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Center(
                              child: Text(
                                whole == v && half ? '$v½' : '$v',
                                style: freyaNumberStyle(
                                  20,
                                  color: whole == v ? c.onProgress : c.label,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
