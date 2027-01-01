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

// Sample data for the routine, week and exercise pages: a Tuesday (2026-12-29) in a three-workout routine. Invented.

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/language.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/exercises/models/alias.dart';
import 'package:wger/features/exercises/models/category.dart';
import 'package:wger/features/exercises/models/comment.dart';
import 'package:wger/features/exercises/models/equipment.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/models/image.dart';
import 'package:wger/features/exercises/models/muscle.dart';
import 'package:wger/features/exercises/models/translation.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/routines/models/day.dart';
import 'package:wger/features/routines/models/day_data.dart';
import 'package:wger/features/routines/models/repetition_unit.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/models/set_config_data.dart';
import 'package:wger/features/routines/models/slot_data.dart';
import 'package:wger/features/routines/models/weight_unit.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/screens/routine_edit_screen.dart';
import 'package:wger/features/routines/screens/routine_list_screen.dart';
import 'package:wger/features/routines/screens/routine_screen.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/reminders/reminders.dart';

import '../../../helpers/pump_app.dart';
import '../../reminders/helpers.dart' show StubRoutines;
import '../dashboard/dash_fixture.dart' as dash;
import '../dashboard/dash_fixture.dart' show dashDay, dashNow, dashOverrides, ptBr;

export '../dashboard/dash_fixture.dart' show dashDay, dashNow, dashToday, ptBr;

// In the order they come
final costas = dash.costas.copyWith(order: 1);
final peito = dash.peito.copyWith(order: 2);
final descanso = dash.descanso.copyWith(order: 3);
final pernas = dash.pernas.copyWith(order: 4);

const _pt = Language(id: 7, shortName: 'pt', fullName: 'Português');
const _en = Language(id: 2, shortName: 'en', fullName: 'English');

const _chest = Muscle(id: 4, name: 'Pectoralis major', nameEn: 'Chest', isFront: true);
const _shoulders = Muscle(id: 2, name: 'Anterior deltoid', nameEn: 'Shoulders', isFront: true);
const _triceps = Muscle(id: 5, name: 'Triceps brachii', nameEn: 'Triceps', isFront: false);

Exercise _exercise(
  int id,
  String pt,
  String en, {
  String equipment = 'Dumbbell',
  String? group,
  int images = 0,
  List<Comment> notes = const [],
  List<Alias> aliases = const [],
}) => Exercise(
  id: id,
  uuid: 'e$id',
  created: DateTime(2026),
  lastUpdate: DateTime(2026),
  category: const ExerciseCategory(id: 11, name: 'Chest'),
  equipment: [
    const Equipment(id: 8, name: 'Bench'),
    Equipment(id: 3, name: equipment),
  ],
  muscles: const [_chest],
  musclesSecondary: const [_shoulders, _triceps],
  variationGroup: group,
  images: [
    for (var i = 0; i < images; i++)
      ExerciseImage(
        id: id * 10 + i,
        uuid: 'i$id',
        exerciseId: id,
        image: 'exercise-images/$id/sample.png',
        isMain: true,
        isAiGenerated: false,
        width: null,
        height: null,
        style: ExerciseImageStyle.lineArt,
        created: DateTime(2026),
        lastUpdate: DateTime(2026),
        licenseId: 1,
        licenseTitle: '',
        licenseObjectUrl: '',
        licenseAuthor: '',
        licenseAuthorUrl: '',
        licenseDerivativeSourceUrl: '',
      ),
  ],
  translations: [
    Translation(
      name: pt,
      description:
          '<p>Deite no banco inclinado a 30 graus, com um halter em cada mão.</p>'
          '<ul><li>Desça até a altura do peito.</li><li>Empurre para cima sem travar os cotovelos.</li></ul>',
      language: _pt,
      notes: notes,
      aliases: aliases,
    ),
    Translation(
      name: en,
      description:
          '<p>Lie on a bench set to 30 degrees, a dumbbell in each hand.</p>'
          '<ul><li>Lower to chest height.</li><li>Push up without locking your elbows.</li></ul>',
      language: _en,
      notes: notes,
      aliases: aliases,
    ),
  ],
);

