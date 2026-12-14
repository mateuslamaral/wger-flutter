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

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../helpers/pump_app.dart';
import 'helpers.dart';

final mon = DateTime.utc(2026, 12, 14);
final thu = DateTime.utc(2026, 12, 17);
final openedAt = DateTime.utc(2026, 12, 17, 12);
const pt = ReminderLang.ptBr;

final _synced = NotifierProvider<Settable<DateTime?>, DateTime?>(
  () => Settable(DateTime.utc(2026, 12, 17, 11)), // an earlier run's checkpoint (warm start replay)
);

/// Throws on every prefs-backed call and counts them.
class _ThrowingStore extends ReminderSettingsStore {
  _ThrowingStore() : super(SharedPreferencesAsync());

  int calls = 0;

  @override
  Future<ReminderSettings> load() {
    calls++;
    throw StateError('prefs read');
  }

  @override
  Future<BannerDismissal?> bannerDismissal() {
    calls++;
    throw StateError('prefs read');
  }
}

class _ThrowingRoutines extends StubRoutines {
  _ThrowingRoutines() : super(const []);

  @override
  Stream<RoutinesState> build() => throw StateError('routines must not be read');
}

const card = Text('card');

List<Override> bannerOverrides({required Stream<List<WorkoutSession>> sessions}) => [
  remindersFeatureOnProvider.overrideWithValue(
    true,
  ), // banner behaviour, whatever features.conf says (T17: off)
  ownerTimeZoneProvider.overrideWithValue('America/Sao_Paulo'),
  routinesRiverpodProvider.overrideWith(
    () => StubRoutines([routine(1, addDays(mon, -30), addDays(mon, 30))]),
  ),
  sessionsFrom(sessions),
  freyaTodayProvider.overrideWith(() => FixedToday(thu)),
  freyaOpenedAtProvider.overrideWith(() => FixedOpenedAt(openedAt)),
  freyaLastSyncedAtProvider.overrideWith((ref) => ref.watch(_synced)),
];

Future<void> seedDays(WidgetTester tester, Set<int> days) => tester.runAsync(
  () => seedSettings(
    ReminderSettings(
      trainingDays: TrainingDays(weekdays: days, since: mon),
    ),
  ),
);

