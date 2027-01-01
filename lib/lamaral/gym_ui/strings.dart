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

import 'package:flutter/widgets.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/strings.dart';

/// Every text of Freya's screens, in Portuguese and English: what is on screen, and what VoiceOver says for an icon or
/// a number. Texts wger has a translation for come from there. No screen has a text of its own (strings_test.dart).
class FreyaTexts {
  const FreyaTexts(this.pt);

  FreyaTexts.of(BuildContext context) : this(freyaIsPt(Localizations.maybeLocaleOf(context)));

  final bool pt;

  String _t(String pt, String en) => this.pt ? pt : en;

  // --- the same in both languages ----------------------------------------------------------------------------------

  static const rir = 'RiR';
  static const repsShort = 'Reps';
  static const kg = 'kg';
  static const lb = 'lb';
  static const grams = 'g';
  static const kcalUnit = 'kcal';
  static const proteinShort = 'P';
  static const carbsShort = 'C';
  static const ok = 'OK';
  static const halfMore = '+½';
  static const extraMark = 'Extra';

  /// "8 reps", "1 rep".
  static String reps(num n, String shown) => '$shown\u00A0${n == 1 ? 'rep' : 'reps'}';

  /// "7 d".
  static String shortDays(int n) => '$n\u00A0d';
  static String minutes(int n) => minutesOf('$n');
  static String minutesOf(String shown) => '$shown\u00A0min';
  static String hoursMinutes(int h, int m) => '${h}h\u00A0${m}min';
  static String seconds(int n) => '$n\u00A0s';
  static String kcal(String shown) => '$shown\u00A0kcal';

  // --- words used on several pages ---------------------------------------------------------------------------------

  String get tryAgain => _t('Tentar de novo', 'Try again');
  String get notLoaded => _t('Não carregou', "Didn't load");
  String get undo => _t('Desfazer', 'Undo');
  String get settings => _t('Ajustes', 'Settings');
  String get menu => _t('Menu do treino', 'Workout menu');
  String get close => _t('Fechar', 'Close');
  String get previous => _t('Anterior', 'Previous');
  String get next => _t('Próximo', 'Next');
  String get start => _t('Começar', 'Start');
  String get startWorkout => _t('Começar treino', 'Start workout');
  String get resume => _t('Continuar', 'Continue');
  String get workout => _t('Treino', 'Workout');
  String get notUpdatedTryAgain => _t('Não mudou. Tente de novo.', "Didn't change. Try again.");
  String get today => _t('hoje', 'today');
  String get tomorrow => _t('amanhã', 'tomorrow');

  /// Which card: its sign has no name.
  String notLoadedNamed(String title) => _t('$title, não carregou', "$title, didn't load");
  String loading(String title) => _t('$title, carregando', '$title, loading');

  String sets(int n) => _t('$n ${n == 1 ? 'série' : 'séries'}', '$n ${n == 1 ? 'set' : 'sets'}');

  /// [shown]: "4" or "4–5".
  String setsShown(String shown) => shown == '1' ? sets(1) : _t('$shown séries', '$shown sets');
  String setsDone(int done, int total) => _t(
    '$done de $total ${total == 1 ? 'série feita' : 'séries feitas'}',
    '$done of $total ${total == 1 ? 'set' : 'sets'} done',
  );
  String setsLogged(int n) => _t(
    '$n ${n == 1 ? 'série registrada' : 'séries registradas'}',
    '$n ${n == 1 ? 'set' : 'sets'} logged',
  );
  String setOf(int n, int total) => _t('Série $n de $total', 'Set $n of $total');
  String workouts(int n) =>
      _t('$n ${n == 1 ? 'treino' : 'treinos'}', '$n ${n == 1 ? 'workout' : 'workouts'}');

  // --- time --------------------------------------------------------------------------------------------------------

  /// Date patterns: "Ter, 29 dez" / "Tue, Dec 29".
  String get dayPattern => _t('EEE, d MMM', 'EEE, MMM d');
  String get shortDatePattern => _t('d MMM', 'MMM d');
  String get shortDateYearPattern => _t('d MMM y', 'MMM d, y');
  String get spokenDatePattern => _t("d 'de' MMMM", 'MMMM d');
  String get spokenDateYearPattern => _t("d 'de' MMMM 'de' y", 'MMMM d, y');
  String get spokenDayPattern => _t("EEEE, d 'de' MMMM", 'EEEE, MMMM d');
  String get spokenDayYearPattern => _t("EEEE, d 'de' MMMM 'de' y", 'EEEE, MMMM d, y');
  String get dayYearPattern => _t('EEE, d MMM y', 'EEE, MMM d, y');