final incline = _exercise(
  101,
  'Supino inclinado com halteres',
  'Incline dumbbell press',
  group: 'supino',
  images: 1,
  notes: const [Comment(id: 1, translationId: 1, comment: 'Ombros para trás e para baixo.')],
  aliases: const [Alias(id: 1, translationId: 1, alias: 'Supino 30 graus')],
);
final bench = _exercise(
  102,
  'Supino reto com barra',
  'Bench press',
  equipment: 'Barbell',
  group: 'supino',
);
final fly = _exercise(103, 'Crucifixo', 'Dumbbell fly', images: 2);
final pushdown = _exercise(104, 'Tríceps na polia', 'Triceps pushdown');

const _kg = WeightUnit(id: 1, name: 'kg');
const _reps = RepetitionUnit(id: 1, name: 'Repetitions');

SetConfigData planned(
  Exercise exercise,
  int sets, {
  int reps = 8,
  int? maxReps = 10,
  num? weight = 20,
  num? rir = 2,
  int? rest = 120,
  String text = '',
}) => SetConfigData(
  exerciseId: exercise.id,
  exercise: exercise,
  slotEntryId: exercise.id,
  nrOfSets: sets,
  repetitions: reps,
  maxRepetitions: maxReps,
  repetitionsUnitId: 1,
  repetitionsUnit: _reps,
  weight: weight,
  weightUnitId: 1,
  weightUnit: _kg,
  rir: rir,
  restTime: rest,
  textRepr: text.isEmpty
      ? '$sets Sets, $reps${maxReps == null ? '' : '-$maxReps'} × $weight kg @ $rir RiR, ${rest}s'
      : text,
);

SlotData slotOf(List<SetConfigData> sets, {String comment = '', bool superset = false}) => SlotData(
  comment: comment,
  isSuperset: superset,
  exerciseIds: [for (final s in sets) s.exerciseId],
  setConfigs: sets,
);

List<SlotData> _peito() => [
  slotOf([planned(incline, 4, weight: 22.5)]),
  slotOf([planned(bench, 3, weight: 60), planned(bench, 1, reps: 6, maxReps: 8, weight: 65)]),
  slotOf(
    [
      planned(fly, 3, reps: 12, maxReps: null, weight: 12),
      planned(pushdown, 3, reps: 12, maxReps: 15, weight: 25),
    ],
    comment: 'Sem descanso entre os dois',
    superset: true,
  ),
];

/// Gym mode's list has every set on its own.
DayData _gym(DayData d) => DayData(
  iteration: d.iteration,
  date: d.date,
  label: d.label,
  day: d.day,
  slots: [
    for (final s in d.slots)
      slotOf([
        for (final c in s.setConfigs)
          for (var i = 0; i < (c.nrOfSets ?? 1); i++) c,
      ]),
  ],
);

Routine sampleRoutine({
  int id = 1,
  String name = 'Força 3x por semana',
  String description = 'Três treinos por semana, com um dia de descanso entre eles.',
  int from = -1,
  int to = 60,
  bool hydrated = true,
  List<DayData>? days,
}) {
  DayData data(int offset, Day day, List<SlotData> slots, {int iteration = 1}) =>
      DayData(iteration: iteration, date: dashDay(offset), label: '', day: day, slots: slots);
  final all =
      days ??
      [
        data(-1, costas, [
          slotOf([planned(pushdown, 4, weight: 30)]),
        ]),
        data(0, peito, _peito()),
        data(1, descanso, const []),
        data(2, pernas, [
          slotOf([planned(bench, 5, weight: 80)]),
        ]),
        // The week is fixed: nothing until Monday, then once more, a little heavier
        data(6, costas, [
          slotOf([planned(pushdown, 4, weight: 32.5)]),
        ], iteration: 2),
        data(7, peito, _peito(), iteration: 2),
        data(8, descanso, const [], iteration: 2),
        data(9, pernas, [
          slotOf([planned(bench, 5, weight: 82.5)]),
        ], iteration: 2),
      ];
  return Routine(
    id: id,
    name: name,
    description: description,
    start: dashDay(from),
    end: dashDay(to),
    created: dashDay(-30),
    days: hydrated ? [for (final d in all.where((d) => d.iteration == 1)) d.day!] : const [],
    dayData: hydrated ? all : const [],
    dayDataGym: hydrated ? [for (final d in all) _gym(d)] : const [],
    isHydrated: hydrated,
  );
}

