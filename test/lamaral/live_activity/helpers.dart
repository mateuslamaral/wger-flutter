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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-live-activity-PLAN.md §12

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/page_progress.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/surfaces.dart';

import '../../../test_data/routines.dart';

const ptBR = Locale('pt', 'BR');
const en = Locale('en');

AppLocalizations i18nOf(Locale l) => lookupAppLocalizations(l);

/// Exercise A = the fixture's bench press, B = its side raises.
Exercise get exerciseA => getTestRoutine().dayDataGym.first.slots.first.setConfigs.first.exercise;

Exercise get exerciseB => getTestRoutine().dayDataGym.first.slots[1].setConfigs.first.exercise;

/// Gym day: A = 4 sets of [repsA] reps at [weightA] (rest [restA] s), B = 3 sets of 12 reps (no rest time).
/// textReprShort carries the weight in the server's form ([reprA]), like the real API.
Routine laRoutine({
  num weightA = 60,
  String? reprA,
  num? repsA = 10,
  num? maxRepsA,
  int repUnitA = REP_UNIT_REPETITIONS_ID,
  num? restA = 90,
  String? nameA,
}) {
  final base = getTestRoutine();
  final first = base.dayDataGym.first;
  SetConfigData a() =>
      makeSetConfig(
        exercise: exerciseA,
        repetitions: repsA,
        weight: weightA,
        restTime: restA,
        textRepr: '4 sets ${reprA ?? '10 × $weightA kg'}',
      ).copyWith(
        textReprShort: reprA ?? '10 × $weightA kg',
        maxRepetitions: maxRepsA,
        repetitionsUnitId: repUnitA,
      );
  SetConfigData b() => makeSetConfig(
    exercise: exerciseB,
    slotEntryId: 3,
    repetitions: 12,
    weight: 10,
    textRepr: '12 × 10 kg',
  ).copyWith(textReprShort: '12 × 10 kg');
  return base.copyWith(
    dayDataGym: [
      DayData(
        iteration: first.iteration,
        date: first.date,
        day: first.day,
        slots: [
          makeSlotData(setConfigs: List.generate(4, (_) => a())),
          makeSlotData(setConfigs: List.generate(3, (_) => b())),
        ],
      ),
      ...base.dayDataGym.skip(1),
    ],
  );
}

/// A gym day of the given slots (each a list of set configs, in order); see [laSet].
Routine laRoutineOf(List<SlotData> slots) {
  final base = getTestRoutine();
  final first = base.dayDataGym.first;
  return base.copyWith(
    dayDataGym: [
      DayData(iteration: first.iteration, date: first.date, day: first.day, slots: slots),
      ...base.dayDataGym.skip(1),
    ],
  );
}

/// One set of [exercise] (10 reps, 60 kg, 90 s rest), a warm-up when [warmUp].
SetConfigData laSet(Exercise exercise, {bool warmUp = false, num reps = 10}) => makeSetConfig(
  exercise: exercise,
  type: warmUp ? SlotEntryType.warmup : SlotEntryType.normal,
  repetitions: reps,
  weight: 60,
  restTime: 90,
  textRepr: '$reps × 60 kg',
).copyWith(textReprShort: '$reps × 60 kg', repetitionsUnitId: REP_UNIT_REPETITIONS_ID);

/// A gym state built through the real notifier (initData → calculatePages).
class LaFixture {
  LaFixture({Routine? routine}) {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    container = ProviderContainer.test();
    notifier = container.read(gymStateProvider.notifier);
    final r = routine ?? laRoutine();
    notifier.initData(r, r.days.first.id!, 1);
  }

  late final ProviderContainer container;
  late final GymStateNotifier notifier;

  GymModeState get state => notifier.state;

  List<SlotPageEntry> get slotPages => state.pages.expand((p) => p.slotPages).toList();

  List<SlotPageEntry> get logs => slotPages.where((p) => p.type == SlotPageType.log).toList();

  List<SlotPageEntry> get timers => slotPages.where((p) => p.type == SlotPageType.timer).toList();

  List<SlotPageEntry> get overviews =>
      slotPages.where((p) => p.type == SlotPageType.exerciseOverview).toList();

  /// Current page = [page]; on a timer page the rest started at [restStartedAt].
  void onPage(SlotPageEntry page, {DateTime? restStartedAt}) {
    notifier.state = state.copyWith(
      currentPage: page.pageIndex,
      progress: {
        ...state.progress,
        if (restStartedAt != null) page.key: PageProgress(timerStartedAt: restStartedAt),
      },
    );
  }

  void onIndex(int pageIndex) => notifier.state = state.copyWith(currentPage: pageIndex);

  /// The first [n] log pages are done.
  void markDone(int n) {
    notifier.state = state.copyWith(
      progress: {
        ...state.progress,
        for (final p in logs.take(n)) p.key: state.progressOf(p.key).copyWith(done: true),
      },
    );
  }

  FreyaGymSnapshot snap({
    bool visible = true,
    bool inForeground = true,
    bool resumed = true,
    Locale locale = ptBR,
    GymModeState? state,
  }) => FreyaGymSnapshot(
    state: state ?? this.state,
    visible: visible,
    inForeground: inForeground,
    resumed: resumed,
    i18n: i18nOf(locale),
    locale: locale,
  );

  /// What the controller sees before any gym mode (cleanUpWhenIdle's refresh).
  static GymModeState emptyState() => GymModeState();

  void dispose() => container.dispose();
}

/// clock.now() in epoch seconds (the fake host's time).
double clockNowSeconds() => clock.now().millisecondsSinceEpoch / 1000;