  String get yesterday => _t('ontem', 'yesterday');
  String daysAgo(int n) => _t('há $n dias', '$n days ago');
  String onDate(String date) => _t('em $date', 'on $date');
  String inDays(int n) =>
      _t('em $n ${n == 1 ? 'dia' : 'dias'}', 'in $n ${n == 1 ? 'day' : 'days'}');
  String noChangeInDays(int n) => _t('sem mudança ${inDays(n)}', 'no change ${inDays(n)}');

  String spokenMinutes(int n) =>
      _t('$n ${n == 1 ? 'minuto' : 'minutos'}', '$n ${n == 1 ? 'minute' : 'minutes'}');
  String spokenHours(int n) =>
      _t('$n ${n == 1 ? 'hora' : 'horas'}', '$n ${n == 1 ? 'hour' : 'hours'}');

  /// "1 hora e 5 minutos".
  String spokenDuration(Duration d) {
    final h = d.inHours, m = d.inMinutes.remainder(60);
    return h == 0
        ? spokenMinutes(m)
        : m == 0
        ? spokenHours(h)
        : _t(
            '${spokenHours(h)} e ${spokenMinutes(m)}',
            '${spokenHours(h)} and ${spokenMinutes(m)}',
          );
  }

  String lastTime(String duration) => _t('última vez $duration', 'last time $duration');
  String elapsed(int minutes) =>
      _t('Treino, ${spokenMinutes(minutes)}', 'Workout, ${spokenMinutes(minutes)}');

  // --- weight and reps (the update button) -------------------------------------------------------------------------

  /// What the button does: "Atualizar carga".
  String update({required bool reps, required bool weight}) => reps && weight
      ? _t('Atualizar', 'Update')
      : reps
      ? _t('Atualizar reps', 'Update reps')
      : _t('Atualizar carga', 'Update load');

  /// "Agora é 8 × 60 kg."
  String updateNow(String goal) => _t('Agora é $goal.', 'Now $goal.');
  String get updateReach => _t(
    'Vale para as próximas séries e treinos.',
    'For the next sets and workouts.',
  );
  String updateMinimum(String reps) => _t('Mínimo: $reps.', 'Minimum: $reps.');
  String updateWithReps(String reps) => _t('Com $reps.', 'With $reps.');
  String get updateLowest => _t('Menor série de hoje.', "Today's lowest set.");
  String updateSteps(String step, String withUnit) =>
      _t('De $step em $withUnit.', 'In steps of $withUnit.');
  String dropLoad(int n) => _t('$nª carga', '${_ordinal(n)} load');
  String get planChanged => _t('Plano atualizado', 'Plan updated');
  String get sendsLater => _t('Envia quando houver internet', 'Sends when online');

  String get undone => _t('Desfeito', 'Undone');
  String get notUndoneInRoutine =>
      _t('Não desfez. Mude na rotina.', 'Not undone. Change it in the routine.');
  String get notUndone => _t('Não desfez', 'Not undone');
  String notUpdated({required bool reps, required bool weight}) => reps && weight
      ? _t('Não atualizado', 'Not updated')
      : reps
      ? _t('Reps não atualizadas', 'Reps not updated')
      : _t('Carga não atualizada', 'Load not updated');
  String changedElsewhere({required bool reps, required bool weight}) => reps && weight
      ? _t('Mudou em outro lugar', 'Changed elsewhere')
      : reps
      ? _t('As reps mudaram em outro lugar', 'Reps changed elsewhere')
      : _t('A carga mudou em outro lugar', 'Load changed elsewhere');
  String get routineChanged => _t('A rotina mudou.', 'Routine changed.');
  String get resend => _t('Reenviar', 'Retry');
  String get failedAgain => _t('Não deu de novo.', 'Failed again.');
  String keep(String value) => _t('Manter $value', 'Keep $value');
  String use(String value) => _t('Usar $value', 'Use $value');

