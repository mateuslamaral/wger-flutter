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
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/lamaral.dart';

import 'helpers.dart';

FreyaGymSnapshot snapshot({Locale locale = const Locale('en')}) => FreyaGymSnapshot(
  state: GymModeState(),
  visible: true,
  inForeground: true,
  resumed: true,
  i18n: lookupAppLocalizations(locale),
  locale: locale,
);

/// A Ref for constructing FreyaWorkoutSurfaces outside a controller.
final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  late ProviderContainer container;
  late Ref ref;

  setUp(() {
    container = ProviderContainer.test();
    ref = container.read(_refProvider);
  });

  tearDown(() {
    debugFreyaModules = null;
    FreyaWorkoutSurfaces.debugLiveActivityOverride = null;
  });

  test('no surfaces in G', () async {
    final s = FreyaWorkoutSurfaces(ref);
    expect(s.length, 0);
    s.onState(snapshot());
    expect(s.restVisible(true), isTrue);
    expect(s.restVisible(false), isFalse);
    await s.flush();
  });

  test('fans out the same snapshot in order', () {
    final log = <String>[];
    final a = RecordingSurface(log: log);
    final b = RecordingSurface(log: log);
    final s = FreyaWorkoutSurfaces(ref, surfaces: [a, b]);
    final snap = snapshot();
    s.onState(snap);
    expect(identical(a.snapshots.single, snap), isTrue);
    expect(identical(b.snapshots.single, snap), isTrue);
    expect(log, ['surface:onState', 'surface:onState']);
  });

  test('snapshot restLabel follows i18n', () {
    expect(snapshot(locale: const Locale('pt', 'BR')).restLabel, 'Descanso');
    expect(snapshot().restLabel, 'Pause');
  });

  test('restVisible false when live activity is on', () {
    final s = FreyaWorkoutSurfaces(ref);
    FreyaWorkoutSurfaces.debugLiveActivityOverride = true;
    expect(s.restVisible(true), isFalse);
    FreyaWorkoutSurfaces.debugLiveActivityOverride = false;
    expect(s.restVisible(true), isTrue);
  });

  test('surfaces come from running modules only', () {
    final on = RecordingModule('a', surface: RecordingSurface());
    final off = RecordingModule('b', enabled: false, surface: RecordingSurface());
    final none = RecordingModule('c');
    debugFreyaModules = [on, off, none];
    final s = FreyaWorkoutSurfaces(ref);
    expect(s.length, 1);
    expect(identical(on.surfaceRef, ref), isTrue);
    expect(off.calls, isEmpty);
  });

  test('a throwing surface does not stop the others', () {
    final b = RecordingSurface();
    final s = FreyaWorkoutSurfaces(ref, surfaces: [RecordingSurface(throwOnState: true), b]);
    s.onState(snapshot());
    expect(b.snapshots, hasLength(1));
  });

  test('flush awaits all and never throws', () async {
    final gate = Completer<void>();
    final slow = RecordingSurface(flushImpl: () => gate.future);
    final bad = RecordingSurface(flushImpl: () async => throw StateError('x'));
    final s = FreyaWorkoutSurfaces(ref, surfaces: [slow, bad]);
    var done = false;
    final f = s.flush().then((_) => done = true);
    await pumpEventQueue();
    expect(done, isFalse);
    gate.complete();
    await f;
    expect(done, isTrue);
  });
}
