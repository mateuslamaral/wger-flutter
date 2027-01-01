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

// freya_gym.dart, the switch PR: the watch link's state in gym mode's top bar (set and rest pages), inside the
// workout clock's chip, never over the page.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/watch/link_state.dart';

import '../../helpers/fake_connectivity.dart';
import 'progression/gym_harness.dart';
import 'progression/harness.dart';

void main() {
  installFakeConnectivity();
  setUpAll(loadRealFonts);
  setUp(
    () => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty(),
  );

  FakeWger straight() => FakeWger([
    entryJson(exercise: 5, weight: 60, reps: 8, sets: 4, rest: 90),
  ]);

  const status = ValueKey('freya-top-bar-status');

  /// VoiceOver reads the watch's state right after the workout's time.
  Finder readAfterTime(String what) => find.bySemanticsLabel(
    RegExp('(Treino|Workout), \\d+ (minutos|minutes)\\. ${RegExp.escape(what)}(\n|\$)'),
  );

  Future<void> setLink(GymHarness g, FreyaLinkState s) async {
    g.h.container.read(freyaLinkStateProvider.notifier).set(s);
    await g.settle();
  }

  for (final (locale, following, busy) in [
    (const Locale('pt', 'BR'), 'Relógio acompanhando', 'Treino em andamento no relógio'),
    (const Locale('en'), 'Watch following', 'Workout in progress on the watch'),
  ]) {
    testGym('the top bar says what the watch does (${locale.languageCode})', (t) async {
      final semantics = t.ensureSemantics();
      final g = await GymHarness.open(t, straight(), locale: locale);
      expect(find.byKey(status), findsNothing, reason: 'no link');
      for (final s in [FreyaLinkState.off, FreyaLinkState.starting, FreyaLinkState.alone]) {
        await setLink(g, s);
        expect(find.byKey(status), findsNothing, reason: '$s');
      }
      await setLink(g, FreyaLinkState.following);
      expect(find.byKey(status), findsOneWidget);
      expect(readAfterTime(following), findsOneWidget);
      expect(find.byTooltip(following), findsOneWidget);
      await setLink(g, FreyaLinkState.watchBusy);
      expect(readAfterTime(busy), findsOneWidget);
      // The rest page too.
      await setLink(g, FreyaLinkState.following);
      await g.log(8, 60);
      expect(find.byKey(status), findsOneWidget, reason: 'rest page');
      await setLink(g, FreyaLinkState.alone);
      expect(find.byKey(status), findsNothing, reason: 'Phone alone: nothing on the rest page');
      semantics.dispose();
    });
  }

  /// What the watch sign must never cover (review U1): every button of the page.
  final pageButtons = find.byWidgetPredicate(
    (w) =>
        w is FreyaPrimaryButton ||
        w is FreyaSecondaryButton ||
        w is FreyaSquareButton ||
        w is IconButton,
  );

  for (final locale in [const Locale('pt', 'BR'), const Locale('en')]) {
    for (final (scale, width) in [(1.0, 393.0), (2.0, 320.0), (3.0, 320.0)]) {
      testGym(
        'the watch sign covers no button on any page (${locale.languageCode}, ${scale}x, $width pt)',
        (t) async {
          final g = await GymHarness.open(
            t,
            straight(),
            locale: locale,
            textScale: scale,
            size: Size(width, 852),
          );
          await setLink(g, FreyaLinkState.following);
          for (var set = 1; set <= 4; set++) {
            for (final page in ['set $set', 'rest $set']) {
              final icon = t.getRect(find.byKey(status));
              expect(pageButtons, findsWidgets, reason: page);
              for (final e in pageButtons.evaluate()) {
                final button = t.getRect(find.byElementPredicate((x) => x == e));
                expect(
                  icon.overlaps(button),
                  isFalse,
                  reason: '$page: ${e.widget} $button under $icon',
                );
              }
              expect(icon.left, greaterThanOrEqualTo(0), reason: page);
              expect(icon.top, greaterThanOrEqualTo(59), reason: '$page: below the status bar');
              expect(t.takeException(), isNull, reason: '$page: no overflow');
              if (page.startsWith('set')) {
                await g.log(8, 60);
              } else {
                await g.skipRest();
              }
            }
          }
          // The end page has no top bar: nothing of the sign there (the start page neither, see the first test).
          expect(find.byKey(status), findsNothing, reason: 'end page');
          expect(pageButtons, findsWidgets, reason: 'end page');
          expect(t.takeException(), isNull, reason: 'end page');
        },
      );
    }
  }
}