  /// The sign-out warning; null: it couldn't be counted.
  String unsentChanges(int? n) => switch (n) {
    null => _t(
      'Não deu para verificar as mudanças de carga e reps guardadas neste aparelho. '
          'As que ainda não foram enviadas serão apagadas.',
      "Couldn't check the weight and reps changes kept on this phone. "
          "The ones that weren't sent will be deleted.",
    ),
    1 => _t(
      '1 mudança de carga ou reps não foi enviada e será apagada.',
      "1 weight or reps change wasn't sent and will be deleted.",
    ),
    _ => _t(
      '$n mudanças de carga ou reps não foram enviadas e serão apagadas.',
      "$n weight or reps changes weren't sent and will be deleted.",
    ),
  };
  String get cancel => _t('Cancelar', 'Cancel');
  String get signOutAnyway => _t('Sair mesmo assim', 'Sign out anyway');

  // --- the set page ------------------------------------------------------------------------------------------------

  String get saveSet => _t('Registrar série', 'Save set');
  String get correctSet => _t('Corrigir', 'Edit');
  String get addSet => _t('Série', 'Set');
  String get addSetSpoken => _t('Adicionar série', 'Add set');
  String get plan => _t('Plano', 'Plan');
  String plannedSet(String set) => _t('Plano: $set', 'Plan: $set');
  String get plates => _t('Anilhas', 'Plates');
  String get lastTimeTitle => _t('Última vez', 'Last time');
  String get lastSet => _t('Última série', 'Last set');
  String get repetitions => _t('repetições', 'repetitions');
  String get kilos => _t('quilos', 'kilos');
  String get pounds => _t('libras', 'pounds');
  String get rirSpoken => _t('Repetições em reserva', 'Reps in reserve');
  String get halfMoreSpoken => _t('Mais meia repetição em reserva', 'Half a rep more in reserve');
  String rirOf(int n) => n >= 4
      ? _t('4 ou mais repetições em reserva', '4 or more reps in reserve')
      : _t(
          '$n ${n == 1 ? 'repetição' : 'repetições'} em reserva',
          '$n ${n == 1 ? 'rep' : 'reps'} in reserve',
        );
  String tapToType(String label, String value, String unit) =>
      _t('$label: $value $unit. Toque para digitar', '$label: $value $unit. Tap to type');
  String lower(String label) => _t('Diminuir $label', 'Lower $label');
  String raise(String label) => _t('Aumentar $label', 'Raise $label');
  String keypadError(String max) => _t(
    'Use um número de 0 a $max (até 2 casas decimais).',
    'Use a number from 0 to $max (up to 2 decimals).',
  );

  // --- the rest page -----------------------------------------------------------------------------------------------

  String get rest => _t('Descanso', 'Rest');
  String get restOver => _t('Descanso terminado', 'Rest over');
  String restLeft(String time) => _t('Descanso, faltam $time', 'Rest, $time left');
  String restElapsed(String time) => _t('Descanso, $time', 'Rest, $time');
  String restOf(String time) => _t('descanso $time', 'rest $time');
  String get startSet => _t('Começar série', 'Start set');
  String get skipRest => _t('Pular descanso', 'Skip rest');
  String moreSeconds(int n) => _t('Mais $n segundos', '$n more seconds');
  String upNext(String what) => _t('A seguir: $what', 'Next: $what');

  // --- the start page and its settings -----------------------------------------------------------------------------

  String get defaultRest => _t('Descanso padrão (s)', 'Default rest (s)');
  String get reset => _t('Restaurar o padrão', 'Reset to default');

  // --- the workout menu --------------------------------------------------------------------------------------------

  String get exercise => _t('Exercício', 'Exercise');
  String get addExercise =>
      _t('Adicionar exercício, só neste treino', 'Add exercise, only in this workout');
  String get swapExercise =>
      _t('Trocar exercício, só neste treino', 'Swap exercise, only in this workout');
  String get finish => _t('Terminar', 'Finish');
  String goTo(String exercise) => _t('Ir para $exercise', 'Go to $exercise');
  String get progress => _t(
    'Progresso do treino. Abrir a lista de exercícios',
    'Workout progress. Open the list of exercises',
  );

  // --- the end page ------------------------------------------------------------------------------------------------

