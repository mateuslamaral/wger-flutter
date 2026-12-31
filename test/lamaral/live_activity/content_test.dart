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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §12.1 (C1–C21)

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/lamaral/live_activity/live_activity.dart';
import 'package:wger/lamaral/privacy.dart';
import 'package:wger/lamaral/router.dart';
import 'package:wger/lamaral/watch/stored_rest.dart';

import '../../../test_data/routines.dart' show makeSlotData;
import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime.utc(2026, 12, 14, 18);
  late LaFixture f;

  setUp(() => f = LaFixture());
  tearDown(() => f.dispose());

  FreyaActivityContent? build({DateTime? now, Locale locale = ptBR, bool visible = true}) =>
      buildFreyaActivityContent(
        f.state,
        visible: visible,
        now: now ?? t0,
        i18n: i18nOf(locale),
        languageCode: locale.languageCode,
      );

  test('C1 working page → title, set X of Y, reps, detail', () {
    f.onPage(f.logs[1]);
    final c = build()!;
    expect(c.state.phase, FreyaActivityPhase.working);
    expect(c.state.title, 'Bench press');
    expect(c.state.setLine, 'Série 2 de 4 · 10 rep.');
    expect(c.state.setNo, 2);
    expect(c.state.setCount, 4);
    expect(c.state.detail, contains('60'));
  });

  group('C2 sentinel weight only in expanded fields', () {
    for (final (locale, form) in [(ptBR, '987,5'), (en, '987.5')]) {
      test(locale.languageCode, () {
        f.dispose();
        // The workout starts at t0: the real clock's seconds can have the 987 looked for below
        f = withClock(
          Clock.fixed(t0),
          () => LaFixture(routine: laRoutine(weightA: 987.5, reprA: '10 × $form kg')),
        );
        final nowRest = t0.add(const Duration(seconds: 10));
        final cases = <String, FreyaActivityContent>{};
        f.onPage(f.logs[1]);
        cases['working'] = build(locale: locale)!;
        f.onPage(f.timers[0], restStartedAt: t0);
        cases['resting'] = build(now: nowRest, locale: locale)!;
        cases['restOver'] = build(now: t0.add(const Duration(minutes: 5)), locale: locale)!;
        f.dispose();
        f = withClock(
          Clock.fixed(t0),
          () => LaFixture(routine: laRoutine(weightA: 987.5, reprA: '10 × $form kg', restA: null)),
        );
        f.onPage(f.timers[0], restStartedAt: t0);
        cases['countUp'] = build(now: nowRest, locale: locale)!;
        // review fix 9: also the exercise-overview page, the general phase and the finished end map
        f.onPage(f.overviews[0]);
        cases['overview'] = build(locale: locale)!;
        expect(cases.values.map((c) => c.state.phase), [
          FreyaActivityPhase.working,
          FreyaActivityPhase.resting,
          FreyaActivityPhase.restOver,
          FreyaActivityPhase.countUp,
          FreyaActivityPhase.working,
        ]);
        final noWeight = <String, FreyaActivityContent>{};
        f.onIndex(f.state.pages.firstWhere((p) => p.type != PageType.set).pageIndex);
        noWeight['general'] = build(locale: locale)!;
        expect(noWeight['general']!.state.phase, FreyaActivityPhase.general);
        f.markDone(2);
        f.onPage(f.logs[2]);
        final last = build(locale: locale)!;
        noWeight['finished'] = FreyaActivityContent(
          attributes: last.attributes,
          state: last.state.asFinished(
            languageCode: locale.languageCode,
            i18n: i18nOf(locale),
            now: t0.add(const Duration(minutes: 30)),
          ),
        );
        for (final MapEntry(key: phase, value: c) in noWeight.entries) {
          final text = jsonEncode({...c.attributes.toMap(), ...c.state.toMap()});
          expect(text, isNot(contains('987')), reason: '$phase: $text');
        }
        for (final MapEntry(key: phase, value: c) in cases.entries) {
          final map = {...c.attributes.toMap(), ...c.state.toMap()};
          for (final MapEntry(:key, :value) in map.entries) {
            if (kExpandedOnlyFields.contains(key)) {
              continue;
            }
            final text = '$value';
            expect(text, isNot(contains('987')), reason: '$phase.$key = $text');
          }
          final expanded = '${c.state.detail ?? ''}${c.state.nextDetail ?? ''}';
          expect(expanded, contains(form), reason: '$phase reaches the expanded fields');
        }
      });
    }

    test('policy and field set', () {
      expect(kExpandedOnlyFields, {'detail', 'nextDetail'});
      expect(lockScreenPolicy.showsWeight(FreyaSurface.activityExpanded), isTrue);
      for (final s in [
        FreyaSurface.activityLockScreen,
        FreyaSurface.activityCompact,
        FreyaSurface.activityMinimal,
        FreyaSurface.activityWatch,
      ]) {
        expect(lockScreenPolicy.showsWeight(s), isFalse, reason: '$s');
      }
      // the wire keys are exactly the Swift ContentState's 20 fields
      f.onPage(f.logs[0]);
      expect(build()!.state.toMap().keys.length, 20);
    });
  });

  test('C2b nextLine is built from freyaSetLine, never setOf', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(weightA: 987.5, reprA: '10 × 987,5 kg'));
    f.onPage(f.timers[0], restStartedAt: t0);
    final c = build(now: t0.add(const Duration(seconds: 5)))!;
    final next = f.logs[1];
    final i18n = i18nOf(ptBR);
    expect(
      c.state.nextLine,
      freyaCapBytes(
        i18n.workoutNotificationNext('Bench press · ${freyaSetLine(next, f.state, i18n, 'pt')}'),
      ),
    );
    expect(c.state.nextLine, 'A seguir: Bench press · Série 2 de 4 · 10 rep.');
    expect(c.state.nextLine, isNot(contains('987')));
  });

  test('C3 countdown rest → planned instants, staleDate = end', () {
    f.onPage(f.timers[0], restStartedAt: t0);
    final c = build(now: t0.add(const Duration(seconds: 10)))!;
    expect(c.state.phase, FreyaActivityPhase.resting);
    expect(c.state.restStart, t0);
    expect(c.state.restEnd, t0.add(const Duration(seconds: 90)));
    expect(c.staleDate, c.state.restEnd);
    expect(c.state.title, 'Descanso');
    expect(c.state.nextLine, startsWith('A seguir: '));
    expect(c.state.nextTitle, 'Bench press');
    expect(c.state.nextSetLine, 'Série 2 de 4 · 10 rep.');
  });

  test('C4 count-up rest → no end, stale +15 min', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(restA: null));
    f.onPage(f.timers[0], restStartedAt: t0);
    final c = build(now: t0.add(const Duration(seconds: 10)))!;
    expect(c.state.phase, FreyaActivityPhase.countUp);
    expect(c.state.restEnd, isNull);
    expect(c.staleDate, t0.add(const Duration(minutes: 15)));
    expect(c.state.staleText, 'Sem atualização há 15 min');
  });

  test('C5 count-up already past 15 min → stale from now', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(restA: null));
    f.onPage(f.timers[0], restStartedAt: t0);
    final now = t0.add(const Duration(minutes: 20));
    expect(build(now: now)!.staleDate, now.add(const Duration(minutes: 15)));
  });

  test('C5b count-up refresh due (planned − margin reached) → stale from now (review fix 1)', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(restA: null));
    f.onPage(f.timers[0], restStartedAt: t0);
    final due = t0.add(kCountUpStale - kStaleRefreshMargin);
    expect(build(now: due)!.staleDate, due.add(kCountUpStale));
    final before = due.subtract(const Duration(seconds: 1));
    expect(build(now: before)!.staleDate, t0.add(kCountUpStale));
  });

  test('C6 rest over while the app runs', () {
    f.onPage(f.timers[0], restStartedAt: t0);
    final now = t0.add(const Duration(seconds: 120));
    final c = build(now: now)!;
    expect(c.state.phase, FreyaActivityPhase.restOver);
    expect(c.state.title, 'Bench press');
    expect(c.state.setLine, 'Série 2 de 4 · 10 rep.');
    expect(c.state.restEnd, t0.add(const Duration(seconds: 90)));
    expect(c.staleDate, now.add(const Duration(minutes: 45)));
  });

  test('C7 working stale text 45 min', () {
    f.onPage(f.logs[0]);
    final c = build()!;
    expect(c.staleDate, t0.add(const Duration(minutes: 45)));
    expect(c.state.staleText, 'Sem atualização há 45 min');
  });

  test("C8 exercise overview → its slot's first log set", () {
    f.onPage(f.overviews[1]);
    final c = build()!;
    expect(c.state.phase, FreyaActivityPhase.working);
    expect(c.state.title, 'Side raises');
    expect(c.state.setLine, 'Série 1 de 3 · 12 rep.');
  });

  test('C9 start and session pages → general', () {
    for (final page in f.state.pages.where((p) => p.type != PageType.set)) {
      f.onIndex(page.pageIndex);
      final c = build()!;
      expect(c.state.phase, FreyaActivityPhase.general, reason: '${page.type}');
      expect(c.state.title, 'Treino em andamento');
      expect(c.state.setLine, c.state.progressText);
      expect(c.state.progressText, '0/7 séries');
    }
  });

  test('C10 last rest without a next set', () {
    f.markDone(7);
    f.onPage(f.timers.last, restStartedAt: t0);
    final c = build(now: t0.add(const Duration(seconds: 5)))!;
    expect(c.state.phase, isIn([FreyaActivityPhase.resting, FreyaActivityPhase.countUp]));
    expect(c.state.nextLine, isNull);
    expect(c.state.nextTitle, isNull);
    expect(c.state.nextDetail, isNull);
  });

  test('C11 non-rep unit → no reps on lock, unit only in detail', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(repUnitA: 3, reprA: '30 s'));
    f.onPage(f.logs[0]);
    final c = build()!;
    expect(c.state.setLine, 'Série 1 de 4');
    expect(c.state.detail, '30 s');
  });

  test('C12 till failure', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(repUnitA: REP_UNIT_TILL_FAILURE_ID));
    f.onPage(f.logs[0]);
    expect(build()!.state.setLine, endsWith('· até a falha'));
  });

  test('C13 rep range', () {
    f.dispose();
    f = LaFixture(routine: laRoutine(repsA: 8, maxRepsA: 10));
    f.onPage(f.logs[0]);
    expect(build()!.state.setLine, 'Série 1 de 4 · 8–10 rep.');
  });

  test('C14 progress counts done log pages', () {
    f.markDone(3);
    f.onPage(f.logs[3]);
    final c = build()!;
    expect(c.state.doneSets, 3);
    expect(c.state.totalSets, 7);
    expect(c.state.progressText, '3/7 séries');
  });

  test('C15 English locale', () {
    f.onPage(f.logs[1]);
    final c = build(locale: en)!;
    expect(c.state.setLine, 'Set 2 of 4 · 10 reps');
    expect(c.state.restLabel, 'Pause');
    expect(c.state.staleText, 'No update for 45 min');
    expect(c.state.progressText, '0/7 sets');
  });

  test('C16 size budget', () {
    f.onPage(f.timers[0], restStartedAt: t0);
    final typical = build(now: t0.add(const Duration(seconds: 1)))!;
    expect(typical.encodedBytes, lessThan(1024));

    final s = typical.state;
    final emoji = freyaCapBytes('😀👨‍👩‍👧‍👦"' * 40);
    expect(utf8.encode(emoji).length, lessThanOrEqualTo(kLaStringMaxBytes));
    final worst = FreyaActivityContent(
      attributes: FreyaActivityAttributes(
        routineId: 2147483647,
        dayId: 2147483647,
        iteration: 2147483647,
        sessionKey: 'r2147483647:d2147483647:i2147483647',
        deepLink: freyaUri(const FreyaGymTarget(2147483647, 2147483647, 2147483647)).toString(),
      ),
      state: FreyaActivityState(
        phase: FreyaActivityPhase.countUp,
        title: emoji,
        setLine: emoji,
        setNo: 2147483647,
        setCount: 2147483647,
        detail: emoji,
        nextTitle: emoji,
        nextSetLine: emoji,
        nextLine: emoji,
        nextDetail: emoji,
        restStart: s.restStart,
        restEnd: s.restEnd,
        workoutStart: s.workoutStart,
        doneSets: 2147483647,
        totalSets: 2147483647,
        progressText: emoji,
        restLabel: emoji,
        restOverText: emoji,
        staleText: emoji,
      ),
    );
    expect(worst.encodedBytes, lessThan(kLaMaxEncodedBytes));
  });

  test('C17 byte cap is grapheme-safe', () {
    final input = List.generate(70, (i) => i.isEven ? 'é' : 'á̂').join();
    final r = freyaCapBytes(input);
    expect(utf8.encode(r).length, lessThanOrEqualTo(160));
    expect(r, endsWith('…'));
    final kept = r.substring(0, r.length - 1).characters;
    expect(input.characters.take(kept.length).toString(), kept.toString());
    expect(freyaCapBytes('short'), 'short');
  });

  test('C17b ZWJ emoji are never split', () {
    const family = '👨‍👩‍👧‍👦';
    expect(utf8.encode(family).length, 25);
    final r = freyaCapBytes(family * 20);
    expect(r, '${family * 6}…');
    expect(utf8.encode(r).length, 153);
    expect(utf8.decode(utf8.encode(r)), r);
    expect(r.characters.toList()[5], family);
  });

  test('C17d the cap is measured after JSON escaping (review fix 9)', () {
    int jsonBytes(String s) => utf8.encode(jsonEncode(s)).length - 2;
    for (final input in ['"' * 120, r'\' * 120, 'Supino\n' * 40, '\u0001' * 60, 'a"b\\c\t' * 40]) {
      final r = freyaCapBytes(input);
      expect(jsonBytes(r), lessThanOrEqualTo(kLaStringMaxBytes), reason: input.substring(0, 8));
      expect(r, endsWith('…'));
    }
    expect(freyaCapBytes('"' * 80), '"' * 80, reason: '160 escaped bytes fit exactly');
  });

  test('C17c one cluster larger than the cap', () {
    final huge = 'a${'́' * 99}';
    expect(utf8.encode(huge).length, 199);
    expect(huge.characters.length, 1);
    expect(freyaCapBytes('$huge '), '…');
  });

  test('C18 hidden or uninitialised → null', () {
    f.onPage(f.logs[0]);
    expect(build(visible: false), isNull);
    expect(
      buildFreyaActivityContent(
        GymModeState(),
        visible: true,
        now: t0,
        i18n: i18nOf(ptBR),
        languageCode: 'pt',
      ),
      isNull,
    );
  });

  test('C19 sessionKey = r:d:i, stable across initData → restore → startWorkout', () {
    final a = build()!;
    final restoredUntil = t0.add(const Duration(hours: 3, minutes: 7, seconds: 13));
    f.notifier.state = f.state.copyWith(
      validUntil: restoredUntil,
      currentPage: 5,
      workoutStart: t0.subtract(const Duration(minutes: 20)),
      progress: {f.logs[0].key: const PageProgress(done: true)},
    );
    final b = build()!;
    f.notifier.startWorkout();
    final c = build()!;
    final r = f.state.routine.id;
    final d = f.state.dayId;
    for (final x in [a, b, c]) {
      expect(x.attributes.sessionKey, 'r$r:d$d:i1');
      expect(
        x.attributes.sessionKey,
        isNot(contains('${restoredUntil.millisecondsSinceEpoch ~/ 1000}')),
      );
    }
    expect(b.state.workoutStart, isNot(c.state.workoutStart));
  });

  test('C20 asFinished', () {
    f.markDone(7);
    f.onPage(f.logs.last);
    final last = build()!.state;
    final s = last.asFinished(
      languageCode: 'pt',
      i18n: i18nOf(ptBR),
      now: last.workoutStart.add(const Duration(minutes: 52, seconds: 30)),
    );
    expect(s.phase, FreyaActivityPhase.finished);
    expect(s.title, 'Treino concluído');
    expect(s.progressText, '7/7 séries · 52 min');
    expect(s.restStart, isNull);
    expect(s.restEnd, isNull);
    expect(s.detail, isNull);
    expect(s.nextDetail, isNull);
  });

  test('C21 deep link from the router', () {
    final c = build()!;
    final a = c.attributes;
    expect(
      a.deepLink,
      freyaUri(FreyaGymTarget(a.routineId, a.dayId, a.iteration)).toString(),
    );
    expect(a.deepLink, 'wger://freya/gym/${a.routineId}/${a.dayId}/${a.iteration}');
    expect(
      freyaTargetFromUri(Uri.parse(a.deepLink!)),
      FreyaGymTarget(a.routineId, a.dayId, a.iteration),
    );
  });

  group('C22 warm-ups (owner decision 2026-12-14, review fix 8)', () {
    List<String> setLines(Locale locale) => [
      for (final p in f.logs) freyaSetLine(p, f.state, i18nOf(locale), locale.languageCode),
    ];

    test("Mateus's shape: a warm-up, then 3 working sets", () {
      f.dispose();
      f = LaFixture(
        routine: laRoutineOf([
          makeSlotData(
            setConfigs: [
              laSet(exerciseA, warmUp: true, reps: 12),
              laSet(exerciseA),
              laSet(exerciseA),
              laSet(exerciseA),
            ],
          ),
        ]),
      );
      expect(setLines(ptBR), [
        'Aquecimento · 12 rep.',
        'Série 1 de 3 · 10 rep.',
        'Série 2 de 3 · 10 rep.',
        'Série 3 de 3 · 10 rep.',
      ]);
      expect(setLines(en).first, 'Warm-up · 12 reps');
      expect(setLines(en)[1], 'Set 1 of 3 · 10 reps');
      f.onPage(f.logs[0]);
      final warm = build()!.state;
      expect([warm.setLine, warm.setNo, warm.setCount], ['Aquecimento · 12 rep.', null, null]);
      f.onPage(f.logs[1]);
      final first = build()!.state;
      expect([first.setNo, first.setCount], [1, 3]);
      // the rest after the warm-up announces the first working set
      f.onPage(f.timers[0], restStartedAt: t0);
      final rest = build(now: t0.add(const Duration(seconds: 5)))!.state;
      expect(rest.nextLine, 'A seguir: Bench press · Série 1 de 3 · 10 rep.');
      expect([rest.setNo, rest.setCount], [1, 3]);
    });

    test('superset pair with a warm-up each', () {
      f.dispose();
      f = LaFixture(
        routine: laRoutineOf([
          makeSlotData(
            isSuperset: true,
            setConfigs: [
              laSet(exerciseA, warmUp: true),
              laSet(exerciseB, warmUp: true),
              for (var i = 0; i < 3; i++) ...[laSet(exerciseA), laSet(exerciseB, reps: 12)],
            ],
          ),
        ]),
      );
      expect(setLines(ptBR), [
        'Aquecimento · 10 rep.',
        'Aquecimento · 10 rep.',
        'Série 1 de 3 · 10 rep.',
        'Série 1 de 3 · 12 rep.',
        'Série 2 de 3 · 10 rep.',
        'Série 2 de 3 · 12 rep.',
        'Série 3 de 3 · 10 rep.',
        'Série 3 de 3 · 12 rep.',
      ]);
    });
  });

  group("the watch link's stored rest (80_watch): shown on any page while it runs", () {
    FreyaStoredRest stored(SlotPageEntry log, {int seconds = 90}) => FreyaStoredRest(
      setKey: log.key.replaceFirst('log:', ''),
      startedAt: t0,
      total: Duration(seconds: seconds),
    );

    test(
      'on the next set (timer pages off, or swiped past the countdown): resting, that set next',
      () {
        f.markDone(1);
        f.onPage(f.logs[1]);
        f.notifier.state = f.state.copyWith(freyaRest: stored(f.logs[0]));
        final c = build(now: t0.add(const Duration(seconds: 10)))!;
        expect(c.state.phase, FreyaActivityPhase.resting);
        expect(c.state.restStart, t0);
        expect(c.state.restEnd, t0.add(const Duration(seconds: 90)));
        expect(c.staleDate, c.state.restEnd);
        expect(c.state.nextSetLine, 'Série 2 de 4 · 10 rep.');
      },
    );

    test('on an exercise overview: the first set after it is next', () {
      f.onPage(f.overviews[1]);
      f.notifier.state = f.state.copyWith(freyaRest: stored(f.logs[0]));
      final c = build(now: t0.add(const Duration(seconds: 10)))!;
      expect(c.state.phase, FreyaActivityPhase.resting);
      expect(c.state.nextTitle, isNotNull);
    });

    test('once it is over, the page on screen again', () {
      f.markDone(1);
      f.onPage(f.logs[1]);
      f.notifier.state = f.state.copyWith(freyaRest: stored(f.logs[0]));
      final c = build(now: t0.add(const Duration(seconds: 91)))!;
      expect(c.state.phase, FreyaActivityPhase.working);
      expect(c.state.setLine, 'Série 2 de 4 · 10 rep.');
    });
  });

  test('strings are PT-BR for any pt locale and never machine-shaped', () {
    expect(laReps('pt', 10), '10 rep.');
    expect(laRepsRange('pt', 8, 10), '8–10 rep.');
    expect(laTillFailure('pt'), 'até a falha');
    expect(laWarmUp('pt'), 'Aquecimento');
    expect(laWarmUp('en'), 'Warm-up');
    expect(laProgress('pt', 7, 18), '7/18 séries');
    expect(laNoUpdate('pt', 45), 'Sem atualização há 45 min');
    expect(laReps('en', 10), '10 reps');
    // review fix 9: PT-BR decimal comma
    expect(laReps('pt', 7.5), '7,5 rep.');
    expect(laRepsRange('pt', 7.5, 10), '7,5–10 rep.');
    expect(laReps('en', 7.5), '7.5 reps');
    expect(laDuration('pt', 52), '52 min');
  });
}
