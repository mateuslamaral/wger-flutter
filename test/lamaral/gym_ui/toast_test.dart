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

import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/error_dialogs.dart';
import 'package:wger/core/snackbar.dart';
import 'package:wger/features/routines/providers/gym_log_notifier.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/exercise_overview.dart';
import 'package:wger/features/routines/widgets/gym_mode/gym_mode.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/progression/target_card.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

import '../../helpers/fake_connectivity.dart';
import '../../helpers/pump_app.dart';
import 'progression/gym_harness.dart';
import 'progression/harness.dart';

/// Under the clock, the menu and the close button.
const _headerBottom = 119.0;

/// A message with a button, as gym mode can show one (the watch link's former "Encerrar aqui também?" was the case
/// these checks were written for): test-only, so the layout and contrast checks keep a toast with its own action.
void showToastWithButton(
  ScaffoldMessengerState messenger, {
  required bool pt,
  required VoidCallback onEnd,
}) {
  messenger.showSnackBar(
    SnackBar(
      content: Text(pt ? 'Mensagem de teste com um botão.' : 'A test message with a button.'),
      duration: const Duration(minutes: 1),
      persist: false,
      action: SnackBarAction(label: pt ? 'Encerrar' : 'End', onPressed: onEnd),
    ),
  );
}