  String get workoutDone => _t('Treino concluído', 'Workout done');
  String backToWorkout(int setsLeft) => _t(
    'Voltar ao treino, ${setsLeft == 1 ? 'falta' : 'faltam'} ${sets(setsLeft)}',
    'Back to the workout, ${sets(setsLeft)} left',
  );
  String get noEndTime => _t('sem horário de término', 'no end time');
  String records(int n) => n == 1
      ? _t('Recorde pessoal', 'Personal record')
      : _t('$n recordes pessoais', '$n personal records');
  String get bad => _t('Ruim', 'Bad');
  String get neutral => _t('Neutro', 'Neutral');
  String get good => _t('Bom', 'Good');
  String timeAndComment(String times) =>
      _t('Horário e comentário, $times', 'Time and comment, $times');
  String get timeStart => _t('Início', 'Start');
  String get timeEnd => _t('Fim', 'End');
  String get comment => _t('Comentário', 'Comment');
  String heaviest(String load) => _t('máx. $load', 'max $load');
  String heaviestSpoken(String load) => _t('Maior carga: $load', 'Heaviest set: $load');
  String get saveWorkout => _t('Salvar treino', 'Save workout');
  String get workoutSaved => _t('Treino salvo', 'Workout saved');
  String get dontSave => _t('Sem salvar', "Don't save");
  String get dontSaveSpoken => _t('Terminar sem salvar', 'End without saving');
  String get notSaved => _t('Não salvou. Tente de novo.', 'Not saved. Try again.');
  String get endBeforeStart => _t('Fim antes do início', 'End is before start');
  String tooLong(int hours) =>
      _t('Mais de $hours h. Confira os horários', 'Over $hours h. Check the times');
  String get commentTooLong => _t('Comentário longo demais', 'Comment too long');

  // --- the Dashboard -----------------------------------------------------------------------------------------------

  String get dashboard => _t('Hoje', 'Today');
  String get arrange => _t('Organizar', 'Arrange');
  String get todaysWorkout => _t('Treino de hoje', "Today's workout");
  String get anotherWorkout => _t('Outro treino', 'Another workout');
  String get chooseWorkout => _t('Escolher treino', 'Choose a workout');
  String get noOtherWorkout => _t('Nenhum outro treino', 'No other workout');
  String get noRoutine => _t('Sem rotina', 'No routine');
  String get routine => _t('Rotina', 'Routine');
  String get viewRoutine => _t('Ver rotina', 'View routine');
  String get notDownloaded => _t('Treino não baixado', 'Workout not downloaded');
  String openWorkout(String name) => _t('Treino aberto: $name', 'Open workout: $name');
  String since(String time) => _t('desde $time', 'since $time');
  String get open => _t('Abrir', 'Open');
  String doneToday(String name) => _t('Treino de hoje feito: $name', "Today's workout done: $name");
  String nextWorkout(String what) => _t('Próximo: $what', 'Next: $what');
  String get restDay => _t('Descanso', 'Rest day');
  String get noWorkout => _t('Sem treino', 'No workout');
  String startNamed(String name) => _t('Começar $name', 'Start $name');

  String get week => _t('Semana', 'Week');
  String thisWeek(int n) => _t('${workouts(n)} nesta semana', '${workouts(n)} this week');
  String ofThisWeek(int done, int n) =>
      _t('$done de ${workouts(n)} nesta semana', '$done of ${workouts(n)} this week');
  String get trainingDays => _t('Dias de treino', 'Training days');
  String get setTrainingDays => _t('Definir dias de treino', 'Set training days');
  String get extraWorkout =>
      _t('treino extra, fora dos dias definidos', 'extra workout, not on a training day');

  /// For the weekday names and marks the reminders have already.
  ReminderLang get reminders => pt ? ReminderLang.ptBr : ReminderLang.en;

  String get nutrition => _t('Nutrição', 'Nutrition');
  String get energy => _t('Energia', 'Energy');
  String get protein => _t('Proteína', 'Protein');
  String get noPlan => _t('Sem plano', 'No plan');
  String get meal => _t('Refeição', 'Meal');
  String get food => _t('Alimento', 'Food');
  String amountOf(String amount, String goal) => _t('$amount de $goal', '$amount of $goal');

  // --- the nutrition pages -----------------------------------------------------------------------------------------

  String get carbs => _t('Carboidratos', 'Carbs');
  String get sugar => _t('Açúcar', 'Sugar');
  String get fat => _t('Gordura', 'Fat');
  String get saturatedFat => _t('Gordura saturada', 'Saturated fat');
  String get fibre => _t('Fibra', 'Fiber');
  String get sodium => _t('Sódio', 'Sodium');

