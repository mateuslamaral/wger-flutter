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

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/modules.dart';

final _logger = Logger('Freya.surfaces');

/// Everything H2 knows at one controller update. New fields are added here, with defaults, so
/// consumers never change signature.
@immutable
class FreyaGymSnapshot {
  const FreyaGymSnapshot({
    required this.state,
    required this.visible,
    required this.inForeground,
    required this.resumed,
    required this.i18n,
    required this.locale,
  });

  final GymModeState state;

  /// gymModeVisibleProvider at this update.
  final bool visible;

  /// Not in a background lifecycle state (true while `inactive`).
  final bool inForeground;

  /// lifecycleState == AppLifecycleState.resumed exactly (Live Activity: orphan cleanup, refresh timer).
  final bool resumed;

  /// lookupAppLocalizations(locale), as the controller computes it.
  final AppLocalizations i18n;
  final Locale locale;

  /// The rest label of the gym screens ('Descanso' in PT-BR after the G4 fixes).
  String get restLabel => i18n.pause;
}

/// A gym-mode surface (e.g. the Live Activity), fed by hook H2.
abstract interface class FreyaWorkoutSurface {
  void onState(FreyaGymSnapshot s);

  Future<void> flush();
}

/// Fan-out of the gym-mode state to every running module's surface (H2's target).
class FreyaWorkoutSurfaces {
  /// Default: one surface per running module whose createWorkoutSurface(ref) is non-null (roster order).
  /// H2 builds it lazily in the controller (`late final`) so it can pass the controller's Ref.
  FreyaWorkoutSurfaces(Ref ref, {List<FreyaWorkoutSurface>? surfaces})
    : _surfaces = surfaces ?? _fromModules(ref);

  final List<FreyaWorkoutSurface> _surfaces;

  /// Tests only: forces the live-activity switch used by restVisible; null = use the roster.
  @visibleForTesting
  static bool? debugLiveActivityOverride;

  static List<FreyaWorkoutSurface> _fromModules(Ref ref) {
    final out = <FreyaWorkoutSurface>[];
    for (final m in runningFreyaModules) {
      try {
        final s = m.createWorkoutSurface(ref);
        if (s != null) {
          out.add(s);
        }
      } catch (e, st) {
        _logger.warning('createWorkoutSurface failed for ${m.name}', e, st);
      }
    }
    return out;
  }

  int get length => _surfaces.length;

  /// Each surface in order; a throwing surface is logged and does not stop the others.
  void onState(FreyaGymSnapshot s) {
    for (final surface in _surfaces) {
      try {
        surface.onState(s);
      } catch (e, st) {
        _logger.warning('surface onState failed', e, st);
      }
    }
  }

  /// #1409 neutralisation (DG5): upstreamVisible && !FreyaFeatures.liveActivity (a const, so H2's text never
  /// varies by feature).
  bool restVisible(bool upstreamVisible) =>
      upstreamVisible && !(debugLiveActivityOverride ?? FreyaFeatures.liveActivity);

  /// Awaits all surfaces; never throws (errors logged).
  Future<void> flush() async {
    await Future.wait(
      _surfaces.map((s) async {
        try {
          await s.flush();
        } catch (e, st) {
          _logger.warning('surface flush failed', e, st);
        }
      }),
    );
  }
}
