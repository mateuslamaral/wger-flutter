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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §10.1

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wger/core/language.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/account/models/user_profile.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/models/translation.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/measurements/models/measurement_entry.dart';
import 'package:wger/features/measurements/providers/body_weight_provider.dart';
import 'package:wger/features/measurements/providers/measurement_repository.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/slot_entry.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/shared/training_days.dart';
import 'package:wger/lamaral/widget/snapshot.dart';
import 'package:wger/lamaral/widget/snapshot_builder.dart';
import 'package:wger/lamaral/widget/widget_channel.dart';
import 'package:wger/lamaral/widget/widget_sync.dart';

import '../../../test_data/body_weight.dart';
import '../../../test_data/exercises.dart' show testCategoryArms;
import '../reminders/helpers.dart';

export '../reminders/helpers.dart'
    show Settable, freshPrefs, initTz, jwtFor, loggedIn, loggedOut, routine, sessionsFrom;

const testPortuguese = Language(id: 7, shortName: 'pt', fullName: 'Português');
const testEnglishLang = Language(id: 2, shortName: 'en', fullName: 'English');

/// Monday 14 Dec 2026 (all fixtures are date-only UTC keys).
final mon14 = DateTime.utc(2026, 12, 14);

DateTime day(int y, int m, int d) => DateTime.utc(y, m, d);

DateTime plus(DateTime d, int n) => DateTime.utc(d.year, d.month, d.day + n);

/// An exercise with the given translations (null = absent).
Exercise ex(int id, {String? pt, String? en}) => Exercise(
  id: id,
  uuid: 'uuid-$id',
  category: testCategoryArms,
  translations: [
    if (en != null)
      Translation(id: id * 10 + 1, name: en, description: '', language: testEnglishLang),
    if (pt != null)
      Translation(id: id * 10 + 2, name: pt, description: '', language: testPortuguese),
  ],
);

SetConfigData cfg(int exerciseId, {SlotEntryType type = SlotEntryType.normal}) =>
    SetConfigData(exerciseId: exerciseId, slotEntryId: exerciseId, type: type);

/// One DayData: a training day [name] with the given slots, or rest / no day.
DayData dd(
  DateTime date, {
  String? name,
  bool rest = false,
  List<List<SetConfigData>> slots = const [],
  int dayId = 1,
}) => DayData(
  iteration: 1,
  date: DateTime(date.year, date.month, date.day),
  day: name == null ? null : Day(id: dayId, routineId: 1, name: name, isRest: rest),
  slots: [for (final s in slots) SlotData(setConfigs: s)],
);

/// A hydrated routine whose dayData covers [start, end]; [dayFor] returns the DayData of a date (default: train
/// "Treino A" with exercise 1).
Routine planned(
  int id,
  DateTime start,
  DateTime end, {
  DayData Function(DateTime d)? dayFor,
  bool hydrated = true,
  String? name,
  bool template = false,
}) {
  final data = <DayData>[];
  if (hydrated) {
    for (var d = start; !d.isAfter(end); d = plus(d, 1)) {
      data.add(
        dayFor?.call(d) ??
            dd(
              d,
              name: 'Treino A',
              slots: [
                [cfg(1)],
              ],
            ),
      );
    }
  }
  return Routine(
    id: id,
    name: name ?? 'Programa $id',
    start: start,
    end: end,
    isTemplate: template,
    created: DateTime.utc(2026),
    dayData: data,
    isHydrated: hydrated,
  );
}

/// Builder inputs with defaults (São Paulo, pt, owner tag "owner-x").
FreyaWidgetInputs inputs({
  required DateTime now,
  String zone = 'America/Sao_Paulo',
  String lang = 'pt',
  List<Routine> routines = const [],
  List<WorkoutSession> sessions = const [],
  Map<int, Exercise> exercises = const {},
  Set<int>? weekdays,
  DateTime? since,
  bool wantsWeight = false,
  FreyaWidgetWeight? weight,
  bool weightKnown = true,
  DateTime? fetchedAt,
  String owner = 'owner-x',
}) => FreyaWidgetInputs(
  now: now,
  zone: zone,
  languageCode: lang,
  routines: routines,
  sessions: sessions,
  exerciseById: (id) => exercises[id],
  ownerTag: owner,
  trainingWeekdays: weekdays,
  trainingDaysSince: since,
  wantsWeight: wantsWeight,
  latestWeight: weight,
  weightKnown: weightKnown,
  daysFetchedAt: fetchedAt,
);

WorkoutSession sessionAt(DateTime instant, {int routineId = 1}) =>
    WorkoutSession(routineId: routineId, datetimeStart: instant);

