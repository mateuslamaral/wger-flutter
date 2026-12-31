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

// Freya (lamaral fork) — health runbooks/freya-progression-PLAN.md §5

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wger/core/network/auth_notifier.dart';
import 'package:wger/core/network/auth_state.dart';
import 'package:wger/core/network/base_provider.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/core/network/wger_base.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/features/routines/models/routine.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/routines_repository.dart';
import 'package:wger/lamaral/gym_ui/progression/link.dart';
import 'package:wger/lamaral/gym_ui/progression/progression.dart';
import 'package:wger/lamaral/gym_ui/progression/queue.dart';
import 'package:wger/lamaral/gym_ui/progression/rules.dart';

import '../../../../test_data/routines.dart';
import '../../../features/routines/helpers/routine_form_test_overrides.dart';
import '../../../features/routines/providers/routines_repository_test.mocks.dart';
import '../../../helpers/fake_auth_backend.dart';

typedef Json = Map<String, dynamic>;

/// One planned entry of the fake server (sample numbers).
Json entryJson({
  int id = 1,
  int slot = 1,
  int exercise = 4,
  String type = 'normal',
  num? weight = 40,
  num? reps = 12,
  num? maxReps,
  num? maxWeight,
  int sets = 3,
  int? rest,
  num? weightRounding = 2.5,
  num? repsRounding = 1,
  int? weightUnit = 1,
  int repUnit = 1,
  Object? config,
}) {
  List<Json> configs(int offset, num? value) => [
    if (value != null)
      {
        'id': id * 100 + offset,
        'slot_entry': id,
        'iteration': 1,
        'value': value.toStringAsFixed(2),
        'operation': 'r',
        'step': 'abs',
        'repeat': false,
        'requirements': null,
      },
  ];
  return {
    'id': id,
    'slot': slot,
    'exercise': exercise,
    'order': id,
    'comment': '',
    'type': type,
    'config': config,
    'repetition_unit': repUnit,
    'repetition_rounding': repsRounding?.toStringAsFixed(2),
    'repetitions_configs': configs(1, reps),
    'max_repetitions_configs': configs(2, maxReps),
    'weight_unit': weightUnit,
    'weight_rounding': weightRounding?.toStringAsFixed(2),
    'weight_configs': configs(3, weight),
    'max_weight_configs': configs(4, maxWeight),
    'set_nr_configs': configs(5, sets),
    'max_set_nr_configs': <Json>[],
    'rir_configs': <Json>[],
    'max_rir_configs': <Json>[],
    'rest_configs': configs(6, rest),
    'max_rest_configs': <Json>[],
  };
}

/// A wger server in memory: one routine (id 7) with one day, a slot per entry group.
class FakeWger {
  FakeWger(List<Json> entries) : entries = [...entries];

  List<Json> entries;
  bool offline = false;

  /// The gym days list each set on its own, as the real server does: a superset or a drop-set round by round.
  bool singleSets = false;
  Set<int> supersets = const {};

  /// The day begins with a slot without exercises.
  bool emptySlot = false;

  /// The load of a second iteration (week); null: the plan has only one.
  num? secondWeek;

  /// Server 2.7 doesn't send `text_repr_short` yet.
  bool shortText = false;

  /// Called before a PATCH is stored; may throw.
  void Function(String path, Json body)? beforeWrite;

  /// Called after a PATCH is stored, before the reply; may throw (a lost reply).
  void Function(String path)? afterWrite;

  /// Runs while a GET of the structure is being answered, after its content is fixed.
  Future<void> Function()? duringRead;
  int? readStatus;

  /// The next load's days are from before the last write, its structure is not.
  bool oldDays = false;
  Json? _oldDayData;

  /// "path body" of every PATCH that was stored.
  final writes = <(String, Json)>[];
  final requests = <String>[];

  Json entry(int id) => entries.firstWhere((e) => e['id'] == id);
  num weightOf(int id) => _value(id, 'weight_configs');
  num repsOf(int id) => _value(id, 'repetitions_configs');
  num _value(int id, String key) =>
      num.parse(((entry(id)[key] as List).single as Json)['value'] as String);
  void setValue(int id, String key, num value) =>
      ((entry(id)[key] as List).single as Json)['value'] = value.toStringAsFixed(2);
  Json? freya(int id) => (entry(id)['config'] as Json?)?['freya'] as Json?;
  List<Json> changes(int id) => (freya(id)!['changes'] as List).cast<Json>();