  /// "P 10 g   C 44 g   G 4 g" under a food.
  String get fatShort => _t('G', 'F');
  String macrosSpoken(String protein, String carbs, String fat) => _t(
    '$protein g de proteína, $carbs g de carboidratos, $fat g de gordura',
    '$protein g of protein, $carbs g of carbs, $fat g of fat',
  );
  String get sevenDayAverage => _t('média de 7 dias', '7-day average');
  String get sevenDays => _t('Média 7 dias', '7-day avg');
  String get todayTab => _t('Hoje', 'Today');
  String get logMeal => _t('Registrar refeição', 'Log meal');
  String get logFood => _t('Registrar alimento', 'Log food');
  String get addMeal => _t('Adicionar refeição', 'Add meal');
  String get addFood => _t('Adicionar alimento', 'Add food');
  String get nameAndTime => _t('Nome e hora', 'Name and time');
  String get deleteMeal => _t('Excluir refeição', 'Delete meal');
  String get deletePlan => _t('Excluir plano', 'Delete plan');
  String get editPlan => _t('Editar plano', 'Edit plan');
  String deleteNamed(String name) => _t('Excluir $name', 'Delete $name');
  String editNamed(String name) => _t('Editar $name', 'Edit $name');
  String get done => _t('Pronto', 'Done');
  String get more => _t('Mais', 'More');
  String get loggedToday => _t('Registrado hoje', 'Logged today');
  String get outsideMeals => _t('Fora das refeições', 'Outside the meals');
  String get noFood => _t('Sem alimentos', 'No food');
  String get noMeals => _t('Sem refeições', 'No meals');
  String get viewPlan => _t('Ver plano', 'View plan');
  String get goals => _t('Metas', 'Goals');
  String energyShare(String percent) => _t('$percent % da energia', '$percent % of energy');
  static String perKilo(String grams) => '$grams\u00A0g/kg';
  String perKiloSpoken(String grams) =>
      _t('$grams g por quilo de peso', '$grams g per kilo of body weight');
  String seeAllDays(int n) => _t('Ver os $n dias', 'See all $n days');
  String sinceDate(String date) => _t('desde $date', 'since $date');
  String fromTo(String from, String to) => _t('de $from a $to', 'from $from to $to');
  String weightChange(String change) =>
      _t('Peso: $change no período', 'Weight: $change over the plan');
  String get portion => _t('Porção', 'Portion');
  String get date => _t('Data', 'Date');
  String get time => _t('Hora', 'Time');
  String get logIt => _t('Registrar', 'Log');
  String get foods => _t('Alimentos', 'Foods');

  String get weight => _t('Peso', 'Weight');
  String get logWeight => _t('Registrar peso', 'Log weight');
  String get measurements => _t('Medidas', 'Measurements');
  String get measurement => _t('Medida', 'Measurement');
  String get newMeasurement => _t('Nova medida', 'New measurement');
  String get noMeasurements => _t('Nenhuma medida', 'No measurements');
  String seeAll(int n) => _t('ver todas, $n', 'see all, $n');
  String log(String name) => _t('Registrar $name', 'Log $name');

  String get trophies => _t('Troféus', 'Trophies');
  String get noTrophies => _t('Nenhum troféu', 'No trophies');
  String earned(int n) => _t('$n ${n == 1 ? 'ganho' : 'ganhos'}', '$n earned');
  String get offline => _t('Sem internet', 'Offline');

  String get calendar => _t('Calendário', 'Calendar');
  String get previousMonth => _t('Mês anterior', 'Previous month');
  String get nextMonth => _t('Próximo mês', 'Next month');
  String get workoutLogged => _t('treino feito', 'workout done');
  String get otherEntries => _t('outros registros', 'other entries');
  String get withEntries => _t('com registros', 'with entries');
  String get nothingLogged => _t('Nada registrado', 'Nothing logged');
  String get diary => _t('Diário', 'Diary');

  // The cloud button; wger has these in English only.
  String get synced => _t('Sincronizado', 'Synced');
  String get connecting => _t('Conectando', 'Connecting');
  String get notConnected => _t('Sem conexão', 'Not connected');
  String get sending => _t('Enviando', 'Uploading');
  String get receiving => _t('Recebendo', 'Downloading');
  String get syncing => _t('Sincronizando', 'Syncing');
  String get syncError => _t('Erro de sincronização', 'Sync error');

  static String _ordinal(int n) => switch (n) {
    1 => '1st',
    2 => '2nd',
    3 => '3rd',
    _ => '${n}th',
  };

  // --- the body pages ----------------------------------------------------------------------------------------------

