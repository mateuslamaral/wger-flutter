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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-login-passkey-PLAN.md §8.2 (hook H7)

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/lamaral.dart';

/// Hook H7: wraps MaterialApp's child (the navigator). Running modules may put an overlay above the app
/// (appOverlay); while any of them locks the UI (freyaUiLockedProvider) the app below is offstage and excluded
/// from semantics, so neither the screen nor VoiceOver shows it (C10d).
class FreyaAppShell extends ConsumerWidget {
  const FreyaAppShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locked = ref.watch(freyaUiLockedProvider);
    // Review fix 4: no keyboard or focused field survives a lock (the focus would otherwise stay in the hidden app).
    ref.listen<bool>(freyaUiLockedProvider, (_, now) {
      if (now) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
    final overlays = <Widget>[
      for (final m in runningFreyaModules) ?m.appOverlay(context, ref),
    ];
    // One tree shape whatever the state, so locking never rebuilds the navigator from scratch.
    final shell = Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: locked,
          child: ExcludeSemantics(
            excluding: locked,
            child: Offstage(
              offstage: locked,
              child: TickerMode(enabled: !locked, child: child),
            ),
          ),
        ),
        ...overlays,
      ],
    );
    // gym_ui: Freya's visual language (health runbooks/freya-direction-A-PLAN.md) over every route and overlay.
    return FreyaFeatures.gymUi ? FreyaTheme(child: shell) : shell;
  }
}