  http.Client get client => MockClient((r) async {
    requests.add('${r.method} ${r.url.path}');
    if (offline) {
      throw http.ClientException('offline');
    }
    final path = r.url.path.replaceFirst('/api/v2/', '').replaceFirst(RegExp(r'/$'), '');
    if (r.method == 'GET') {
      if (readStatus case final status?) {
        return http.Response('{}', status);
      }
      final body = jsonEncode(
        path.endsWith('structure')
            ? _structure()
            : [_days(path), if (secondWeek != null) _week2(path)],
      );
      if (path.endsWith('structure')) {
        await duringRead?.call();
      }
      return http.Response.bytes(utf8.encode(body), 200);
    }
    if (r.method != 'PATCH') {
      return http.Response('{}', 405);
    }
    final body = jsonDecode(r.body) as Json;
    beforeWrite?.call(path, body);
    if (oldDays) {
      _oldDayData ??= _dayData();
    }
    final [kind, id] = path.split('/');
    if (kind == 'slot-entry') {
      entry(int.parse(id)).addAll(body);
    } else {
      final key = '${kind.split('-').first}_configs';
      final row = entries
          .expand((e) => (e[key] as List).cast<Json>())
          .firstWhere((c) => c['id'] == int.parse(id));
      row['value'] = (body['value'] as num).toStringAsFixed(2);
    }
    writes.add((path, body));
    afterWrite?.call(path);
    return http.Response('{}', 200);
  });

  Json _days(String path) {
    final old = _oldDayData;
    if (old == null) {
      return _dayData(gym: singleSets && path.endsWith('gym'));
    }
    if (path.endsWith('gym')) {
      _oldDayData = null;
      oldDays = false;
    }
    return old;
  }

  Json _week2(String path) {
    final days = jsonDecode(jsonEncode(_dayData(gym: singleSets && path.endsWith('gym')))) as Json;
    for (final slot in (days['slots'] as List).cast<Json>()) {
      for (final set in (slot['sets'] as List).cast<Json>()) {
        set['weight'] = secondWeek!.toStringAsFixed(2);
      }
    }
    return {...days, 'iteration': 2, 'date': '2026-04-22'};
  }

  Json get _day => {
    'id': 1,
    'routine': 7,
    'order': 1,
    'name': 'Dia A',
    'description': '',
    'is_rest': false,
    'need_logs_to_advance': false,
    'type': 'custom',
    'config': null,
  };

  Json _structure() => {
    'id': 7,
    'name': 'Teste',
    'description': '',
    'created': '2026-01-01T10:00:00+01:00',
    'start': '2026-01-01',
    'end': '2026-12-31',
    'fit_in_week': true,
    'days': [
      {
        ..._day,
        'slots': [
          for (final s in {for (final e in entries) e['slot'] as int})
            {
              'id': s,
              'day': 1,
              'order': s,
              'comment': '',
              'config': null,
              'entries': [...entries.where((e) => e['slot'] == s)],
            },
        ],
      },
    ],
  };

  List<Json> _gymSets(int slot) {
    final own = [...entries.where((e) => e['slot'] == slot)];
    int sets(Json e) =>
        num.parse(((e['set_nr_configs'] as List).single as Json)['value'] as String).toInt();
    final rounds = supersets.contains(slot) || own.every((e) => e['type'] == 'dropset');
    return rounds
        ? [
            for (var n = 1; n <= 20; n++)
              for (final e in own)
                if (n <= sets(e)) _set(e),
          ]
        : [
            for (final e in own)
              for (var n = 1; n <= sets(e); n++) _set(e),
          ];
  }

  Json _dayData({bool gym = false}) => {
    'iteration': 1,
    'date': '2026-04-15',
    'label': null,
    'day': _day,
    'slots': [
      if (emptySlot) {'comment': '', 'is_superset': false, 'exercises': <int>[], 'sets': <Json>[]},
      for (final s in {for (final e in entries) e['slot'] as int})
        {
          'comment': '',
          'is_superset': supersets.contains(s),
          'exercises': [
            for (final e in entries)
              if (e['slot'] == s) e['exercise'],
          ],
          'sets': gym
              ? _gymSets(s)
              : [
                  for (final e in entries)
                    if (e['slot'] == s) _set(e),
                ],
        },
    ],
  };

  Json _set(Json e) {
    num? first(String key, String rounding) {
      final l = e[key] as List;
      return l.isEmpty
          ? null
          : freyaServerRound(
              num.parse((l.first as Json)['value'] as String), // later ones are for other weeks
              num.tryParse('${e[rounding]}'),
            );
    }

    final w = first('weight_configs', 'weight_rounding');
    final r = first('repetitions_configs', 'repetition_rounding');
    final short = [?r?.toString(), if (w != null) '$w kg'].join(' × ');
    return {
      'slot_entry_id': e['id'],
      'exercise': e['exercise'],
      'sets': 1,
      'max_sets': null,
      'weight': w?.toStringAsFixed(2),
      'max_weight': null,
      'weight_unit': e['weight_unit'],
      'weight_rounding': e['weight_rounding'],
      'repetitions': r?.toStringAsFixed(2),
      'max_repetitions': (e['max_repetitions_configs'] as List).isEmpty
          ? null
          : ((e['max_repetitions_configs'] as List).single as Json)['value'],
      'repetitions_unit': e['repetition_unit'],
      'repetitions_rounding': e['repetition_rounding'],
      'rir': null,
      'max_rir': null,
      'rpe': null,
      'rest': first('rest_configs', '')?.toString(),
      'max_rest': null,
      'type': e['type'],
      'text_repr': '3 Sets, $short @ 2 RiR 120s rest',
      if (shortText) 'text_repr_short': short,
      'comment': '',
    };
  }
}