  String get body => _t('Corpo', 'Body');
  String get reorder => _t('Reordenar medidas', 'Reorder measurements');
  String get logOne => _t('Registrar', 'Log');
  String get noEntries => _t('Nenhum registro', 'No entries');
  String get period => _t('Período', 'Period');
  String get allTime => _t('Tudo', 'All');
  String get oneMonth => _t('1\u00A0mês', '1\u00A0mo');
  String get threeMonths => _t('3\u00A0meses', '3\u00A0mo');
  String get oneYear => _t('1\u00A0ano', '1\u00A0yr');
  String get spokenOneWeek => _t('7 dias', '7 days');
  String get spokenOneMonth => _t('1 mês', '1 month');
  String get spokenThreeMonths => _t('3 meses', '3 months');
  String get spokenOneYear => _t('1 ano', '1 year');
  String get values => _t('Valores', 'Values');
  String get trend => _t('Tendência', 'Trend');
  String averageOf(int days) => _t('Média $days\u00A0d', '$days\u00A0d avg');
  String spokenAverageOf(int days) => _t('média de $days dias', '$days-day average');
  String average(String value) => _t('média $value', 'avg $value');
  String get edit => _t('Editar', 'Edit');
  String get delete => _t('Excluir', 'Delete');
  String get editMeasurement => _t('Editar medida', 'Edit measurement');
  String get deleteMeasurement => _t('Excluir medida', 'Delete measurement');
  String get entriesGoToo =>
      _t('Todos os registros dela também são excluídos.', 'All its entries are deleted too.');
  String get imported => _t('De outro app', 'From another app');
  String get calculated => _t('Calculada', 'Calculated');
  String moreFor(String entry) => _t('Mais, $entry', 'More, $entry');

  // --- the routine, week and exercise pages ------------------------------------------------------------------------

  String get routines => _t('Rotinas', 'Routines');
  String get exercises => _t('Exercícios', 'Exercises');
  String get contributeExercise => _t('Enviar um exercício', 'Contribute an exercise');
  String get workoutLogs => _t('Registros de treinos', 'Workout logs');
  String get editRoutine => _t('Editar rotina', 'Edit routine');
  String get deleteRoutine => _t('Excluir rotina', 'Delete routine');
  String weekOf(int n, int total) => _t('semana $n de $total', 'week $n of $total');
  String get superset => _t('Supersérie', 'Superset');
  String get noDays => _t('Sem dias de treino', 'No training days');
  String get routineNotDownloaded => _t('Rotina não baixada', 'Routine not downloaded');
  String get weekSummary => _t('Resumo da semana', 'Weekly summary');
  String get doneMark => _t('Feito', 'Done');
  String get missedMark => _t('Perdido', 'Missed');
  String get plannedMark => _t('Planejado', 'Planned');
  String get noRoutineInWeek => _t('Sem rotina nesta semana', 'No routine this week');
  String workoutsDone(int done, int n) => _t('$done de ${workouts(n)}', '$done of ${workouts(n)}');
  String get alsoCalled => _t('Também: ', 'Also: ');
  String pictureOf(String name, int n, int of) =>
      _t('$name, imagem $n de $of', '$name, picture $n of $of');
  String get howTo => _t('Como fazer', 'How to do it');
  String get muscles => _t('Músculos', 'Muscles');
  String get mainMuscles => _t('Principais', 'Main');
  String get otherMuscles => _t('Secundários', 'Secondary');
  String get notes => _t('Notas', 'Notes');
  String get variations => _t('Variações', 'Variations');

  // --- settings, photos and trophies -------------------------------------------------------------------------------

  String get privacyAndData => _t('Privacidade e dados', 'Privacy and data');
  String get showPassword => _t('Mostrar senha', 'Show password');
  String get hidePassword => _t('Ocultar senha', 'Hide password');
  String get clearImages => _t('Limpar imagens', 'Clear images');
  String get appearance => _t('Aparência', 'Appearance');
  String get photos => _t('Fotos', 'Photos');
  String get photo => _t('Foto', 'Photo');
  String get newPhoto => _t('Nova foto', 'New photo');
  String get editPhoto => _t('Editar foto', 'Edit photo');
  String get deletePhoto => _t('Excluir foto', 'Delete photo');
  String get noPhotos => _t('Nenhuma foto', 'No photos');
  String nOf(int n, int of) => _t('$n de $of', '$n of $of');
  String get trophiesWon => _t('Ganhos', 'Won');
  String get trophiesOpen => _t('A ganhar', 'To win');
  String trophyWonOn(String day) => _t('ganho em $day', 'won on $day');
}
