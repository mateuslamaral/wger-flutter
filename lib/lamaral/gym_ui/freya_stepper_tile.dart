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

// Gym mode's number input (health runbooks/freya-visual-redesign-PLAN.md §3.2), shared by gym mode's log page and the
// follower's set page (the watch leads) so the two can't drift apart.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// One hero input: label, the value in the Freya number (tap = keypad), round − / + below.
class FreyaStepperTile extends StatelessWidget {
  const FreyaStepperTile({
    super.key,
    required this.label,
    required this.short,
    required this.value,
    required this.onChanged,
    required this.step,
    required this.unitForSpeech,
    this.enabled = true,
  });

  final String label;
  final String short;
  final num? value;
  final ValueChanged<num> onChanged;
  final num step;
  final String unitForSpeech;

  /// False: shown, nothing can be tapped (no keypad, no − / +).
  final bool enabled;

  num _round(num v) => num.parse(v.toStringAsFixed(2));

  Future<void> _keypad(BuildContext context) async {
    final result = await showDialog<num>(
      context: context,
      // No thousands separator: "1.000" would fail the keypad's own check.
      builder: (ctx) =>
          _Keypad(label: label, text: value == null ? '' : freyaKeypadNum(context, value!)),
    );
    if (result != null) {
      onChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final shown = value == null ? '–' : freyaNum(context, value!);
    return FreyaChamferCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
      child: Column(
        children: [
          Text(
            short.toUpperCase(),
            semanticsLabel: label,
            style: text.bodySmall!.copyWith(
              color: c.secondaryLabel,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          Semantics(
            button: true,
            label: FreyaTexts.of(context).tapToType(label, shown, unitForSpeech),
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: enabled ? () => _keypad(context) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(shown, style: freyaNumberStyle(60, color: c.label)),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _RoundButton(
                icon: Icons.remove_rounded,
                label: FreyaTexts.of(context).lower(label),
                onTap: !enabled || value == null
                    ? null
                    : () => onChanged(_round((value! - step) < 0 ? 0 : value! - step)),
              ),
              _RoundButton(
                icon: Icons.add_rounded,
                label: FreyaTexts.of(context).raise(label),
                onTap: enabled
                    ? () => onChanged(_round(math.min(Log.MAX_VALUE, (value ?? 0) + step)))
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    // Glyph and tap target grow with the user's text size (V1.1), up to 1.5×.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: c.fill,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          side: BorderSide(color: c.label.withValues(alpha: 0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          child: SizedBox.square(
            dimension: 56 * scale,
            child: FreyaIcon(icon, size: 28, max: 1.5, color: c.label),
          ),
        ),
      ),
    );
  }
}

/// The keypad dialog. It owns its text controller, so the controller lives until the dialog has left the screen (a
/// controller disposed when the dialog pops is still drawn by its closing animation).
class _Keypad extends StatefulWidget {
  const _Keypad({required this.label, required this.text});

  final String label;
  final String text;

  @override
  State<_Keypad> createState() => _KeypadState();
}

class _KeypadState extends State<_Keypad> {
  late final _ctrl = TextEditingController(text: widget.text);
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = parseFreyaKeypad(_ctrl.text);
    if (v == null) {
      setState(
        () => _error = FreyaTexts.of(context).keypadError(freyaKeypadNum(context, Log.MAX_VALUE)),
      );
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    final m = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.label),
      content: TextField(
        key: const ValueKey('freya-keypad-field'),
        controller: _ctrl,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textAlign: TextAlign.center,
        style: freyaNumberStyle(34),
        decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(m.cancelButtonLabel)),
        TextButton(onPressed: _submit, child: Text(m.okButtonLabel)),
      ],
    );
  }
}