void main() {
  installFakeConnectivity();
  setUpAll(loadRealFonts);
  setUp(
    () => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty(),
  );

  FakeWger straight() => FakeWger([
    entryJson(exercise: 5, weight: 60, reps: 8, sets: 4, rest: 90),
    entryJson(id: 2, slot: 2, exercise: 6, weight: 40, reps: 10, sets: 4, rest: 90),
  ]);
  FakeWger superset() => FakeWger([
    entryJson(exercise: 4, weight: 40, reps: 8, sets: 3),
    entryJson(id: 2, slot: 1, exercise: 7, weight: 40, reps: 10, sets: 3, rest: 90),
  ])..supersets = {1};

  BuildContext page(WidgetTester t) => t.element(find.byType(GymMode));

  Rect toast(WidgetTester t) => t.getRect(
    find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first,
  );

  List<IconData?> toastIcons(WidgetTester t) => [
    for (final i in t.widgetList<Icon>(
      find.descendant(of: find.byType(SnackBar), matching: find.byType(FreyaIcon)),
    ))
      i.icon,
  ];

  final pageButtons = find.byWidgetPredicate(
    (w) =>
        w is FreyaPrimaryButton ||
        w is FreyaSecondaryButton ||
        w is FreyaSquareButton ||
        w is IconButton,
  );

  /// The toast on screen covers no button of the page and nothing of its header.
  void expectClear(WidgetTester t, String where) {
    final box = toast(t);
    expect(pageButtons, findsWidgets, reason: where);
    for (final e in pageButtons.evaluate()) {
      final button = t.getRect(find.byElementPredicate((x) => x == e));
      expect(box.overlaps(button), isFalse, reason: '$where: ${e.widget} $button under $box');
    }
    expect(box.top, greaterThanOrEqualTo(_headerBottom), reason: where);
  }

  /// Shows the app's own messages for no connection and an ended session, then a message with its own button,
  /// on the page that is open.
  Future<void> check(GymHarness g, String where) async {
    final messenger = ScaffoldMessenger.of(page(g.t));
    final l = AppLocalizations.of(page(g.t));
    for (final (show, icons) in [
      (() => handleError(http.ClientException('offline'), null), [Icons.warning_rounded]),
      (showSessionExpiredSnackbar, [Icons.warning_rounded]),
      (
        () => showToastWithButton(messenger, pt: l.localeName.startsWith('pt'), onEnd: () {}),
        <IconData>[],
      ),
    ]) {
      show();
      await g.settle();
      expectClear(g.t, where);
      expect(toastIcons(g.t), icons, reason: where);
      messenger.removeCurrentSnackBar();
      await g.settle();
    }
  }

  for (final (name, size, scale, locale) in [
    ('PT', const Size(393, 852), 1.0, const Locale('pt', 'BR')),
    ('EN on a small iPhone', const Size(375, 667), 1.0, const Locale('en')),
    ('PT with 200 % text', const Size(393, 852), 2.0, const Locale('pt', 'BR')),
    ('PT on a small iPhone, 200 % text', const Size(375, 667), 2.0, const Locale('pt', 'BR')),
    ('EN on a small iPhone, 200 % text', const Size(375, 667), 2.0, const Locale('en')),
    ('PT on a small iPhone, largest text', const Size(375, 667), 3.1, const Locale('pt', 'BR')),
    ('EN on a small iPhone, largest text', const Size(375, 667), 3.1, const Locale('en')),
    ('EN with the largest text', const Size(393, 852), 3.1, const Locale('en')),
  ]) {
    testGym('No toast covers a button of a gym page ($name)', (t) async {
      final g = await GymHarness.open(t, straight(), size: size, textScale: scale, locale: locale);
      final gym = g.h.container.read(gymStateProvider.notifier);
      await check(g, 'set');
      await g.log(8, 62.5);
      await check(g, 'rest');
      gymNow = gymNow.add(const Duration(seconds: 120));
      await t.pump(const Duration(seconds: 2));
      await check(g, 'rest over');
      gym.setCurrentPage(1);
      await g.settle();
      await check(g, 'done set');
      gym.setCurrentPage(0);
      await g.settle();
      await check(g, 'start');
      gym.goTo(g.state.pageIndexOf('session')!);
      await g.settle();
      await check(g, 'end');
      t.view.viewInsets = FakeViewPadding(bottom: size.height < 700 ? 260 : 336);
      await g.settle();
      await check(g, 'end with the keyboard');
      await t.ensureVisible(find.byType(FreyaPrimaryButton));
      await g.settle();
      await check(g, 'end with the keyboard, scrolled to the button');
      await g.close();
    });

    testGym('No toast covers a button of a superset page ($name)', (t) async {
      final g = await GymHarness.open(t, superset(), size: size, textScale: scale, locale: locale);
      await check(g, 'set');
      await g.log(8, 42.5);
      await check(g, 'second exercise');
      await g.log(10, 45);
      await check(g, 'rest');
      await g.close();
    });
  }

  testGym("The page's button and the toast's own button both take a tap", (t) async {
    final g = await GymHarness.open(t, straight());
    var ended = 0;
    showToastWithButton(ScaffoldMessenger.of(page(t)), pt: true, onEnd: () => ended++);
    await g.settle();
    await t.tap(find.byTooltip('Próximo'));
    await g.settle();
    expect(g.state.currentPage, 2);
    expect(find.byType(SnackBar), findsOneWidget);
    expectClear(t, 'after the page change');

    await t.tap(find.text('Encerrar'));
    await g.settle();
    expect(ended, 1);
    await g.close();
  });

  testGym('A corrected set says so above the buttons of the next page', (t) async {
    final g = await GymHarness.open(t, straight());
    await g.log(8, 60);
    g.h.container.read(gymStateProvider.notifier).setCurrentPage(1);
    await g.settle();
    await t.tap(find.byKey(const ValueKey('save-log-button')));
    await g.settle();
    expect(find.text('Salvo'), findsOneWidget);
    expect(toastIcons(t), [Icons.check_circle_rounded]);
    expectClear(t, 'corrected');
    await t.pump(const Duration(seconds: 3));
    await g.settle();
    await g.close();
  });

  testGym('Copied values say so with a check', (t) async {
    final g = await GymHarness.open(t, straight());
    await g.log(8, 60);
    g.h.container.read(gymStateProvider.notifier).setCurrentPage(1);
    await g.settle();
    final history = find.byIcon(Icons.history_rounded);
    await t.ensureVisible(history);
    await t.tap(history);
    await g.settle();
    final past = find.byWidgetPredicate((w) => '${w.key}'.contains('freya-past-log-')).first;
    await t.ensureVisible(past);
    await t.tap(past);
    await g.settle();
    expect(find.text(AppLocalizations.of(page(t)).dataCopied), findsOneWidget);
    expect(toastIcons(t), [Icons.check_circle_rounded]);
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    await g.close();
  });

  testGym('A set with nothing in it says so with a warning sign', (t) async {
    final g = await GymHarness.open(t, straight());
    final log = g.h.container.read(gymLogProvider.notifier);
    log.setLog(
      g.h.container.read(gymLogProvider)!.copyWith()
        ..repetitions = null
        ..weight = null,
    );
    await g.settle();
    await t.tap(find.byKey(const ValueKey('save-log-button')));
    await g.settle();
    expect(toastIcons(t), [Icons.warning_rounded]);
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    await g.close();
  });

  testGym('With little room above the buttons a toast still fits between them and the header', (
    t,
  ) async {
    // Nothing logged: "Sem salvar" stands below the button and lifts it
    final g = await GymHarness.open(t, straight(), size: const Size(375, 667), textScale: 3.1);
    g.h.container.read(gymStateProvider.notifier).goTo(g.state.pageIndexOf('session')!);
    await g.settle();
    t.view.viewInsets = const FakeViewPadding(bottom: 260);
    await g.settle();
    await t.ensureVisible(find.byType(FreyaPrimaryButton));
    await g.settle();
    expect(t.getRect(find.byType(FreyaPrimaryButton)).top, lessThan(230));
    await check(g, 'end with the keyboard, nothing logged');
    await g.close();
  });

  testGym('Without room above the buttons a toast stays below the header', (t) async {
    final g = await GymHarness.open(t, straight(), size: const Size(375, 667), textScale: 3.1);
    g.h.container.read(gymStateProvider.notifier).goTo(g.state.pageIndexOf('session')!);
    await g.settle();
    t.view.viewInsets = const FakeViewPadding(bottom: 360);
    await g.settle();
    await t.ensureVisible(find.byType(FreyaPrimaryButton));
    await g.settle();
    showToastWithButton(ScaffoldMessenger.of(page(t)), pt: true, onEnd: () {});
    await g.settle();
    expect(toast(t).top, greaterThanOrEqualTo(_headerBottom));
    expect(toast(t).bottom, lessThanOrEqualTo(667 - 360));
    await g.close();
  });

  double contrast(Color a, Color b) {
    final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
    return x > y ? x / y : y / x;
  }

  for (final brightness in Brightness.values) {
    testWidgets('Icon and button of a toast stand out: ${brightness.name} mode', (t) async {
      final semantics = t.ensureSemantics();
      await pumpApp(
        t,
        Theme(
          data: freyaTheme(brightness),
          child: ScaffoldMessenger(
            child: Scaffold(body: Builder(builder: (_) => const Text('page'))),
          ),
        ),
      );
      final context = t.element(find.text('page'));
      final messenger = ScaffoldMessenger.of(context);
      Color ground() => t
          .widget<Material>(
            find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first,
          )
          .color!;
      Color ink(Finder of) => t
          .widget<RichText>(find.descendant(of: of, matching: find.byType(RichText)))
          .text
          .style!
          .color!;

      for (final (worked, words, icon) in [
        (true, 'Salvo', Icons.check_circle_rounded),
        (false, 'Não salvou', Icons.warning_rounded),
      ]) {
        showFreyaToast(context, words, worked: worked);
        await t.pumpAndSettle();
        expect(toastIcons(t), [icon]);
        expect(contrast(ink(find.byType(FreyaIcon)), ground()), greaterThan(4.5), reason: words);
        // Beside the words, and only they are spoken
        final sign = t.getRect(find.byType(FreyaIcon));
        expect(sign.right, lessThan(t.getRect(find.text(words)).left));
        expect(find.bySemanticsLabel(words), findsOneWidget);
        messenger.removeCurrentSnackBar();
        await t.pumpAndSettle();
      }

      showToastWithButton(messenger, pt: true, onEnd: () {});
      await t.pumpAndSettle();
      expect(contrast(ink(find.text('Encerrar')), ground()), greaterThan(4.5));
      expect(toastIcons(t), isEmpty);
      semantics.dispose();
    });
  }

  test('Every toast of the new screens says whether it worked', () {
    final own = RegExp(r'\b(showSnackbar|SnackBar)\(');
    for (final f in Directory('lib/lamaral/gym_ui').listSync(recursive: true).whereType<File>()) {
      if (f.path.endsWith('.dart') && !f.path.endsWith('gym_ui/toast.dart')) {
        expect(own.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
      }
    }
  });

  testGym('A toast on the rest page leaves the update buttons free', (t) async {
    final g = await GymHarness.open(t, superset());
    await g.log(8, 42.5);
    await g.log(10, 45);
    expect(g.offers, hasLength(2));
    showSnackbar(page(t), AppLocalizations.of(page(t)).errorCouldNotConnectToServer);
    await g.settle();
    expect(toast(t).overlaps(t.getRect(find.byType(FreyaTargetCard))), isFalse);
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    await g.close();
  });

  testGym('For VoiceOver a toast ends above the buttons too', (t) async {
    final semantics = t.ensureSemantics();
    final g = await GymHarness.open(t, straight());
    showToastWithButton(ScaffoldMessenger.of(page(t)), pt: true, onEnd: () {});
    await g.settle();
    Rect? spokenToast;
    void walk(SemanticsNode node, Matrix4 parent) {
      final global = parent.multiplied(node.transform ?? Matrix4.identity());
      if (node.flagsCollection.isLiveRegion) {
        spokenToast = MatrixUtils.transformRect(global, node.rect);
      }
      node.visitChildren((child) {
        walk(child, global);
        return true;
      });
    }

    walk(t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!, Matrix4.identity());
    expect(spokenToast, isNotNull);
    expect(spokenToast!.top, lessThanOrEqualTo(toast(t).top));
    expect(
      spokenToast!.bottom,
      lessThan(t.getRect(find.byKey(const ValueKey('save-log-button'))).top),
    );
    await g.close();
    semantics.dispose();
  });

  testGym('A toast follows the buttons that scroll when the keyboard is open', (t) async {
    final g = await GymHarness.open(t, straight());
    g.h.container.read(gymStateProvider.notifier).goTo(g.state.pageIndexOf('session')!);
    await g.settle();
    t.view.viewInsets = const FakeViewPadding(bottom: 336);
    await g.settle();
    await t.ensureVisible(find.byType(FreyaPrimaryButton));
    await g.settle();
    final button = t.getRect(find.byType(FreyaPrimaryButton));
    expect(button.bottom, lessThanOrEqualTo(852 - 336));
    showSnackbar(page(t), 'toast');
    await g.settle();
    expect(toast(t).bottom, lessThanOrEqualTo(button.top));
    await t.pump(const Duration(seconds: 5));
    await g.settle();
    await g.close();
  });

  testGym('With the keyboard open a toast stays above the button and on screen', (t) async {
    final g = await GymHarness.open(t, straight());
    t.view.viewInsets = const FakeViewPadding(bottom: 336);
    await g.settle();
    await check(g, 'keyboard');
    t.view.viewInsets = FakeViewPadding.zero;
    await g.settle();
    await check(g, 'keyboard gone');
    await g.close();
  });

  testGym("A toast leaves the arrows of an exercise's own page free", (t) async {
    final g = await GymHarness.open(t, straight());
    g.h.container.read(gymStateProvider.notifier)
      ..setShowExercisePages(true)
      ..setCurrentPage(1);
    await g.settle();
    expect(find.byType(ExerciseOverview), findsOneWidget);
    await check(g, 'overview');
    await g.close();
  });

  testWidgets('A page kept alive off screen moves no toast', (t) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    final color = ValueNotifier(Colors.red);
    addTearDown(color.dispose);
    await pumpApp(
      t,
      FreyaGymScaffold(
        body: PageView(
          controller: controller,
          children: [
            _KeptPage(name: 'one', buttons: 200, color: color),
            _KeptPage(name: 'two', buttons: 100, color: color),
          ],
        ),
      ),
      size: const Size(390, 844),
    );
    showSnackbar(t.element(find.text('one')), 'toast');
    await t.pumpAndSettle();
    expect(toast(t).bottom, 844 - 200 - 4);

    for (final (page, buttons, repaints) in [
      (1, 100, true),
      (0, 200, true),
      (1, 100, false),
      (0, 200, false),
      (1, 100, false),
      (0, 200, false),
    ]) {
      controller.jumpToPage(page);
      for (var i = 0; i < 4; i++) {
        // Also in the frame the page leaves in
        if (repaints) {
          color.value = i.isEven ? Colors.blue : Colors.red;
        }
        await t.pump(const Duration(milliseconds: 20));
        expect(t.takeException(), isNull, reason: 'page $page, frame $i');
      }
      expect(toast(t).bottom, 844 - buttons - 4, reason: 'page $page');
    }
  });

  testWidgets('The page gets the room above the keyboard, once', (t) async {
    late MediaQueryData media;
    await pumpApp(
      t,
      FreyaGymScaffold(
        body: Builder(
          builder: (context) {
            media = MediaQuery.of(context);
            return const SizedBox.expand(key: ValueKey('page'));
          },
        ),
      ),
      size: const Size(390, 844),
    );
    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(t.view.reset);
    await t.pump();
    expect(t.getSize(find.byKey(const ValueKey('page'))).height, 844 - 300);
    expect(media.viewInsets.bottom, 0, reason: 'a field would leave room for it again');
  });

  testWidgets('Only the toast stops growing at 200 % text', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(t, const FreyaGymScaffold(body: Text('page')), size: const Size(393, 852));
    showSnackbar(t.element(find.text('page')), 'toast');
    await t.pumpAndSettle();
    double scale(String s) => MediaQuery.textScalerOf(t.element(find.text(s))).scale(10);
    expect(scale('page'), 30);
    expect(scale('toast'), 20);
  });

  testWidgets('A toast follows the mark, and goes to the bottom without one', (t) async {
    Widget app(double? height) => testApp(
      FreyaGymScaffold(
        body: Column(
          children: [
            const Expanded(child: Text('page')),
            if (height != null) FreyaToastFloor(child: SizedBox(height: height)),
          ],
        ),
      ),
    );
    setTestViewSize(t, const Size(393, 852));
    await t.pumpWidget(app(100));
    await t.pumpAndSettle();
    showSnackbar(t.element(find.text('page')), 'toast');
    await t.pumpAndSettle();
    expect(toast(t).bottom, 852 - 100 - 4);

    await t.pumpWidget(app(200));
    await t.pump();
    await t.pump();
    expect(toast(t).bottom, 852 - 200 - 4);

    await t.pumpWidget(app(null));
    await t.pump();
    await t.pump();
    expect(toast(t).bottom, 852 - 10);

    t.view.viewInsets = const FakeViewPadding(bottom: 300);
    await t.pump();
    await t.pump();
    expect(toast(t).bottom, 852 - 300 - 10, reason: 'above the keyboard');
  });
}

/// A page that stays alive off screen, as one with a text field does.
class _KeptPage extends StatefulWidget {
  const _KeptPage({required this.name, required this.buttons, required this.color});

  final String name;
  final double buttons;
  final ValueNotifier<Color> color;

  @override
  State<_KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends State<_KeptPage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      children: [
        Expanded(child: Text(widget.name)),
        FreyaToastFloor(
          child: ValueListenableBuilder(
            valueListenable: widget.color,
            builder: (_, value, _) => ColoredBox(
              color: value,
              child: SizedBox(height: widget.buttons),
            ),
          ),
        ),
      ],
    );
  }
}