/// A minimal snapshot for merge tests.
FreyaWidgetSnapshot snap({
  String owner = 'owner-x',
  String zone = 'America/Sao_Paulo',
  FreyaRoutineStatus status = FreyaRoutineStatus.active,
  int? routineId = 12,
  String routineName = 'Hipertrofia',
  String start = '2026-12-01',
  String end = '2027-02-22',
  FreyaDaysState daysState = FreyaDaysState.hydrated,
  int? fetchedAt = 1765752118,
  List<FreyaWidgetDay>? days,
  String weekStart = '2026-12-14',
  FreyaWidgetWeight? weight,
}) => FreyaWidgetSnapshot(
  writtenAt: 1765752130,
  owner: owner,
  zone: zone,
  locale: 'pt',
  routineStatus: status,
  routine: routineId == null
      ? null
      : FreyaWidgetRoutine(id: routineId, name: routineName, start: start, end: end),
  daysState: daysState,
  daysFetchedAt: daysState == FreyaDaysState.hydrated ? fetchedAt : null,
  days:
      days ??
      (daysState == FreyaDaysState.hydrated
          ? [
              for (var i = 0; i < 14; i++)
                FreyaWidgetDay(
                  date: freyaYmd(plus(mon14, i)),
                  kind: FreyaDayKind.train,
                  dayId: 31,
                  name: 'Treino A',
                  exercises: const ['Supino reto'],
                ),
            ]
          : const []),
  week: FreyaWidgetWeek(
    start: weekStart,
    sessionDates: const [],
    targets: [
      FreyaWidgetWeekTarget(start: weekStart, m: 4),
      FreyaWidgetWeekTarget(
        start: freyaYmd(plus(DateTime.parse('${weekStart}T00:00:00Z'), 7)),
        m: 4,
      ),
    ],
  ),
  weight: weight,
);

// --- fakes ---------------------------------------------------------------------------------------------------------

/// Records calls in order: configurations, read, write, clear.
class FakeWidgetChannel implements FreyaWidgetChannel {
  FakeWidgetChannel({this.stored, FreyaWidgetConfigs? configs})
    : configs =
          configs ??
          const FreyaWidgetConfigsOk([
            FreyaPlacedWidget(kind: freyaWidgetKind, family: 'systemSmall', showWeight: false),
          ]);

  final calls = <String>[];
  final writes = <String>[];
  String? stored;
  FreyaWidgetConfigs configs;
  FreyaWriteResult writeResult = FreyaWriteResult.written;
  bool missingPlugin = false;

  int count(String call) => calls.where((c) => c == call).length;

  FreyaWidgetSnapshot? get last =>
      writes.isEmpty ? null : FreyaWidgetSnapshot.tryParse(writes.last);

  /// `read` answers PROTECTED_DATA_UNAVAILABLE (locked) while true.
  bool readLocked = false;

  /// When set, `write` waits for it after recording the call (an in-flight write, C4).
  Completer<void>? writeGate;

  @override
  Future<FreyaWriteResult> write(String json) async {
    calls.add('write');
    if (missingPlugin) {
      return FreyaWriteResult.unavailable;
    }
    final gate = writeGate;
    if (gate != null) {
      await gate.future;
    }
    writes.add(json);
    if (writeResult == FreyaWriteResult.written) {
      stored = json;
    }
    return writeResult;
  }

  @override
  Future<FreyaReadResult> read() async {
    calls.add('read');
    if (readLocked) {
      return (definite: false, text: null);
    }
    return (definite: true, text: missingPlugin ? null : stored);
  }

  @override
  Future<void> clear() async {
    calls.add('clear');
    if (missingPlugin) {
      throw MissingPluginException('no widget plugin');
    }
    stored = null;
  }

  @override
  Future<FreyaWidgetConfigs> configurations() async {
    calls.add('configurations');
    return missingPlugin ? const FreyaWidgetConfigsFailed(missingPlugin: true) : configs;
  }
}

/// Auth with a settable AsyncValue (loading / error / data).
class TestAuth extends AuthNotifier {
  TestAuth(this._initial);

  final AuthState _initial;

  @override
  Future<AuthState> build() async => _initial;

  void setState(AsyncValue<AuthState> v) => state = v;

  void setAuth(AuthState s) => state = AsyncData(s);
}

/// Routines whose full fetch is recorded and can fail; success marks the routine hydrated with [hydrateWith].
class HydratableRoutines extends RoutinesRiverpod {
  HydratableRoutines(this.routines, {this.hydrateWith});

  List<Routine> routines;
  final Routine Function(Routine r)? hydrateWith;
  final fetched = <int>[];
  Object? failWith;

  @override
  Stream<RoutinesState> build() => Stream.value(RoutinesState(routines: routines));

