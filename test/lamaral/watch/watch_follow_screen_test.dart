// Freya (lamaral fork) — step 5 (tool/lamaral/watch/STEP5-PLAN.md §4): gym mode while the phone follows a workout
// started on the watch.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/notifications/workout_notification_controller.dart'
    show gymModeVisibleProvider;
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/providers/plate_weights.dart';
import 'package:wger/features/routines/providers/workout_logs_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/log_page.dart' show LogsPlatesWidget;
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rest_page.dart';
import 'package:wger/lamaral/gym_ui/freya_rir_picker.dart';
import 'package:wger/lamaral/gym_ui/freya_stepper_tile.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/watch/channel.dart';
import 'package:wger/lamaral/watch/gym_link.dart';
import 'package:wger/lamaral/watch/link.dart';
import 'package:wger/lamaral/watch/watch_follow.dart';
import 'package:wger/lamaral/watch/watch_follow_screen.dart';

import '../../../test_data/exercises.dart';
import '../../../test_data/routines.dart';
import '../../helpers/pump_app.dart';
import '../gym_ui/finders.dart';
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
  String? setKey = '1:3',
  WatchLinkValues? draft = const WatchLinkValues(reps: 8, weight: 60, rir: 2, weightUnit: 1),
  int routineId = 1,
  int dayId = 11,
  String? exercise = 'Supino reto',
}) => WatchLinkLive(
  owner: _owner,
  sessionId: _sid,
  routineId: routineId,
  dayId: dayId,
  iteration: 1,
  setKey: setKey,
  draft: draft,
  canLog: true,
  rest: rest,
  paused: paused,
  phase: phase,
  done: done,
  lastSeq: lastSeq,
  unsent: 0,
  workoutStart: DateTime.now().subtract(const Duration(minutes: 12)).millisecondsSinceEpoch,
  sentAt: DateTime.now().millisecondsSinceEpoch,
  exercise: exercise,
);