void main() {
  setUpAll(initTz);
  setUp(freshPrefs);

  testWidgets('T14 banner shows after sync', (tester) async {
    await seedDays(tester, {1, 3});
    final container = ProviderContainer.test(
      overrides: bannerOverrides(sessions: Stream.value([sessionOn(mon)])),
    );
    await pumpApp(tester, const FreyaMissedDayBanner(child: card), container: container);
    expect(find.text('card'), findsOneWidget);
    expect(find.byKey(const ValueKey('freya-banner')), findsNothing);
    container.read(_synced.notifier).set(DateTime.utc(2026, 12, 17, 12, 0, 5));
    await tester.pumpAndSettle();
    expect(find.text(bannerMissed(pt, 1)), findsNothing); // EN test locale
    expect(find.text(bannerMissed(ReminderLang.en, 1)), findsOneWidget);
    expect(find.text('card'), findsOneWidget);
  });

  testWidgets('T15 banner dismiss', (tester) async {
    await seedDays(tester, {1, 3});
    final sessions = StreamController<List<WorkoutSession>>();
    addTearDown(sessions.close);
    sessions.add([sessionOn(mon)]);
    final container = ProviderContainer.test(
      overrides: bannerOverrides(sessions: sessions.stream),
    );
    container.read(_synced.notifier).set(DateTime.utc(2026, 12, 17, 13));
    await pumpApp(
      tester,
      const FreyaMissedDayBanner(child: card),
      container: container,
      locale: const Locale('pt', 'BR'),
    );
    expect(find.text(bannerMissed(pt, 1)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('freya-banner-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('freya-banner')), findsNothing);
    container.invalidate(bannerDismissalProvider); // re-read from prefs (as after a restart)
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('freya-banner')), findsNothing);
    sessions.add([]); // the Monday session disappears: a second miss
    await tester.pumpAndSettle();
    expect(find.text(bannerMissed(pt, 2)), findsOneWidget);
  });

  testWidgets('T22 banner text on errorContainer uses onErrorContainer (F8)', (tester) async {
    await seedDays(tester, {1, 3});
    final container = ProviderContainer.test(
      overrides: bannerOverrides(sessions: Stream.value([sessionOn(mon)])),
    );
    container.read(_synced.notifier).set(DateTime.utc(2026, 12, 17, 13));
    await pumpApp(tester, const FreyaMissedDayBanner(child: card), container: container);
    final banner = find.byKey(const ValueKey('freya-banner'));
    expect(banner, findsOneWidget);
    final on = Theme.of(tester.element(banner)).colorScheme.onErrorContainer;
    final tile = tester.widget<ListTile>(
      find.descendant(of: banner, matching: find.byType(ListTile)),
    );
    expect((tile.textColor, tile.iconColor), (on, on));
    for (final key in ['freya-banner-view', 'freya-banner-dismiss']) {
      final b = tester.widget<TextButton>(find.byKey(ValueKey(key)));
      expect(b.style!.foregroundColor!.resolve({}), on);
    }
  });

  testWidgets('T23 reminder language follows a system locale change (F8)', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    final c = ProviderContainer.test();
    c.listen(reminderLangProvider, (_, _) {});
    expect(c.read(reminderLangProvider), ReminderLang.en);
    tester.platformDispatcher.localeTestValue = const Locale('pt', 'BR');
    await tester.pump();
    expect(c.read(reminderLangProvider), ReminderLang.ptBr);
    c.dispose();
    tester.platformDispatcher.clearLocaleTestValue();
    await tester.pump();
  });

  testWidgets('T16 banner inert without days', (tester) async {
    await pumpApp(
      tester,
      const FreyaMissedDayBanner(child: card),
      overrides: [
        routinesRiverpodProvider.overrideWith(_ThrowingRoutines.new),
        workoutSessionProvider.overrideWithBuild((ref, n) => throw StateError('sessions')),
        freyaLastSyncedAtProvider.overrideWith((ref) => throw StateError('sync')),
      ],
    );
    expect(find.text('card'), findsOneWidget);
    expect(find.byKey(const ValueKey('freya-banner')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('T17 no prefs read when feature off', (tester) async {
    final store = _ThrowingStore();
    await pumpApp(
      tester,
      const FreyaMissedDayBanner(child: card),
      overrides: [
        remindersFeatureOnProvider.overrideWithValue(false),
        reminderSettingsStoreProvider.overrideWithValue(store),
      ],
    );
    expect(find.text('card'), findsOneWidget);
    expect(store.calls, 0);
    expect(tester.takeException(), isNull);
  });

  test('T18 no timer without days', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    freshPrefs();
    fakeAsync((async) {
      // Riverpod's own zero-length refresh ticks are not ours
      Iterable<FakeTimer> ours() => async.pendingTimers.where((t) => t.duration > Duration.zero);
      final c = ProviderContainer.test(overrides: [ownerTimeZoneProvider.overrideWithValue(null)]);
      unawaited(c.read(reminderSettingsProvider.future));
      async.flushMicrotasks();
      c.listen(freyaTodayProvider, (_, _) {});
      async.flushMicrotasks();
      expect(ours(), isEmpty);
      unawaited(c.read(reminderSettingsProvider.notifier).setTrainingWeekdays({1}));
      async.flushMicrotasks();
      c.read(freyaTodayProvider);
      expect(ours(), hasLength(1));
      unawaited(c.read(reminderSettingsProvider.notifier).setTrainingWeekdays({}));
      async.flushMicrotasks();
      c.read(freyaTodayProvider);
      expect(ours(), isEmpty);
      c.dispose();
    });
  });
}
