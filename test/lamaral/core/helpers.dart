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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/lamaral/lamaral.dart';

/// A module whose every hook is recorded (test double for FreyaFeatureModule).
class RecordingModule extends FreyaFeatureModule {
  RecordingModule(
    this.name, {
    this.enabled = true,
    this.texts = const [],
    this.tiles = const [],
    this.surface,
    this.routes = const {},
    this.onStart,
    this.janitorError,
  });

  @override
  final String name;
  @override
  final bool enabled;
  final List<String> texts;
  final List<Widget> tiles;
  final FreyaWorkoutSurface? surface;
  final Map<String, FreyaRouteHandler> routes;
  final void Function(Ref ref)? onStart;
  final Object? janitorError;

  final calls = <String>[];
  Ref? surfaceRef;

  @override
  void start(Ref ref) {
    calls.add('start');
    onStart?.call(ref);
  }

  @override
  Future<void> janitor(Ref ref) async {
    calls.add('janitor');
    if (janitorError != null) {
      throw janitorError!;
    }
  }

  @override
  void registerRoutes(FreyaRouter router) {
    calls.add('registerRoutes');
    routes.forEach(router.register);
  }

  @override
  List<Widget> settingsTiles(BuildContext context) {
    calls.add('settingsTiles');
    return tiles;
  }

  @override
  FreyaWorkoutSurface? createWorkoutSurface(Ref ref) {
    calls.add('createWorkoutSurface');
    surfaceRef = ref;
    return surface;
  }

  @override
  List<String> get lockScreenTexts => texts;
}

/// Records every snapshot (and optionally into a shared log); flush can be held open.
class RecordingSurface extends FreyaWorkoutSurface {
  RecordingSurface({this.log, this.throwOnState = false, this.flushImpl, this.owns = false});

  final List<String>? log;
  final bool throwOnState;
  final Future<void> Function()? flushImpl;
  final bool owns;
  final snapshots = <FreyaGymSnapshot>[];
  int flushes = 0;

  @override
  void onState(FreyaGymSnapshot s) {
    log?.add('surface:onState');
    if (throwOnState) {
      throw StateError('boom');
    }
    snapshots.add(s);
  }

  @override
  Future<void> flush() async {
    flushes++;
    await flushImpl?.call();
  }

  @override
  bool get ownsRestActivity => owns;
}

/// Extends the surface without overriding ownsRestActivity (proves the default).
class PlainSurface extends FreyaWorkoutSurface {
  @override
  void onState(FreyaGymSnapshot s) {}

  @override
  Future<void> flush() async {}
}