  void set(List<Routine> r) {
    routines = r;
    state = AsyncData(RoutinesState(routines: r));
  }

  @override
  Future<Routine> fetchAndSetRoutineFull(int routineId) async {
    fetched.add(routineId);
    if (failWith != null) {
      throw failWith!;
    }
    final i = routines.indexWhere((r) => r.id == routineId);
    final r = routines[i];
    final h = hydrateWith?.call(r) ?? planned(r.id!, r.start, r.end, name: r.name);
    set([...routines]..[i] = h);
    return h;
  }
}

class StubExercises extends Exercises {
  StubExercises(this._exercises);

  final List<Exercise> _exercises;

  @override
  Stream<ExerciseState> build() => Stream.value(ExerciseState(_exercises));
}

class StubProfile extends UserProfileNotifier {
  StubProfile(this._p);

  final UserProfile? _p;

  @override
  Stream<UserProfile?> build() => Stream.value(_p);
}

/// Only watchEntries is used by the widget; anything else fails loudly.
class FakeMeasurements implements MeasurementRepository {
  FakeMeasurements(this.entries);

  final StreamController<List<MeasurementEntry>> entries;
  int watches = 0;

  @override
  Stream<List<MeasurementEntry>> watchEntries(String categoryId, {required int limit}) {
    watches++;
    return entries.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('FakeMeasurements: ${invocation.memberName}');
}

/// One sync in a container, in fake time.
class WidgetHarness {
  WidgetHarness(
    this.async, {
    AuthState? auth,
    List<Routine>? routines,
    List<WorkoutSession> sessions = const [],
    bool online = true,
    String? ownerZone = 'America/Sao_Paulo',
    String? deviceZone = 'America/Sao_Paulo',
    FakeWidgetChannel? channel,
    Set<int>? weekdays,
    bool platformSupported = true,
    Routine Function(Routine r)? hydrateWith,
    Object? hydrateFails,
    bool start = true,
  }) : channel = channel ?? FakeWidgetChannel(),
       routinesStub = HydratableRoutines(
         routines ?? [planned(12, day(2026, 12, 1), day(2027, 2, 22))],
         hydrateWith: hydrateWith,
       )..failWith = hydrateFails,
       authStub = TestAuth(auth ?? loggedIn()) {
    c = ProviderContainer.test(
      overrides: [
        authProvider.overrideWith(() => authStub),
        routinesRiverpodProvider.overrideWith(() => routinesStub),
        sessionsFrom(Stream.value(sessions)),
        exercisesProvider.overrideWith(
          () => StubExercises([ex(1, pt: 'Supino reto', en: 'Bench press')]),
        ),
        userProfileProvider.overrideWith(
          () => StubProfile(UserProfile(id: 1, weightUnitStr: 'kg')),
        ),
        ownerTimeZoneProvider.overrideWith((ref) => ref.watch(zoneProvider)),
        zoneProvider.overrideWith(() => Settable<String?>(ownerZone)),
        networkStatusProvider.overrideWithValue(online),
        bodyWeightCategoryOnlyProvider.overrideWith((ref) {
          categoryReads++;
          return Stream.value(getBodyWeightCategory());
        }),
        measurementRepositoryProvider.overrideWithValue(measurements),
        freyaWidgetSyncProvider.overrideWith((ref) {
          final s = FreyaWidgetSync(
            ref,
            channel: this.channel,
            deviceZone: () async => deviceZone,
            platformSupported: platformSupported,
            listenLifecycle: false,
          );
          ref.onDispose(s.dispose);
          s.start();
          return s;
        }),
      ],
    );
    if (weekdays != null) {
      c.read(freyaTrainingWeekdaysProvider.notifier).set(weekdays);
    }
    if (start) {
      c.listen(freyaWidgetSyncProvider, (_, _) {});
    }
    settle();
  }

  final FakeAsync async;
  final FakeWidgetChannel channel;
  final HydratableRoutines routinesStub;
  final TestAuth authStub;
  final weights = StreamController<List<MeasurementEntry>>.broadcast();
  late final FakeMeasurements measurements = FakeMeasurements(weights);
  int categoryReads = 0;
  late final ProviderContainer c;

  FreyaWidgetSync get sync => c.read(freyaWidgetSyncProvider);

  void settle([Duration d = Duration.zero]) {
    async.elapse(d);
    async.flushMicrotasks();
  }

  /// Past the 2 s debounce.
  void debounce() => settle(const Duration(seconds: 3));

  void dispose() => c.dispose();
}

/// The owner zone, settable (S14).
final zoneProvider = NotifierProvider<Settable<String?>, String?>(() => Settable<String?>(null));
