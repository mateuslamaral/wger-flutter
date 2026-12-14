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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.5 (S1–S14)

import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

import 'helpers.dart';

/// Wed 16 Dec 2026, 12:00 São Paulo.
final t0 = DateTime.utc(2026, 12, 16, 15);

final ownerX = freyaOwnerTag('https://a.example', '1');

void syncTest(String name, void Function(FakeAsync a) body) {
  test(name, () => fakeAsync(body, initialTime: t0));
}

FreyaWidgetConfigs placed({bool weight = false}) => FreyaWidgetConfigsOk([
  FreyaPlacedWidget(kind: freyaWidgetKind, family: 'systemMedium', showWeight: weight),
]);

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  syncTest('S1 first write after debounce', (a) {
    final h = WidgetHarness(a);
    expect(h.channel.count('write'), 0, reason: 'nothing before the 2 s debounce');
    h.debounce();
    expect(h.channel.count('write'), 1);
    final s = h.channel.last!;
    expect(s.v, 1);
    expect(s.zone, 'America/Sao_Paulo');
    expect(s.owner, ownerX);
    expect(s.days, isNotEmpty);
    h.dispose();
  });

  syncTest('S2 offline cold start keeps days', (a) {
    final prev = snap(owner: ownerX, fetchedAt: 4242);
    final h = WidgetHarness(
      a,
      online: false,
      channel: FakeWidgetChannel(stored: prev.encode()),
      routines: [planned(12, day(2026, 12, 1), day(2027, 2, 22), hydrated: false)],
    );
    h.debounce();
    expect(h.routinesStub.fetched, isEmpty);
    final s = h.channel.last!;
    expect(s.daysState, FreyaDaysState.hydrated);
    expect(s.daysFetchedAt, 4242);
    expect(s.days.map((d) => d.date), prev.days.map((d) => d.date));
    h.dispose();
  });

  syncTest('S3 online + unhydrated hydrates the ACTIVE routine, not routines.first', (a) {
    final future = planned(20, day(2027, 3, 1), day(2027, 5, 1), hydrated: false);
    final active = planned(12, day(2026, 12, 1), day(2027, 2, 22), hydrated: false);
    final h = WidgetHarness(a, routines: [future, active]);
    h.debounce();
    expect(h.routinesStub.fetched, [12]);
    expect(h.channel.last!.daysState, FreyaDaysState.hydrated);
    h.debounce();
    expect(h.routinesStub.fetched, [12], reason: 'once per routine');
    h.dispose();
  });

  syncTest('S4 resume re-hydrates after 10 min only', (a) {
    final h = WidgetHarness(a);
    h.debounce();
    expect(h.routinesStub.fetched, isEmpty, reason: 'already hydrated');
    h.settle(const Duration(minutes: 9));
    h.sync.handleResume();
    h.debounce();
    expect(h.routinesStub.fetched, isEmpty);
    h.settle(const Duration(minutes: 2));
    h.sync.handleResume();
    h.debounce();
    expect(h.routinesStub.fetched, [12]);
    h.dispose();
  });

  syncTest('S5 identical JSON not rewritten', (a) {
    final h = WidgetHarness(a);
    h.debounce();
    h.routinesStub.set([...h.routinesStub.routines]);
    h.debounce();
    h.settle(const Duration(minutes: 1)); // writtenAt changes, content does not
    h.routinesStub.set([...h.routinesStub.routines]);
    h.debounce();
    expect(h.channel.count('write'), 1);
    h.dispose();
  });

  syncTest('S6a real logout clears immediately, pending write dropped', (a) {
    final h = WidgetHarness(a);
    h.debounce();
    expect(h.channel.count('write'), 1);
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
    h.settle(const Duration(milliseconds: 500));
    h.authStub.setAuth(loggedOut);
    h.settle();
    expect(h.channel.calls.last, 'clear', reason: 'at t+0.5 s, before the debounce');
    h.debounce();
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 19))]);
    h.debounce();
    expect(h.channel.count('write'), 1);
    expect(h.channel.count('clear'), 1);
    h.dispose();
  });

  syncTest('S6b cold start loading → loggedIn does not clear', (a) {
    // TestAuth builds async: AsyncLoading first, then AsyncData(loggedIn X).
    final h = WidgetHarness(a);
    h.debounce();
    expect(h.channel.count('clear'), 0);
    expect(h.channel.count('write'), 1);
    h.dispose();
  });

  for (final (label, AsyncValue<AuthState> v) in [
    (
      'powerSyncUnreachable',
      AsyncData(loggedIn().copyWith(status: AuthStatus.powerSyncUnreachable)),
    ),
    ('appUpdateRequired', AsyncData(loggedIn().copyWith(status: AuthStatus.appUpdateRequired))),
    (
      'serverUpdateRequired',
      AsyncData(loggedIn().copyWith(status: AuthStatus.serverUpdateRequired)),
    ),
    ('AsyncError', AsyncError<AuthState>(Exception('x'), StackTrace.empty)),
  ]) {
    syncTest('S6c $label does not clear', (a) {
      final h = WidgetHarness(a);
      h.debounce();
      h.authStub.setState(v);
      h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
      h.debounce();
      expect(h.channel.count('clear'), 0);
      expect(h.channel.count('write'), 1, reason: 'no write while $label');
      h.authStub.setAuth(loggedIn());
      h.debounce();
      expect(h.channel.count('clear'), 0);
      expect(h.channel.count('write'), 2, reason: 'writes resume');
      h.dispose();
    });
  }

  syncTest('S6d owner change clears then writes the new owner', (a) {
    final h = WidgetHarness(a);
    h.debounce();
    h.authStub.setAuth(loggedIn(user: '2'));
    h.settle();
    expect(h.channel.calls.last, 'clear');
    h.debounce();
    expect(h.channel.count('write'), 2);
    final s = h.channel.last!;
    expect(s.owner, freyaOwnerTag('https://a.example', '2'));
    expect(h.channel.calls.indexOf('clear'), lessThan(h.channel.calls.lastIndexOf('write')));
    h.dispose();
  });

  syncTest('S7 weight subscription only when wanted', (a) {
    final h = WidgetHarness(a, channel: FakeWidgetChannel(configs: placed()));
    h.debounce();
    expect(h.categoryReads, 0);
    expect(h.measurements.watches, 0);
    expect(h.channel.last!.weight, isNull);
    h.channel.configs = placed(weight: true);
    h.sync.handleResume();
    h.debounce();
    expect(h.measurements.watches, 1);
    h.weights.add([
      MeasurementEntry(
        categoryId: 'c',
        date: DateTime.utc(2026, 12, 15, 12),
        value: 82.4,
        notes: '',
      ),
    ]);
    h.debounce();
    expect(
      h.channel.last!.weight,
      const FreyaWidgetWeight(value: 82.4, unit: 'kg', date: '2026-12-15'),
    );
    h.channel.configs = placed();
    h.sync.handleResume();
    h.debounce();
    expect(h.channel.last!.weight, isNull, reason: 'toggle off: the next write drops it (M6)');
    h.dispose();
  });

  syncTest('S8 config error means no weight', (a) {
    final prev = snap(
      owner: ownerX,
      weight: const FreyaWidgetWeight(value: 80, unit: 'kg', date: '2026-12-10'),
    );
    final h = WidgetHarness(
      a,
      channel: FakeWidgetChannel(
        stored: prev.encode(),
        configs: const FreyaWidgetConfigsFailed(missingPlugin: false),
      ),
    );
    h.debounce();
    expect(h.channel.count('write'), 1);
    expect(h.channel.last!.weight, isNull);
    expect(h.measurements.watches, 0);
    h.dispose();
  });

  syncTest('S9 MissingPluginException is quiet, no retry until resume', (a) {
    final ch = FakeWidgetChannel()..missingPlugin = true;
    final h = WidgetHarness(a, channel: ch);
    for (var i = 0; i < 3; i++) {
      h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20 - i))]);
      h.debounce();
    }
    expect(ch.count('configurations'), 1);
    expect(ch.count('write'), 0);
    expect(h.c.read(freyaWidgetStatusProvider).available, isFalse);
    h.sync.handleResume();
    h.settle();
    expect(ch.count('configurations'), 2);
    h.dispose();
  });

  syncTest('S10 protected data unavailable → retry on resume', (a) {
    final ch = FakeWidgetChannel()..writeResult = FreyaWriteResult.protectedDataUnavailable;
    final h = WidgetHarness(a, channel: ch);
    h.debounce();
    expect(ch.count('write'), 1);
    expect(ch.stored, isNull);
    ch.writeResult = FreyaWriteResult.written;
    h.sync.handleResume();
    h.debounce();
    expect(ch.count('write'), 2);
    expect(ch.stored, isNotNull);
    h.dispose();
  });

  syncTest('S11 hydration failure keeps the previous days', (a) {
    final prev = snap(owner: ownerX, fetchedAt: 777);
    final h = WidgetHarness(
      a,
      channel: FakeWidgetChannel(stored: prev.encode()),
      routines: [planned(12, day(2026, 12, 1), day(2027, 2, 22), hydrated: false)],
      hydrateFails: const SocketException('offline'),
    );
    h.debounce();
    expect(h.routinesStub.fetched, [12]);
    final s = h.channel.last!;
    expect(s.days.map((d) => d.date), prev.days.map((d) => d.date));
    expect(s.daysFetchedAt, 777);
    h.dispose();
  });

  syncTest('S12 never read (background engine) → no channel calls', (a) {
    final h = WidgetHarness(a, start: false);
    h.debounce();
    // N7: the rest of the app is alive (auth, routines listened) and its inputs keep changing for minutes —
    // still nothing touches the channel.
    h.c.listen(authProvider, (_, _) {});
    h.c.listen(routinesRiverpodProvider, (_, _) {});
    h.settle();
    h.authStub.setAuth(loggedIn(user: '2'));
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
    h.c.read(zoneProvider.notifier).set('Europe/Lisbon');
    h.settle(const Duration(minutes: 11));
    h.authStub.setAuth(loggedOut);
    h.debounce();
    expect(h.channel.calls, isEmpty);
    expect(h.measurements.watches, 0);
    h.dispose();
  });

  syncTest('S12b non-iOS platform → no channel calls', (a) {
    final h = WidgetHarness(a, platformSupported: false);
    h.debounce();
    expect(h.channel.calls, isEmpty);
    h.dispose();
  });

  syncTest('S13 iOS < 17 never writes', (a) {
    final ch = FakeWidgetChannel(configs: const FreyaWidgetConfigsUnsupported());
    final h = WidgetHarness(a, channel: ch);
    h.debounce();
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
    h.debounce();
    expect(ch.count('write'), 0);
    expect(h.c.read(freyaWidgetStatusProvider).supported, isFalse);
    h.dispose();
  });

  syncTest('S14 zone follows the owner profile', (a) {
    final h = WidgetHarness(a, ownerZone: null, deviceZone: 'America/Sao_Paulo');
    h.debounce();
    expect(h.channel.last!.zone, 'America/Sao_Paulo');
    h.c.read(zoneProvider.notifier).set('Europe/Lisbon');
    h.debounce();
    expect(h.channel.last!.zone, 'Europe/Lisbon');
    h.dispose();
  });

  syncTest('refreshNow re-hydrates and writes now', (a) {
    final h = WidgetHarness(a);
    h.debounce();
    h.sync.refreshNow();
    h.settle();
    expect(h.routinesStub.fetched, [12]);
    expect(h.channel.count('write'), 2, reason: 'forced');
    expect(h.c.read(freyaWidgetStatusProvider).lastWrite, isNotNull);
    h.dispose();
  });

  // --- implementation-review fixes (build 09) -----------------------------------------------------------------------

  syncTest('S15 (C3) a locked read is retried, never treated as "no file"', (a) {
    final prev = snap(owner: ownerX, fetchedAt: 4242);
    final ch = FakeWidgetChannel(stored: prev.encode())..readLocked = true;
    final h = WidgetHarness(
      a,
      online: false,
      channel: ch,
      routines: [planned(12, day(2026, 12, 1), day(2027, 2, 22), hydrated: false)],
    );
    h.debounce();
    expect(ch.count('write'), 0, reason: 'no write merged with an unknown previous file');
    ch.readLocked = false;
    h.sync.handleResume();
    h.debounce();
    final s = ch.last!;
    expect(
      s.daysState,
      FreyaDaysState.hydrated,
      reason: 'the carried days survive the locked read',
    );
    expect(s.daysFetchedAt, 4242);
    h.dispose();
  });

  syncTest('S16 (C4) logout during an in-flight write forgets that write', (a) {
    final ch = FakeWidgetChannel();
    final h = WidgetHarness(a, channel: ch);
    ch.writeGate = Completer<void>();
    h.debounce();
    expect(ch.count('write'), 1, reason: 'in flight');
    h.authStub.setAuth(loggedOut);
    h.settle();
    ch.writeGate!.complete();
    ch.writeGate = null;
    h.settle();
    expect(ch.calls.last, 'clear');
    expect(
      h.c.read(freyaWidgetStatusProvider).lastWrite,
      isNull,
      reason: 'no "written" after the logout',
    );
    // Same account again, offline-like (hydration fails), routine not hydrated: nothing from before the logout
    // may be carried into the new file.
    h.routinesStub.failWith = const SocketException('offline');
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 22), hydrated: false)]);
    h.authStub.setAuth(loggedIn());
    h.debounce();
    expect(ch.last!.daysState, FreyaDaysState.pending);
    expect(ch.last!.days, isEmpty);
    h.dispose();
  });

  syncTest('S17 (C5) configurations asked again ~5 s after a resume', (a) {
    final ch = FakeWidgetChannel(configs: placed());
    final h = WidgetHarness(a, channel: ch);
    h.debounce();
    h.sync.handleResume();
    h.debounce(); // the resume write (no weight yet)
    expect(h.measurements.watches, 0);
    ch.configs = placed(weight: true); // WidgetKit reports the "Mostrar peso" edit late
    h.settle(const Duration(seconds: 3)); // t+6 s: the re-query
    h.debounce();
    expect(h.measurements.watches, 1, reason: 'the late toggle is seen without another resume');
    h.dispose();
  });

  syncTest('S18 (C5) no weight in the file + a placed widget → the 60 s cache is bypassed', (a) {
    final ch = FakeWidgetChannel(configs: placed());
    final h = WidgetHarness(a, channel: ch);
    h.debounce();
    expect(ch.last!.weight, isNull);
    ch.configs = placed(weight: true);
    h.settle(const Duration(seconds: 10)); // well inside configsMaxAge
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
    h.debounce();
    expect(h.measurements.watches, 1);
    h.dispose();
  });

  syncTest('S19 (C6) offline with in-memory days still dates them (stale rule)', (a) {
    final h = WidgetHarness(a, online: false);
    h.debounce();
    final s = h.channel.last!;
    expect(s.daysState, FreyaDaysState.hydrated);
    expect(s.daysFetchedAt, t0.millisecondsSinceEpoch ~/ 1000);
    h.dispose();
  });

  syncTest('S20 (N3) no Freya widget placed → the file is cleared, nothing written', (a) {
    final ch = FakeWidgetChannel(
      stored: snap(owner: ownerX).encode(),
      configs: const FreyaWidgetConfigsOk([]),
    );
    final h = WidgetHarness(a, channel: ch);
    h.debounce();
    h.routinesStub.set([planned(12, day(2026, 12, 1), day(2027, 2, 20))]);
    h.debounce();
    expect(ch.count('write'), 0);
    expect(ch.count('clear'), 1, reason: 'once, not per change');
    expect(ch.stored, isNull);
    ch.configs = placed();
    h.sync.handleResume();
    h.debounce();
    expect(ch.count('write'), 1, reason: 'a placed widget brings the writes back');
    h.dispose();
  });

  syncTest('S21 (security F2) cold start straight into loggedOut clears once', (a) {
    final ch = FakeWidgetChannel(stored: snap(owner: ownerX).encode());
    final h = WidgetHarness(a, auth: loggedOut, channel: ch);
    h.debounce();
    expect(ch.count('clear'), 1);
    expect(ch.stored, isNull);
    h.authStub.setAuth(loggedOut);
    h.debounce();
    expect(ch.count('clear'), 1, reason: 'once per process');
    expect(ch.count('write'), 0);
    h.dispose();
  });
}