List<Routine> sampleRoutines() => [
  sampleRoutine(),
  sampleRoutine(id: 2, name: 'Adaptação', from: -80, to: -2),
  sampleRoutine(id: 3, name: 'Hipertrofia, tronco e pernas', from: -170, to: -81),
];

/// Routines that remember what was asked of them.
class SampleRoutines extends StubRoutines {
  SampleRoutines(super._routines);

  final calls = <String>[];

  /// What loading a routine in full does.
  Object? failure;

  /// What it loads; also takes the failure away.
  set loaded(Routine routine) {
    failure = null;
    _loaded = routine;
  }

  Routine? _loaded;

  @override
  Future<Routine> fetchAndSetRoutineFull(int routineId) async {
    calls.add('fetch $routineId');
    if (failure case final e?) {
      throw e;
    }
    if (_loaded case final routine?) {
      set([routine]);
    }
    return state.value!.findByIdOrNull(routineId)!;
  }

  @override
  Future<void> deleteRoutine(int routineId) async {
    calls.add('delete $routineId');
    set([...?state.value?.routines.where((r) => r.id != routineId)]);
  }
}

/// Fails to load until [failing] is taken away and it is asked again.
class FailingRoutines extends SampleRoutines {
  FailingRoutines(super._routines);

  bool failing = true;

  @override
  Stream<RoutinesState> build() =>
      failing ? Stream.error(StateError('routines failed')) : super.build();
}

class StubExercises extends Exercises {
  @override
  Stream<ExerciseState> build() => Stream.value(ExerciseState([incline, bench, fly, pushdown]));
}

class Pages {
  Pages(List<Routine>? routines) : routines = SampleRoutines(routines ?? sampleRoutines());

  final SampleRoutines routines;
  final navigator = GlobalKey<NavigatorState>();
  final pushed = <({String? name, Object? arguments})>[];
  late final ProviderContainer container;
}

/// Stands for the week's page, which has no name of its own.
const weekRoute = '/week';

/// [route] with Freya's theme, reached from a page below it. The pages of this part open for real.
Future<Pages> pumpPage(
  WidgetTester tester,
  String route, {
  Object? arguments,
  List<Routine>? routines,
  RoutinesRiverpod Function()? notifier,
  Stream<List<WorkoutSession>>? sessions,
  bool online = true,
  NetworkStatus? network,
  bool synced = true,
  double textScale = 1,
  bool dark = true,
  double width = 393,
  double height = 852,
  Locale locale = ptBr,
  Key? boundary,
}) async {
  setTestViewSize(tester, Size(width, height));
  final p = Pages(routines);
  p.container = ProviderContainer.test(
    overrides: [
      ...dashOverrides(
        routines: notifier ?? () => p.routines,
        sessions: sessions,
        online: online,
        network: network,
        synced: synced,
      ),
      exercisesProvider.overrideWith(StubExercises.new),
    ],
  );
  final app =
      (testApp(null, container: p.container) as UncontrolledProviderScope).child as MaterialApp;
  final screens = <String, Widget>{
    FormScreen.routeName: const FormScreen(),
    RoutineListScreen.routeName: const RoutineListScreen(),
    RoutineScreen.routeName: const RoutineScreen(),
    RoutineEditScreen.routeName: const RoutineEditScreen(),
    ExerciseDetailScreen.routeName: const ExerciseDetailScreen(),
    weekRoute: const FreyaWeeklySummaryScreen(),
  };
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: p.container,
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: p.navigator,
          locale: locale,
          localizationsDelegates: app.localizationsDelegates,
          supportedLocales: app.supportedLocales,
          theme: freyaTheme(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: app.builder!(context, child),
          ),
          home: const Scaffold(body: Text('home')),
          onGenerateRoute: (settings) {
            p.pushed.add((name: settings.name, arguments: settings.arguments));
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) =>
                  screens[settings.name] ?? Scaffold(body: Text('route ${settings.name}')),
            );
          },
        ),
      ),
    ),
  );
  p.navigator.currentState!.pushNamed(route, arguments: arguments);
  await tester.pumpAndSettle();
  return p;
}

void testPage(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) => withClock(Clock.fixed(dashNow), () => body(tester)));
