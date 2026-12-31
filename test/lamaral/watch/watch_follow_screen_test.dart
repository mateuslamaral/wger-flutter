// Freya (lamaral fork) — step 5 (tool/lamaral/watch/STEP5-PLAN.md §4): gym mode while the phone follows a workout
// started on the watch.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/watch_follow.dart';
import 'package:wger/lamaral/watch/watch_follow_screen.dart';

import '../../helpers/pump_app.dart';
import '../gym_ui/freya_a11y.dart';

const _owner = '7@3f2a9c1e';
const _sid = '0193f1a2-7b00-7c3d-8e4f-00000000000a';
const _pt = Locale('pt', 'BR');
const _en = Locale('en');

WatchLinkLive _live({
  int lastSeq = 3,
  WatchLinkRest? rest,
  bool paused = false,
  WatchLinkPhase phase = WatchLinkPhase.active,
  List<String> done = const ['1:1', '1:2'],
}) => WatchLinkLive(
  owner: _owner,
  sessionId: _sid,
  routineId: 3,
  dayId: 11,
  iteration: 1,
  setKey: '1:3',
  draft: const WatchLinkValues(reps: 8, weight: 60, rir: 2, weightUnit: 1),
  canLog: true,
  rest: rest,
  paused: paused,
  phase: phase,
  done: done,
  lastSeq: lastSeq,
  unsent: 0,
  workoutStart: DateTime.now().subtract(const Duration(minutes: 12)).millisecondsSinceEpoch,
  sentAt: DateTime.now().millisecondsSinceEpoch,
  exercise: 'Supino reto',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(freyaWatchChannelName);
  late List<Map<String, Object?>> sent;
  late FutureOr<String?> Function(Map<String, Object?> m) reply;

  /// The watch applies each command (its lastSeq becomes the command's seq), and answers `status` with [_live].
  String? applies(Map<String, Object?> m) =>
      encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));

  setUp(() {
    sent = [];
    reply = applies;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'sendLink') {
        return null;
      }
      final m = jsonDecode(call.arguments as String) as Map<String, Object?>;
      sent.add(m);
      final r = await reply(m);
      if (r == null) {
        throw PlatformException(code: 'UNREACHABLE');
      }
      return r;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  List<Map<String, Object?>> commands() => [
    for (final m in sent)
      if (m['kind'] == 'cmd') m,
  ];

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    WatchLinkLive? live,
    bool led = true,
    Locale locale = _pt,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = ProviderContainer.test();
    c.read(watchFollowProvider.notifier).begin(live ?? _live(), led: led);
    await pumpApp(
      tester,
      Scaffold(body: freyaWatchFollowOr(const Text('gym pages'))),
      container: c,
      locale: locale,
      size: size,
    );
    // The follower's tickers stop with it.
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    return c;
  }

  FreyaPrimaryButton primary(WidgetTester tester) =>
      tester.widget<FreyaPrimaryButton>(find.byType(FreyaPrimaryButton));

  testWidgets("not following: gym mode's own pages", (tester) async {
    await pumpApp(tester, Scaffold(body: freyaWatchFollowOr(const Text('gym pages'))));
    expect(find.text('gym pages'), findsOneWidget);
  });

  testWidgets('the set: the watch numbers, steered with − and +, logged as the shown set', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.text('gym pages'), findsNothing);
    expect(find.text('Supino reto'), findsOneWidget);
    expect(find.text('Este treino começou no relógio. 2 séries feitas'), findsOneWidget);
    expect(find.text('Treino do relógio'), findsNothing, reason: 'the sign is read, not shown');
    expect(
      find.descendant(of: find.byType(Scrollable), matching: find.byType(FreyaPrimaryButton)),
      findsNothing,
      reason: 'the button stays at the bottom',
    );
    await tester.tap(find.byTooltip('Mais Reps'));
    await tester.tap(find.byTooltip('Mais Peso (kg)'));
    await tester.pump();
    expect(find.text('9'), findsOneWidget);
    expect(find.text('62,5'), findsOneWidget, reason: 'formatted in the locale');
    await tester.tap(find.text('Registrar série'));
    await tester.pump();
    final log = commands().single;
    expect((log['op'], log['seq'], log['setKey']), ('log', 4, '1:3'));
    expect(log['values'], {'reps': 9, 'weight': 62.5, 'rir': 2, 'weightUnit': 1});
    expect(c.read(watchFollowProvider)!.live.lastSeq, 4);
  });

  testWidgets('an older watch app (no freya_led): shown, said, and no button sends', (
    tester,
  ) async {
    await pump(tester, led: false, locale: _en);
    expect(find.text('To log from here, update the watch app.'), findsOneWidget);
    expect(primary(tester).onPressed, isNull);
    await tester.tap(find.byTooltip('More Reps'));
    await tester.tap(find.text('Save set'));
    await tester.tap(find.byTooltip('Workout menu'));
    await tester.pump();
    expect(commands(), isEmpty);
    expect(find.text('End workout'), findsNothing, reason: 'no menu');
  });

  testWidgets("the rest: the watch's countdown; Pular and +30 s name that rest", (tester) async {
    final endsAt = DateTime.now().add(const Duration(seconds: 95)).millisecondsSinceEpoch;
    reply = (m) => encodeWatchLink(
      _live(
        lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
        rest: WatchLinkRest(endsAt: endsAt + 30000, total: 120),
      ),
    );
    await pump(
      tester,
      live: _live(rest: WatchLinkRest(endsAt: endsAt, total: 90)),
    );
    expect(find.text('Descanso'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^1:3[0-5]$')), findsOneWidget);
    expect(find.byType(FreyaPrimaryButton), findsOneWidget);
    await tester.tap(find.text('+30 s'));
    await tester.pump();
    await tester.tap(find.byType(FreyaPrimaryButton));
    await tester.pump();
    expect(commands().map((m) => (m['op'], m['rest'])).toList(), [
      ('addRest', endsAt),
      ('skipRest', endsAt + 30000),
    ]);
  });

  testWidgets(
    'Encerrar treino: asked on the phone, sent with its time; the watch ends it and the follower says so',
    (tester) async {
      reply = (m) => encodeWatchLink(
        _live(
          lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
          phase: m['op'] == 'end' ? WatchLinkPhase.ended : WatchLinkPhase.active,
        ),
      );
      await pump(tester);
      await tester.tap(find.byTooltip('Menu do treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encerrar treino'));
      await tester.pumpAndSettle();
      expect(find.text('Encerrar o treino?'), findsOneWidget);
      expect(find.text('O treino termina no relógio e é salvo no Saúde.'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(commands(), isEmpty, reason: 'Cancelar sends nothing');
      await tester.tap(find.byTooltip('Menu do treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encerrar treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Encerrar treino'));
      await tester.pumpAndSettle();
      final end = commands().single;
      expect(end['op'], 'end');
      expect(end['at'], isA<int>());
      expect(find.text('Treino encerrado no relógio'), findsOneWidget);
      expect(find.text('Fechar'), findsOneWidget);
      expect(find.text('A última série não foi registrada.'), findsNothing);
    },
  );

  testWidgets('Pausar and Retomar from the menu', (tester) async {
    reply = (m) => encodeWatchLink(
      _live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3, paused: m['paused'] == true),
    );
    await pump(tester, locale: _en);
    await tester.tap(find.byTooltip('Workout menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('Paused on the watch'), findsOneWidget);
    await tester.tap(find.byTooltip('Workout menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(commands().map((m) => (m['op'], m['paused'])).toList(), [
      ('pause', true),
      ('pause', false),
    ]);
    expect(find.text('Paused on the watch'), findsNothing);
  });

  testWidgets('no answer: not sent, Tentar de novo sends the same command', (tester) async {
    reply = (_) => null;
    await pump(tester);
    await tester.tap(find.text('Registrar série'));
    await tester.pump();
    expect(find.text('Não enviado ao relógio.'), findsOneWidget);
    expect(primary(tester).onPressed, isNull, reason: 'the typed numbers wait for Tentar de novo');
    reply = applies;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();
    expect(commands(), hasLength(2));
    expect(commands()[1], commands()[0]);
    expect(find.text('Não enviado ao relógio.'), findsNothing);
  });

  testWidgets('a refused log says the last set was not logged', (tester) async {
    reply = (m) => encodeWatchLink(_live()); // its lastSeq stays 3: not applied
    await pump(tester, locale: _en);
    await tester.tap(find.byTooltip('More Reps'));
    await tester.tap(find.text('Save set'));
    await tester.pump();
    expect(find.text("The last set wasn't logged."), findsOneWidget);
  });

  testWidgets('its workout ends while the phone holds numbers: the last set was not logged', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Mais Reps'));
    reply = (_) => '{"v":2,"kind":"idle","unsent":0}';
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    expect(find.text('Treino encerrado no relógio'), findsOneWidget);
    expect(find.text('A última série não foi registrada.'), findsOneWidget);
  });

  testWidgets('out of reach: said, buttons off, asking goes on and the follower comes back', (
    tester,
  ) async {
    reply = (_) => null;
    await pump(tester);
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    expect(find.text('Relógio fora de alcance. O treino segue nele.'), findsOneWidget);
    expect(primary(tester).onPressed, isNull);
    reply = applies;
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    expect(find.text('Relógio fora de alcance. O treino segue nele.'), findsNothing);
    expect(primary(tester).onPressed, isNotNull);
  });

  for (final locale in [_pt, _en]) {
    for (final (name, live) in [
      ('set', _live()),
      (
        'rest',
        _live(
          rest: WatchLinkRest(
            endsAt: DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch,
            total: 120,
          ),
        ),
      ),
    ]) {
      testWidgets(
        'small iPhone, 3x text, ${locale.languageCode}: the $name page fits and can be tapped',
        (
          tester,
        ) async {
          await pump(
            tester,
            live: live,
            led: false,
            locale: locale,
            size: const Size(320, 568),
            textScale: 3,
          );
          expect(tester.takeException(), isNull);
          final countdown = find.descendant(
            of: find.byType(Scrollable),
            matching: find.textContaining(RegExp(r'^\d+:\d\d$')),
          );
          if (name == 'rest') {
            final box = tester.getSize(countdown);
            expect(box.width, greaterThan(box.height), reason: 'the countdown stays on one line');
          }
          expect(
            find.descendant(of: find.byType(Scrollable), matching: find.byType(FreyaPrimaryButton)),
            findsOneWidget,
            reason: 'large text: the button scrolls along, the content keeps the room',
          );
          await expectTouchable(tester);
        },
      );
    }
  }
}