class _Auth extends AuthNotifier {
  _Auth(this.initial);

  final AuthState initial;

  @override
  Future<AuthState> build() async => initial;

  void emit(AuthState s) => state = AsyncData(s);
}

class _Network extends NetworkStatus {
  _Network(this.initial);

  final bool initial;

  @override
  bool build() => initial;

  void emit(bool online) => state = online;
}

AuthState signedIn({int user = 1}) => AuthState(
  status: AuthStatus.loggedIn,
  serverUrl: testServerUrl,
  credential: JwtCredential(
    accessToken: makeJwt({'sub': '$user'}),
  ),
);

/// The app's real routine and progression code over [FakeWger]; a second one over the same preferences is a restart.
class ProgressionHarness {
  ProgressionHarness(
    this.server, {
    bool online = true,
    AuthState? auth,
    bool started = true,
    this.unreadable = false,
    this.exercises,
    this.extra = const [],
  }) : _auth = _Auth(auth ?? signedIn()),
       _network = _Network(online) {
    container = ProviderContainer.test(overrides: overrides);
    container.listen(networkStatusProvider, (_, _) {});
    if (started) {
      progression = container.read(freyaProgressionProvider);
    }
  }

  final FakeWger server;
  final bool unreadable;
  final MockExerciseRepository? exercises;
  final List<Override> extra;
  final _Auth _auth;
  final _Network _network;
  late final ProviderContainer container;
  late final FreyaProgression progression;

  late final _base = WgerBaseProvider(serverUrl: testServerUrl, client: server.client);

  List<Override> get overrides {
    final db = MockDriftPowersyncDatabase();
    return [
      authProvider.overrideWith(() => _auth),
      networkStatusProvider.overrideWith(() => _network),
      wgerBaseProvider.overrideWithValue(_base),
      routinesRepositoryProvider.overrideWithValue(_Repo(_base, db)),
      if (unreadable)
        freyaProgressionStoreProvider.overrideWithValue(_Unreadable(SharedPreferencesAsync())),
      ...extra,
      ...routineFormAmbientOverrides(
        exercise: exercises,
        repetitionUnits: testRepetitionUnits,
        weightUnits: testWeightUnits,
      ),
    ];
  }

  Future<Routine> load() async {
    final r = await container.read(routinesRiverpodProvider.notifier).fetchAndSetRoutineFull(7);
    await settle();
    return r;
  }

  Routine get routine => container.read(routinesRiverpodProvider).value!.findByIdOrNull(7)!;
  PlanEntry plan(int id) => PlanEntry.of(
    routine.days.single.slots.expand((s) => s.entries).firstWhere((e) => e.id == id),
    7,
  );

  /// The numbers gym mode would show for [id].
  (num?, num?) shown(int id) {
    final s = routine.dayDataGym.single.slots
        .expand((s) => s.setConfigs)
        .firstWhere((s) => s.slotEntryId == id);
    return (s.repetitions, s.weight);
  }

  String? words(int id) => routine.dayDataGym.single.slots
      .expand((s) => s.setConfigs)
      .firstWhere((s) => s.slotEntryId == id)
      .textRepr;

  void online(bool value) {
    server.offline = !value;
    _network.emit(value);
  }

  void emitAuth(AuthState s) => _auth.emit(s);

  /// Lets every waiting save and request finish.
  Future<void> settle() async {
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<ProgressionOffer?> offer(List<Log> sets) =>
      progression.offerFor(routine: routine, sets: sets);

  /// What the phone has saved for the account.
  Future<ProgressionData> stored() async => ProgressionStore(SharedPreferencesAsync()).read(_owner);
  Future<void> store(ProgressionData data) =>
      ProgressionStore(SharedPreferencesAsync()).write(_owner, data);
  String get _owner => container.read(freyaProgressionLinkProvider.notifier).owner!;

  /// Logs [sets], takes the offer and lets it be sent.
  Future<String> take(List<Log> sets, {String session = 's1'}) async {
    final o = await offer(sets);
    final id = await progression.accept(o!, sessionId: session);
    await settle();
    return id!;
  }
}

class _Unreadable extends ProgressionStore {
  _Unreadable(super._prefs);

  @override
  Future<ProgressionData> read(String owner) async => throw StateError('locked');
}

class _Repo extends RoutinesRepository {
  _Repo(super._baseProvider, super._db);

  @override
  Stream<List<Routine>> watchAllDrift() => Stream.value(const []);
}

Log set(
  num reps,
  num? weight, {
  int entry = 1,
  int exercise = 4,
  int unit = 1,
  int repUnit = 1,
  String session = 's1',
}) => makeLog(
  exerciseId: exercise,
  slotEntryId: entry,
  sessionId: session,
  routineId: 7,
  repetitions: reps,
  weight: weight,
  weightUnitId: unit,
  repetitionsUnitId: repUnit,
);

/// The structure JSON of [FakeWger]'s routine.
Json routineJson(List<Json> entries) => FakeWger(entries)._structure();