/// The phone's own gym mode on the watch's routine day: slot entry 1 with [sets] sets (the plan's total).
void _phonePlan(
  ProviderContainer c, {
  int sets = 4,
  RepetitionUnit unit = testRepetitionUnit1,
  num? rir,
  num? weightRounding,
  String comment = '',
  SlotEntryType type = SlotEntryType.normal,
}) {
  final exercise = getTestExercises().first;
  final routine = getTestRoutine()
    ..dayDataGym = [
      DayData(
        iteration: 1,
        date: DateTime(2024, 11, 1),
        day: Day(id: 11, routineId: 1, name: 'Push'),
        slots: [
          SlotData(
            isSuperset: false,
            exerciseIds: [exercise.id],
            setConfigs: [
              for (var i = 0; i < sets; i++)
                makeSetConfig(
                    exercise: exercise,
                    type: type,
                    repetitions: 8,
                    weight: 60,
                    repetitionsUnit: unit,
                    rir: rir,
                    textRepr: '8x60kg',
                  )
                  ..weightRounding = weightRounding
                  ..comment = comment,
            ],
          ),
        ],
      ),
    ];
  final n = c.read(gymStateProvider.notifier);
  n.state = GymModeState(
    showExercisePages: false,
    showTimerPages: true,
    dayId: 11,
    iteration: 1,
    routine: routine,
    isInitialized: true,
    workoutStart: DateTime.now(),
  );
  n.calculatePages();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(freyaWatchChannelName);
  late List<Map<String, Object?>> sent;
  late FutureOr<String?> Function(Map<String, Object?> m) reply;
  late List<String> ui;

  /// The watch applies each command (its lastSeq becomes the command's seq), and answers `status` with [_live].
  String? applies(Map<String, Object?> m) =>
      encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));

  setUp(() {
    // Gym mode's clear (the follower closing) forgets its saved progress
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    sent = [];
    ui = [];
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

  ProviderContainer container([List<Override> extra = const []]) => ProviderContainer.test(
    overrides: [
      ...extra,
      freyaLinkUiProvider.overrideWithValue((leaveGymMode: () => ui.add('leave'))),
      // Signed in as the followed workout's owner: the link keeps following.
      freyaLinkAccountProvider.overrideWithValue(
        () => (owner: _owner, optedIn: true, signedOut: false),
      ),
    ],
  );

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    WatchLinkLive? live,
    bool led = true,
    Locale locale = _pt,
    Size size = const Size(390, 844),
    double textScale = 1,
    void Function(ProviderContainer c)? before,
    bool route = false,
    List<Override> overrides = const [],
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = container(overrides);
    // Gym mode as the follower finds it: initialized on the watch's routine day (the plan's diamonds)
    (before ?? _phonePlan)(c);
    // The follower stands in gym mode's pages: gym mode shows.
    c.read(gymModeVisibleProvider.notifier).set(true);
    c.read(watchFollowProvider.notifier).begin(live ?? _live(), led: led);
    Widget screen() => Scaffold(body: freyaWatchFollowOr(const Text('gym pages')));
    if (route) {
      await pumpRoute(tester, (_) => screen(), container: c, locale: locale, size: size);
    } else {
      await pumpApp(tester, screen(), container: c, locale: locale, size: size);
    }
    // The follower's tickers stop with it.
    addTearDown(() => tester.pumpWidget(const SizedBox()));
    return c;
  }

  Finder logButton() => find.byKey(const ValueKey('watch-follow-log'));

  FreyaPrimaryButton primary(WidgetTester tester) =>
      tester.widget<FreyaPrimaryButton>(find.byType(FreyaPrimaryButton));

  testWidgets("not following: gym mode's own pages", (tester) async {
    await pumpApp(tester, Scaffold(body: freyaWatchFollowOr(const Text('gym pages'))));
    expect(find.text('gym pages'), findsOneWidget);
  });

  testWidgets('the set: the watch numbers, steered with − and +, logged with the check button', (
    tester,
  ) async {
    final c = await pump(tester);
    expect(find.text('gym pages'), findsNothing);
    // The watch's exercise, not the plan's name for the slot (plan §2.8: a swapped exercise is logged to that one)
    final planName = getTestExercises().first.getTranslation('pt').name;
    expect(find.text('Supino reto'), findsOneWidget, reason: "the watch's exercise");
    expect(find.text(planName), findsNothing);
    // The phone's words (approved 2027-01-01): RiR, not RIR
    expect(find.text('RiR'), findsOneWidget);
    expect(find.text('RIR'), findsNothing);
    expect(
      find.textContaining('começou no relógio'),
      findsNothing,
      reason: 'which set it is, instead',
    );
    expect(find.text('Treino do relógio'), findsNothing, reason: 'the sign is read, not shown');
    expect(
      find.descendant(of: find.byType(Scrollable), matching: find.byType(FreyaPrimaryButton)),
      findsNothing,
      reason: 'the button stays at the bottom',
    );
    // Gym mode's check: an icon, VoiceOver says "Registrar série"
    expect(find.text('Registrar série'), findsNothing);
    expect(primary(tester).icon, Icons.check_rounded);
    expect(primary(tester).iconOnly, isTrue);
    expect(primary(tester).label, 'Registrar série');
    await tester.tap(spoken('Aumentar Repetições'));
    await tester.tap(spoken('Aumentar Peso (kg)'));
    await tester.pump();
    expect(find.text('9'), findsOneWidget);
    // Gym mode's step where the plan sets no rounding (1.25), formatted in the locale
    expect(find.text('61,25'), findsOneWidget);
    await tester.tap(logButton());
    await tester.pump();
    final log = commands().single;
    expect((log['op'], log['seq'], log['setKey']), ('log', 4, '1:3'));
    expect(log['values'], {'reps': 9, 'weight': 61.25, 'rir': 2, 'weightUnit': 1});
    expect(c.read(watchFollowProvider)!.live.lastSeq, 4);
  });

  group("RiR: gym mode's chips (FreyaRirPicker), what the watch gets", () {
    Finder rirChip(String n) => find.descendant(
      of: find.byType(FreyaRirPicker),
      matching: find.descendant(of: find.byType(InkWell), matching: find.text(n)),
    );
    Future<void> tapShown(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump();
      await tester.tap(f);
      await tester.pump();
    }

    Future<Object?> loggedRir(WidgetTester tester) async {
      await tapShown(tester, logButton());
      return (commands().single['values']! as Map)['rir'];
    }

    for (final (locale, size, scale) in [
      (_pt, const Size(390, 844), 1.0),
      (_en, const Size(390, 844), 1.0),
      (_pt, const Size(320, 568), 2.0),
      (_en, const Size(320, 568), 2.0),
    ]) {
      final what = '${locale.languageCode}${scale == 1 ? '' : ', small iPhone at 200%'}';

      testWidgets('$what: the chosen number tapped again clears it; the watch gets rir null', (
        tester,
      ) async {
        reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
        await pump(
          tester,
          locale: locale,
          size: size,
          textScale: scale,
          before: (c) => _phonePlan(c, rir: 2),
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byTooltip(locale == _pt ? 'Mais RiR' : 'More RiR'),
          findsNothing,
          reason: 'no stepper',
        );
        await tapShown(tester, rirChip('2'));
        expect(rirChip('2'), findsOneWidget, reason: 'planned: the chips stay when cleared');
        expect(await loggedRir(tester), isNull);
      });

      testWidgets('$what: +½ sends the half value', (tester) async {
        reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
        await pump(tester, locale: locale, size: size, textScale: scale);
        await tapShown(tester, find.text('+½'));
        expect(rirChip('2½'), findsOneWidget);
        expect(await loggedRir(tester), 2.5);
      });
    }

    testWidgets(
      'not planned and cleared: "+ RiR" opens the chips again, and a number set there is sent',
      (
        tester,
      ) async {
        reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
        await pump(tester);
        await tapShown(tester, rirChip('2'));
        expect(
          rirChip('3'),
          findsNothing,
          reason: 'the plan asks for none: collapsed, as in gym mode',
        );
        await tapShown(
          tester,
          find.descendant(of: find.byType(FreyaRirPicker), matching: find.text('RiR')),
        );
        await tapShown(tester, rirChip('3'));
        expect(await loggedRir(tester), 3);
      },
    );

    testWidgets('a new set starts from its own draft, the chips closed again', (tester) async {
      // Every answer without RiR: the chips are open only because "RiR" was tapped
      reply = (_) => encodeWatchLink(
        _live(draft: const WatchLinkValues(reps: 8, weight: 60, rir: null, weightUnit: 1)),
      );
      await pump(
        tester,
        live: _live(draft: const WatchLinkValues(reps: 8, weight: 60, rir: null, weightUnit: 1)),
      );
      await tapShown(
        tester,
        find.descendant(of: find.byType(FreyaRirPicker), matching: find.text('RiR')),
      );
      expect(rirChip('3'), findsOneWidget);
      // The watch moves on to the next set (its next status answer).
      reply = (_) => encodeWatchLink(
        _live(
          setKey: '1:4',
          draft: const WatchLinkValues(reps: 8, weight: 60, rir: null, weightUnit: 1),
        ),
      );
      await tester.pump(watchFollowAskEvery);
      await tester.pump();
      expect(find.textContaining('4/4'), findsOneWidget);
      expect(rirChip('3'), findsNothing);
    });

    testWidgets('disabled while the follower cannot act (an older watch app)', (tester) async {
      await pump(tester, led: false);
      expect(tester.widget<FreyaRirPicker>(find.byType(FreyaRirPicker)).enabled, isFalse);
      await tapShown(tester, rirChip('3'));
      expect(rirChip('2'), findsOneWidget, reason: 'still 2');
      expect(find.text('+½'), findsOneWidget);
    });
  });

  group("gym mode's parts, so both screens behave alike", () {
    Future<void> logged(WidgetTester tester) async {
      await tester.tap(logButton());
      await tester.pump();
    }

    testWidgets("tap the number to type it (gym mode's keypad); sent with the set", (tester) async {
      reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
      await pump(tester);
      await tester.tap(spoken(RegExp('^Repetições: 8 .*Toque para digitar')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('freya-keypad-field')), '12');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('12'), findsOneWidget);
      await logged(tester);
      expect((commands().single['values']! as Map)['reps'], 12);
    });

    testWidgets("− and + step by the plan's rounding, as gym mode", (tester) async {
      reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
      await pump(tester, before: (c) => _phonePlan(c, weightRounding: 2.5));
      await tester.tap(spoken('Aumentar Peso (kg)'));
      await tester.pump();
      await logged(tester);
      expect((commands().single['values']! as Map)['weight'], 62.5);
    });

    testWidgets("the plan's set type and comment, as on gym mode's log page", (tester) async {
      await pump(
        tester,
        before: (c) => _phonePlan(c, type: SlotEntryType.dropset, comment: 'Pegada aberta'),
      );
      expect(find.textContaining('(DROPSET)'), findsOneWidget);
      expect(find.text('Pegada aberta'), findsOneWidget);
    });

    testWidgets("neither reps nor weight: gym mode's check says so, nothing is sent", (
      tester,
    ) async {
      final empty = _live(
        draft: const WatchLinkValues(reps: null, weight: null, rir: null, weightUnit: 1),
      );
      reply = (_) => encodeWatchLink(empty);
      await pump(tester, live: empty);
      await logged(tester);
      expect(commands(), isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SnackBar), findsOneWidget, reason: "gym mode's toast with the reason");
    });

    testWidgets('a logged set taps the hand, as gym mode', (tester) async {
      final haptics = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
        call,
      ) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      reply = (m) => encodeWatchLink(_live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3));
      await pump(tester);
      await logged(tester);
      expect(haptics, contains('HapticFeedbackType.mediumImpact'));
    });

    testWidgets(
      "the rest over: gym mode's green ring and ▶ Começar série, which the watch waits on",
      (
        tester,
      ) async {
        final over = _live(
          rest: WatchLinkRest(
            endsAt: DateTime.now().subtract(const Duration(seconds: 5)).millisecondsSinceEpoch,
            total: 120,
          ),
        );
        reply = (m) => encodeWatchLink(over);
        await pump(tester, live: over);
        expect(tester.widget<FreyaRestRing>(find.byType(FreyaRestRing)).over, isTrue);
        expect(find.byType(FreyaSecondaryButton), findsNothing, reason: 'no +30 s once it is over');
        await tester.tap(spoken('Começar série'));
        await tester.pump();
        expect(commands().single['op'], 'skipRest');
      },
    );

    for (final (what, scale) in [('1x', 1.0), ('2x', 2.0)]) {
      testWidgets(
        'the rest at $what: +30 s and ▶▶ as gym mode (2:3 side by side, ▶▶ first above)',
        (tester) async {
          final live = _live(
            rest: WatchLinkRest(
              endsAt: DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch,
              total: 120,
            ),
          );
          reply = (_) => encodeWatchLink(live);
          await pump(tester, live: live, textScale: scale);
          final extend = tester.getRect(find.byType(FreyaSecondaryButton));
          final skip = tester.getRect(find.byType(FreyaPrimaryButton));
          if (scale == 1) {
            expect(skip.width / extend.width, closeTo(1.5, 0.1));
          } else {
            expect(skip.bottom, lessThan(extend.top));
          }
        },
      );
    }

    testWidgets("the menu: gym mode's dialog; Fechar sends nothing", (tester) async {
      await pump(tester);
      await tester.tap(find.byTooltip('Menu do treino'));
      await tester.pumpAndSettle();
      expect(find.byType(FreyaIconTile), findsOneWidget);
      expect(freyaIcon(Icons.sports_score_rounded), findsOneWidget);
      await tester.tap(find.byType(FreyaIconTile));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(commands(), isEmpty);
    });

    testWidgets("the workout time only where gym mode's setting shows it", (tester) async {
      await pump(
        tester,
        before: (c) {
          _phonePlan(c);
          final n = c.read(gymStateProvider.notifier);
          n.state = n.state.copyWith(showWorkoutDuration: false);
        },
      );
      expect(find.textContaining(RegExp(r'^\d+:\d\d$')), findsNothing);
    });

    testWidgets("3x text: the title stops at 1.6x, as gym mode's header; the numbers grow", (
      tester,
    ) async {
      await pump(tester, size: const Size(320, 568), textScale: 3);
      expect(MediaQuery.textScalerOf(tester.element(find.text('Supino reto'))).scale(1), 1.6);
      expect(MediaQuery.textScalerOf(tester.element(find.text('8'))).scale(1), 3);
    });
  });

  group(
    "review of 53035058: gym mode's spacing, the set a number belongs to, the haptic, plates and Última vez",
    () {
      const bench = 'Bench press';
      final benchId = getTestExercises().first.id;
      String? appliesBench(Map<String, Object?> m) => encodeWatchLink(
        _live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3, exercise: bench),
      );

      List<Object?> haptics(WidgetTester tester) {
        final calls = <Object?>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') {
            calls.add(call.arguments);
          }
          return null;
        });
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        return calls;
      }

      testWidgets(
        "gym mode's header spacing: the title at the top, 4 before the comment, 24 before the numbers",
        (
          tester,
        ) async {
          await pump(tester, before: (c) => _phonePlan(c, comment: 'Pegada aberta'));
          final scroll = tester.getRect(find.byType(SingleChildScrollView));
          final title = tester.getRect(find.text('Supino reto'));
          final line = tester.getRect(
            find.ancestor(
              of: find.byKey(const ValueKey('watch-follow-set-of')),
              matching: find.byType(Wrap),
            ),
          );
          final comment = tester.getRect(find.text('Pegada aberta'));
          final tiles = tester.getRect(find.byType(FreyaStepperTile).first);
          // gym mode's list: 4 on top, the title, 12, the set line
          expect(title.top - scroll.top, 4);
          expect(line.top - title.bottom, 12);
          expect(comment.top - line.bottom, 4);
          expect(tiles.top - comment.bottom, 24);
        },
      );

      for (final (locale, size, scale) in [
        (_pt, const Size(390, 844), 1.0),
        (_en, const Size(320, 568), 2.0),
      ]) {
        final what = '${locale.languageCode} ${size.width.toInt()} ${scale}x';

        testWidgets('$what: a number typed while the watch moves on stays out of the next set', (
          tester,
        ) async {
          reply = applies;
          await pump(tester, locale: locale, size: size, textScale: scale);
          await tester.tap(
            spoken(RegExp(locale == _pt ? r'^Repetições: 8 ' : r'^Repetitions: 8 ')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(find.byKey(const ValueKey('freya-keypad-field')), '12');
          // The watch logs set 3 itself and shows set 4 (its next status answer), the keypad still open
          reply = (m) => encodeWatchLink(
            _live(
              lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
              setKey: '1:4',
              done: const ['1:1', '1:2', '1:3'],
              draft: const WatchLinkValues(reps: 5, weight: 60, rir: 2, weightUnit: 1),
            ),
          );
          await tester.pump(watchFollowAskEvery);
          await tester.pump();
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          expect(find.text('12'), findsNothing);
          expect(find.text('5'), findsOneWidget, reason: "set 4 keeps the watch's draft");
          await tester.ensureVisible(find.byKey(const ValueKey('watch-follow-log')));
          await tester.tap(find.byKey(const ValueKey('watch-follow-log')));
          await tester.pump();
          expect(commands().single['setKey'], '1:4');
          expect((commands().single['values']! as Map)['reps'], 5);
        });

        testWidgets(
          "$what: the plates and Última vez for the plan's exercise; a past set fills the numbers",
          (
            tester,
          ) async {
            reply = appliesBench;
            final past = Log(
              exerciseId: benchId,
              routineId: 1,
              repetitions: 10,
              weight: 62.5,
              rir: 1.5,
              date: DateTime.now().subtract(const Duration(days: 3)),
            )..id = 'past';
            await pump(
              tester,
              live: _live(exercise: bench),
              locale: locale,
              size: size,
              textScale: scale,
              overrides: [
                pastExerciseLogsProvider(
                  routineId: 1,
                  exerciseId: benchId,
                ).overrideWith((ref) => Stream.value([past])),
              ],
            );
            await tester.pumpAndSettle();
            expect(freyaIcon(Icons.album_outlined), findsOneWidget);
            await tester.ensureVisible(freyaIcon(Icons.history_rounded));
            await tester.tap(freyaIcon(Icons.history_rounded));
            await tester.pumpAndSettle();
            await tester.ensureVisible(find.byKey(const ValueKey('freya-past-log-past')));
            await tester.tap(find.byKey(const ValueKey('freya-past-log-past')));
            await tester.pump();
            await tester.ensureVisible(find.byKey(const ValueKey('watch-follow-log')));
            await tester.tap(find.byKey(const ValueKey('watch-follow-log')));
            await tester.pump();
            expect(commands().single['values'], {
              'reps': 10,
              'weight': 62.5,
              'rir': 1.5,
              'weightUnit': 1,
            });
            await tester.pump(const Duration(seconds: 5));
          },
        );
      }

      testWidgets(
        'a past set in pounds: its reps and RiR, the weight stays (the watch takes only its unit)',
        (
          tester,
        ) async {
          reply = appliesBench;
          final past = Log(
            exerciseId: benchId,
            routineId: 1,
            repetitions: 10,
            weight: 140,
            weightUnitId: 2,
            rir: 1,
            date: DateTime.now().subtract(const Duration(days: 3)),
          )..id = 'lb';
          await pump(
            tester,
            live: _live(exercise: bench),
            overrides: [
              pastExerciseLogsProvider(
                routineId: 1,
                exerciseId: benchId,
              ).overrideWith((ref) => Stream.value([past])),
            ],
          );
          await tester.pumpAndSettle();
          await tester.tap(freyaIcon(Icons.history_rounded));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('freya-past-log-lb')));
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('watch-follow-log')));
          await tester.pump();
          expect(commands().single['values'], {
            'reps': 10,
            'weight': 60,
            'rir': 1,
            'weightUnit': 1,
          });
          await tester.pump(const Duration(seconds: 5));
        },
      );

      testWidgets(
        'another exercise on the watch (a swap): no plates, no Última vez of the planned one',
        (tester) async {
          final past = Log(exerciseId: benchId, routineId: 1, repetitions: 10, weight: 62.5)
            ..id = 'past';
          await pump(
            tester,
            overrides: [
              pastExerciseLogsProvider(
                routineId: 1,
                exerciseId: benchId,
              ).overrideWith((ref) => Stream.value([past])),
            ],
          );
          await tester.pumpAndSettle();
          expect(find.text('Supino reto'), findsOneWidget);
          expect(freyaIcon(Icons.album_outlined), findsNothing);
          expect(freyaIcon(Icons.history_rounded), findsNothing);
        },
      );

      testWidgets("3x text: the plates button stops at 1.6x, in gym mode's header", (tester) async {
        reply = appliesBench;
        await pump(
          tester,
          live: _live(exercise: bench),
          size: const Size(320, 568),
          textScale: 3,
        );
        expect(
          MediaQuery.textScalerOf(tester.element(freyaIcon(Icons.album_outlined))).scale(1),
          1.6,
        );
      });

      testWidgets('the plates show the weight on screen', (tester) async {
        reply = appliesBench;
        final c = await pump(tester, live: _live(exercise: bench));
        await tester.tap(freyaIcon(Icons.album_outlined));
        await tester.pumpAndSettle();
        expect(find.byType(LogsPlatesWidget), findsOneWidget);
        expect(c.read(plateCalculatorProvider).totalWeight, 60);
      });

      for (final (what, answer) in [
        (
          'the watch refuses it ("não registrada")',
          (Map<String, Object?> m) => encodeWatchLink(_live()),
        ),
        (
          'no answer ("não enviado")',
          (Map<String, Object?> m) => m['kind'] == 'cmd' ? null : encodeWatchLink(_live()),
        ),
      ]) {
        testWidgets('no vibration when $what: gym mode vibrates once the set is saved', (
          tester,
        ) async {
          final calls = haptics(tester);
          reply = answer;
          await pump(tester);
          await tester.tap(find.byKey(const ValueKey('watch-follow-log')));
          await tester.pump();
          await tester.pump(watchFollowAnswerWithin);
          expect(commands(), hasLength(1));
          expect(calls, isEmpty);
        });
      }
    },
  );

  group(
    'review of bdde6b52: the numbers on screen are the ones sent; reps copied in their unit',
    () {
      const bench = 'Bench press';
      final benchId = getTestExercises().first.id;
      String? appliesBench(Map<String, Object?> m) => encodeWatchLink(
        _live(lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3, exercise: bench),
      );
      // Reached for status, no answer to a command: the set waits on "Tentar de novo".
      String? noCommand(Map<String, Object?> m) =>
          m['kind'] == 'cmd' ? null : encodeWatchLink(_live(exercise: bench));

      List<num?> shown(WidgetTester tester) => [
        for (final t in tester.widgetList<FreyaStepperTile>(find.byType(FreyaStepperTile))) t.value,
      ];

      Override pastLogs(List<Log> logs) => pastExerciseLogsProvider(
        routineId: 1,
        exerciseId: benchId,
      ).overrideWith((ref) => Stream.value(logs));

      Log past({int unit = REP_UNIT_REPETITIONS_ID, int reps = 10}) => Log(
        exerciseId: benchId,
        routineId: 1,
        repetitions: reps,
        repetitionsUnitId: unit,
        weight: 62.5,
        rir: 1.5,
        date: DateTime.now().subtract(const Duration(days: 3)),
      )..id = 'past';

      Future<void> openPast(WidgetTester tester) async {
        await tester.ensureVisible(freyaIcon(Icons.history_rounded));
        await tester.tap(freyaIcon(Icons.history_rounded));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('freya-past-log-past')));
      }

      for (final (what, lock, unlock) in [
        (
          'a set waiting on Tentar de novo',
          (WidgetTester tester) async {
            reply = noCommand;
            await tester.tap(logButton());
            await tester.pump();
            expect(find.text('Não enviado ao relógio.'), findsOneWidget);
          },
          (WidgetTester tester) async {
            reply = appliesBench;
            await tester.ensureVisible(find.text('Tentar de novo'));
            await tester.tap(find.text('Tentar de novo'));
            await tester.pump();
          },
        ),
        (
          'the watch out of reach',
          (WidgetTester tester) async {
            reply = (_) => null;
            await tester.pump(watchFollowAskEvery);
            await tester.pump(watchFollowAnswerWithin);
            expect(find.textContaining('fora de alcance'), findsOneWidget);
          },
          (WidgetTester tester) async {
            reply = appliesBench;
            await tester.pump(watchFollowAskEvery);
            await tester.pump();
            await tester.ensureVisible(logButton());
            await tester.tap(logButton());
            await tester.pump();
          },
        ),
      ]) {
        testWidgets('$what: a past set changes nothing, and what is sent is what shows', (
          tester,
        ) async {
          reply = appliesBench;
          await pump(
            tester,
            live: _live(exercise: bench),
            overrides: [
              pastLogs([past()]),
            ],
          );
          await tester.pumpAndSettle();
          await lock(tester);
          await openPast(tester);
          await tester.tap(find.byKey(const ValueKey('freya-past-log-past')));
          await tester.pump();
          expect(shown(tester), [8, 60]);
          expect(find.text('Dados copiados para o novo registro'), findsNothing);
          // The other ways in are off too
          expect(
            tester
                .widgetList<FreyaStepperTile>(find.byType(FreyaStepperTile))
                .map((t) => t.enabled),
            [false, false],
          );
          expect(tester.widget<FreyaRirPicker>(find.byType(FreyaRirPicker)).enabled, isFalse);
          await unlock(tester);
          expect((commands().last['values']! as Map)['reps'], 8);
          expect((commands().last['values']! as Map)['weight'], 60);
          expect(shown(tester), [8, 60]);
          await tester.pump(const Duration(seconds: 5));
        });
      }

      testWidgets('the keypad open when the watch goes out of reach: its OK changes nothing', (
        tester,
      ) async {
        reply = applies;
        await pump(tester);
        await tester.tap(spoken(RegExp(r'^Repetições: 8 ')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('freya-keypad-field')), '12');
        reply = (_) => null;
        await tester.pump(watchFollowAskEvery);
        await tester.pump(watchFollowAnswerWithin);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(shown(tester), [8, 60]);
        reply = applies;
        await tester.pump(watchFollowAskEvery);
        await tester.pump();
        await tester.tap(logButton());
        await tester.pump();
        expect((commands().single['values']! as Map)['reps'], 8);
      });

      testWidgets(
        "a set waiting on Tentar de novo keeps its numbers when the watch's draft changes",
        (
          tester,
        ) async {
          await pump(tester);
          reply = (m) => m['kind'] == 'cmd' ? null : encodeWatchLink(_live());
          await tester.tap(logButton());
          await tester.pump();
          expect(find.text('Não enviado ao relógio.'), findsOneWidget);
          // In reach again, the set not applied there; the watch's draft is now 9 reps
          reply = (m) => m['kind'] == 'cmd'
              ? null
              : encodeWatchLink(
                  _live(draft: const WatchLinkValues(reps: 9, weight: 60, rir: 2, weightUnit: 1)),
                );
          await tester.pump(watchFollowAskEvery);
          await tester.pump();
          expect(shown(tester), [8, 60]);
          reply = applies;
          await tester.tap(find.text('Tentar de novo'));
          await tester.pump();
          expect(commands()[1], commands()[0]);
          expect((commands()[1]['values']! as Map)['reps'], 8);
        },
      );

      const seconds = RepetitionUnit(id: 3, name: 'Seconds');
      for (final (what, planUnit, pastUnit, reps) in [
        ('30 seconds on a set of reps: the reps stay', testRepetitionUnit1, seconds.id, 8),
        ('30 seconds on a timed set: copied', seconds, seconds.id, 30),
        ('30 reps on a timed set: the seconds stay', seconds, REP_UNIT_REPETITIONS_ID, 8),
      ]) {
        testWidgets('a past set of $what; weight and RiR copied', (tester) async {
          reply = appliesBench;
          await pump(
            tester,
            live: _live(exercise: bench),
            before: (c) => _phonePlan(c, unit: planUnit),
            overrides: [
              pastLogs([past(unit: pastUnit, reps: 30)]),
            ],
          );
          await tester.pumpAndSettle();
          await openPast(tester);
          await tester.tap(find.byKey(const ValueKey('freya-past-log-past')));
          await tester.pump();
          await tester.ensureVisible(logButton());
          await tester.tap(logButton());
          await tester.pump();
          expect(commands().single['values'], {
            'reps': reps,
            'weight': 62.5,
            'rir': 1.5,
            'weightUnit': 1,
          });
          await tester.pump(const Duration(seconds: 5));
        });
      }
    },
  );

  testWidgets('asked at once, not only after the first 3 s', (tester) async {
    await pump(tester);
    expect(sent.where((m) => m['kind'] == 'status'), isNotEmpty);
  });

  testWidgets(
    'which set: the number from the set key, the diamonds and total from the phone plan',
    (
      tester,
    ) async {
      await pump(tester, live: _live(), before: _phonePlan);
      final row = find.byKey(const ValueKey('watch-follow-set-of'));
      expect(find.descendant(of: row, matching: find.text('3/4')), findsOneWidget);
      final dots = tester.widgetList<FreyaSetDot>(
        find.descendant(of: row, matching: find.byType(FreyaSetDot)),
      );
      expect(dots.map((d) => (d.done, d.current)).toList(), [
        (true, false),
        (true, false),
        (false, true),
        (false, false),
      ]);
      expect(find.bySemanticsLabel(RegExp('3.*4')), findsWidgets);
      expect(
        // The span's spoken label ("Plano: …") is part of its plain text, as on gym mode's log page
        find.textContaining(RegExp(r'8\s×\s60\skg$')),
        findsOneWidget,
        reason: "the plan's numbers, as on the log page",
      );
    },
  );

  testWidgets('without the phone plan (another day): the number alone', (tester) async {
    reply = (_) => encodeWatchLink(_live(dayId: 99));
    await pump(tester, live: _live(dayId: 99), before: _phonePlan);
    final row = find.byKey(const ValueKey('watch-follow-set-of'));
    expect(find.text('Supino reto'), findsOneWidget, reason: "the watch's name for it");
    expect(find.descendant(of: row, matching: find.text('3')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.byType(FreyaSetDot)), findsNothing);
  });

  testWidgets('a timed set is named by its unit, not REPS', (tester) async {
    await pump(
      tester,
      live: _live(),
      before: (c) => _phonePlan(c, unit: testRepetitionUnit2),
    );
    expect(find.text('HOURS'), findsOneWidget);
    expect(find.text('REPS'), findsNothing);
    expect(spoken('Aumentar Hours'), findsOneWidget);
  });

  testWidgets("the watch's new draft of the same set shows until the phone edits it", (
    tester,
  ) async {
    var draftReps = 10;
    reply = (m) => encodeWatchLink(
      _live(
        lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
        draft: WatchLinkValues(reps: draftReps, weight: 60, rir: 2, weightUnit: 1),
      ),
    );
    await pump(tester);
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    expect(find.text('10'), findsOneWidget, reason: 'edited on the watch');
    await tester.tap(spoken('Aumentar Repetições'));
    await tester.pump();
    draftReps = 12;
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    expect(find.text('11'), findsOneWidget, reason: "the phone's edit stays");
    await tester.tap(logButton());
    await tester.pump();
    expect((commands().single['values']! as Map)['reps'], 11);
  });

  testWidgets('an older watch app (no freya_led): shown, said, and no button sends', (
    tester,
  ) async {
    await pump(tester, led: false, locale: _en);
    expect(find.text('To log from here, update the watch app.'), findsOneWidget);
    expect(primary(tester).onPressed, isNull);
    await tester.tap(spoken('Raise Repetitions'));
    await tester.tap(logButton());
    await tester.tap(find.byTooltip('Workout menu'));
    await tester.pump();
    expect(commands(), isEmpty);
    expect(find.text('End workout'), findsNothing, reason: 'no menu');
  });

  testWidgets(
    "the rest: gym mode's ring from the rest's total, the next set's card; Pular and +30 s",
    (
      tester,
    ) async {
      final endsAt = DateTime.now().add(const Duration(seconds: 95)).millisecondsSinceEpoch;
      reply = (m) => encodeWatchLink(
        _live(
          lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
          rest: WatchLinkRest(endsAt: m['kind'] == 'cmd' ? endsAt + 30000 : endsAt, total: 120),
        ),
      );
      await pump(
        tester,
        live: _live(rest: WatchLinkRest(endsAt: endsAt, total: 120)),
        before: _phonePlan,
      );
      // As gym mode's rest page: no heading, the top bar says it
      expect(find.text('Descanso'), findsNothing);
      expect(spoken('Descanso'), findsOneWidget);
      final ring = tester.widget<FreyaRestRing>(find.byType(FreyaRestRing));
      expect(ring.time, matches(RegExp(r'^1:3[0-5]$')));
      expect(
        ring.progress,
        closeTo(1 - 95 / 120, 0.02),
        reason: 'the ring runs down over the rest.total',
      );
      final card = tester.widget<FreyaUpNextCard>(find.byType(FreyaUpNextCard));
      expect((card.setNumber, card.current), (3, 2));
      expect(card.name, 'Supino reto', reason: "the watch's exercise");
      expect(card.setText, matches(RegExp(r'^8\s×\s60\skg$')));
      expect(card.sets, [true, true, false, false]);
      await tester.tap(find.text('+30 s'));
      await tester.pump();
      await tester.tap(find.byType(FreyaPrimaryButton));
      await tester.pump();
      expect(commands().map((m) => (m['op'], m['rest'])).toList(), [
        ('addRest', endsAt),
        ('skipRest', endsAt + 30000),
      ]);
    },
  );

  testWidgets(
    'Encerrar treino: asked on the phone, sent with its time; the watch ends it and gym mode closes by itself',
    (tester) async {
      reply = (m) => encodeWatchLink(
        _live(
          lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
          phase: m['op'] == 'end' ? WatchLinkPhase.ended : WatchLinkPhase.active,
        ),
      );
      final c = await pump(tester);
      await tester.tap(find.byTooltip('Menu do treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encerrar treino'));
      await tester.pumpAndSettle();
      expect(find.text('Encerrar o treino?'), findsOneWidget);
      expect(find.text('O treino termina no relógio e é salvo no Saúde.'), findsOneWidget);
      expect(find.text('Cancelar'), findsNothing, reason: '"Voltar", the word of both apps');
      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();
      expect(commands(), isEmpty, reason: 'Voltar sends nothing');
      await tester.tap(find.byTooltip('Menu do treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encerrar treino'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Encerrar treino'));
      await tester.pumpAndSettle();
      final end = commands().single;
      expect(end['op'], 'end');
      expect(end['at'], isA<int>());
      expect(c.read(watchFollowProvider), isNull, reason: 'closed by itself');
      expect(ui, ['leave']);
      expect(find.text('A última série não foi registrada.'), findsNothing);
    },
  );

  // Every set of the phone's plan (_phonePlan: four sets of slot entry 1)
  const all = ['1:1', '1:2', '1:3', '1:4'];

  testWidgets('after the last set: the button is Encerrar treino, with no second question', (
    tester,
  ) async {
    reply = (m) => encodeWatchLink(
      _live(
        lastSeq: m['kind'] == 'cmd' ? m['seq']! as int : 3,
        setKey: null,
        done: all,
        phase: m['op'] == 'end' ? WatchLinkPhase.ended : WatchLinkPhase.endPrompt,
      ),
    );
    await pump(
      tester,
      live: _live(setKey: null, done: all, phase: WatchLinkPhase.endPrompt),
    );
    expect(find.text('Todas as séries feitas'), findsOneWidget);
    expect(primary(tester).onPressed, isNotNull);
    await tester.tap(find.widgetWithText(FreyaPrimaryButton, 'Encerrar treino'));
    await tester.pumpAndSettle();
    expect(find.text('Encerrar o treino?'), findsNothing);
    expect(commands().single['op'], 'end');
    expect(ui, ['leave']);
  });

  // As the watch sends it: no set key in any phase but active (LedCommands.live)
  for (final (what, live, before) in [
    (
      'the watch asks "end?" with sets left',
      _live(setKey: null, phase: WatchLinkPhase.endPrompt),
      _phonePlan,
    ),
    ('no set with sets left (skipped exercises)', _live(setKey: null), _phonePlan),
    (
      'every set done but the phone has no plan for that day',
      _live(setKey: null, done: all, dayId: 99, phase: WatchLinkPhase.endPrompt),
      _phonePlan,
    ),
  ]) {
    testWidgets('$what: "Encerrar o treino?", never "all sets done"', (tester) async {
      reply = (_) => encodeWatchLink(live);
      await pump(tester, live: live, before: before);
      expect(find.text('Encerrar o treino?'), findsOneWidget);
      expect(
        find.text('Todas as séries feitas'),
        findsNothing,
        reason: 'one tap would end it early',
      );
      expect(logButton(), findsNothing);
      await tester.tap(find.widgetWithText(FreyaPrimaryButton, 'Encerrar treino'));
      await tester.pump();
      expect(commands().single['op'], 'end');
    });
  }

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
    await pump(tester);
    reply = (_) => null; // in reach for the first ask, gone for the tap
    await tester.tap(logButton());
    await tester.pump();
    expect(find.text('Não enviado ao relógio.'), findsOneWidget);
    expect(find.text('Descartar'), findsNothing, reason: 'a set is never dropped this way');
    expect(primary(tester).onPressed, isNull, reason: 'the typed numbers wait for Tentar de novo');
    reply = applies;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();
    expect(commands(), hasLength(2));
    expect(commands()[1], commands()[0]);
    expect(find.text('Não enviado ao relógio.'), findsNothing);
  });

  testWidgets('an unsent pause can be dropped: Descartar', (tester) async {
    final c = await pump(tester);
    reply = (_) => null; // in reach for the first ask, gone for the tap
    await tester.tap(find.byTooltip('Menu do treino'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pausar'));
    await tester.pumpAndSettle();
    expect(find.text('Não enviado ao relógio.'), findsOneWidget);
    await tester.tap(find.text('Descartar'));
    await tester.pump();
    expect(find.text('Não enviado ao relógio.'), findsNothing);
    expect(c.read(watchFollowProvider)!.unsent, isNull);
  });

  testWidgets('a refused log says the last set was not logged', (tester) async {
    reply = (m) => encodeWatchLink(_live()); // its lastSeq stays 3: not applied
    await pump(tester, locale: _en);
    await tester.tap(spoken('Raise Repetitions'));
    await tester.tap(logButton());
    await tester.pump();
    expect(find.text("The last set wasn't logged."), findsOneWidget);
  });

  testWidgets('its workout ends while the phone holds numbers: closed, and only that is said', (
    tester,
  ) async {
    final c = await pump(tester, route: true);
    await tester.tap(spoken('Aumentar Repetições'));
    reply = (_) => '{"v":2,"kind":"idle","unsent":0}';
    await tester.pump(watchFollowAskEvery);
    await tester.pump();
    await tester.pump();
    expect(c.read(watchFollowProvider), isNull);
    expect(ui, ['leave']);
    expect(
      find.text('A última série não foi registrada.'),
      findsOneWidget,
      reason: 'a toast that stays',
    );
    expect(find.text('Treino encerrado no relógio'), findsNothing);
  });

  testWidgets(
    'out of reach: the sign struck through, said, buttons off; asking goes on and it comes back',
    (
      tester,
    ) async {
      reply = (_) => null;
      await pump(tester);
      await tester.pump(watchFollowAskEvery);
      await tester.pump();
      Icon sign() => tester.widget<Icon>(find.byKey(const ValueKey('freya-top-bar-status')));
      expect(find.text('Relógio fora de alcance. O treino segue nele.'), findsOneWidget);
      expect(sign().icon, Icons.watch_off_outlined);
      expect(primary(tester).onPressed, isNull);
      reply = applies;
      await tester.pump(watchFollowAskEvery);
      await tester.pump();
      expect(find.text('Relógio fora de alcance. O treino segue nele.'), findsNothing);
      expect(sign().icon, Icons.watch_rounded);
      expect(primary(tester).onPressed, isNotNull);
    },
  );

  group('the X', () {
    testWidgets('closes gym mode at once; the watch gets nothing', (tester) async {
      await pump(tester, route: true);
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();
      expect(find.byKey(routeLauncherKey), findsOneWidget, reason: 'back below gym mode');
      expect(commands(), isEmpty, reason: "the watch's workout goes on");
    });

    testWidgets('with a set the watch never got: asks first', (tester) async {
      await pump(tester, route: true);
      reply = (_) => null; // in reach for the first ask, gone for the tap
      await tester.tap(logButton());
      await tester.pump();
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();
      expect(find.text('A última série não foi registrada.'), findsOneWidget);
      expect(find.text('Tente de novo, ou feche e registre a série no relógio.'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byKey(routeLauncherKey), findsNothing, reason: 'still open');
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Fechar'));
      await tester.pumpAndSettle();
      expect(find.byKey(routeLauncherKey), findsOneWidget);
    });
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
      ('after the last set', _live(setKey: null, phase: WatchLinkPhase.endPrompt)),
    ]) {
      testWidgets(
        'small iPhone, 3x text, ${locale.languageCode}: the $name page fits and can be tapped',
        (tester) async {
          reply = (_) => encodeWatchLink(live);
          await pump(
            tester,
            live: live,
            led: false,
            locale: locale,
            size: const Size(320, 568),
            textScale: 3,
          );
          expect(tester.takeException(), isNull);
          if (name == 'rest') {
            final box = tester.getSize(
              find.descendant(
                of: find.byType(FreyaRestRing),
                matching: find.textContaining(RegExp(r'^\d+:\d\d$')),
              ),
            );
            expect(box.width, greaterThan(box.height), reason: 'the countdown stays on one line');
          }
          expect(
            find.descendant(of: find.byType(Scrollable), matching: find.byType(FreyaPrimaryButton)),
            findsNothing,
            reason: "pinned at the bottom, as on gym mode's pages; the title stops at 1.6x",
          );
          await expectTouchable(tester);
        },
      );
    }
  }
}
