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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:flutter/widgets.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/strings.dart';

// Reminders strings (freya-reminders-PLAN.md §6, contract convention 5): top-level consts for the lock-screen
// texts, top-level functions for in-app texts. No type with only static members.

/// The language every reminders text is in: PT-BR for any `pt*` locale (freyaIsPt), English otherwise.
enum ReminderLang { ptBr, en }

/// userLocale (the app's override, null = system) wins over the system locale.
ReminderLang reminderLang(Locale? userLocale, Locale system) =>
    freyaIsPt(userLocale ?? system) ? ReminderLang.ptBr : ReminderLang.en;

/// The language of the screen being built.
ReminderLang reminderLangOf(BuildContext context) =>
    freyaIsPt(Localizations.maybeLocaleOf(context)) ? ReminderLang.ptBr : ReminderLang.en;

String _t(ReminderLang l, String pt, String en) => l == ReminderLang.ptBr ? pt : en;

// --- Lock-screen allow-list (§6.1): no digits, %, names, weekdays, months or relative dates; ≤ 110 chars -----------

const reminderTitle = 'Freya';
const reminderOpenWorkoutPtBr = 'Seu treino ainda está aberto. Toque para continuar ou finalizar.';
const reminderOpenWorkoutEn = 'Your workout is still open. Tap to continue or finish it.';
const reminderProgramEndingPtBr =
    'Seu programa de treino termina em breve. Combine o próximo com seu treinador.';
const reminderProgramEndingEn =
    'Your training program ends soon. Plan the next one with your trainer.';
const reminderUnsyncedPtBr =
    'Há alterações ainda não enviadas ao servidor. Abra a Freya com internet.';
const reminderUnsyncedEn = "Some changes haven't reached the server yet. Open Freya while online.";
const reminderWeeklySummaryPtBr = 'Seu resumo da semana está pronto.';
const reminderWeeklySummaryEn = 'Your weekly summary is ready.';

/// The only texts a reminder may carry (= RemindersModule.lockScreenTexts).
const List<String> reminderLockScreenTexts = [
  reminderTitle,
  reminderOpenWorkoutPtBr,
  reminderOpenWorkoutEn,
  reminderProgramEndingPtBr,
  reminderProgramEndingEn,
  reminderUnsyncedPtBr,
  reminderUnsyncedEn,
  reminderWeeklySummaryPtBr,
  reminderWeeklySummaryEn,
];

// --- In-app texts (§6.2; unlocked only, numbers allowed) ------------------------------------------------------------

String remindersTitle(ReminderLang l) => _t(l, 'Lembretes', 'Reminders');
String remindersTileOff(ReminderLang l) => _t(l, 'Desligados', 'Off');
String remindersTileOn(ReminderLang l, int n) => _t(l, '$n ligado(s)', '$n on');
String remindersR1Title(ReminderLang l) => _t(l, 'Treino deixado aberto', 'Workout left open');
String remindersR1Subtitle(ReminderLang l) => _t(
  l,
  'Avisa se você sair do app com o modo academia aberto e o treino pela metade.',
  'Alerts you if you leave the app with gym mode open and the workout half done.',
);
String remindersR1Delay(ReminderLang l) => _t(l, 'Avisar depois de', 'Remind after');

String remindersDelay(ReminderLang l, R1Delay d) => switch (d) {
  R1Delay.m30 => '30 min',
  R1Delay.m60 => '1 h',
  R1Delay.m90 => '1 h 30',
  R1Delay.m120 => '2 h',
  R1Delay.test2 => _t(l, '2 min (teste)', '2 min (test)'),
};
String remindersR5Title(ReminderLang l) => _t(l, 'Fim do programa', 'Program ending');
String remindersR5Subtitle(ReminderLang l) => _t(
  l,
  '7 dias e 1 dia antes do fim do programa atual.',
  '7 days and 1 day before your current program ends.',
);
String remindersTime(ReminderLang l) => _t(l, 'Horário', 'Time');
String remindersR6Title(ReminderLang l) => _t(l, 'Dados não sincronizados', 'Unsynced data');
String remindersR6Subtitle(ReminderLang l) => _t(
  l,
  'Um aviso se algo ficar mais de 24 h sem chegar ao servidor.',
  "One alert if something hasn't reached the server for more than 24 h.",
);
String remindersR8Title(ReminderLang l) => _t(l, 'Resumo semanal', 'Weekly summary');
String remindersR8Subtitle(ReminderLang l) => _t(
  l,
  'Um aviso por semana; o resumo é calculado quando você abre.',
  'One alert a week; the summary is computed when you open it.',
);
String remindersR8Weekday(ReminderLang l) => _t(l, 'Dia', 'Day');
String remindersPermissionDenied(ReminderLang l) => _t(
  l,
  'As notificações da Freya estão desligadas nos Ajustes do iOS.',
  'Freya notifications are turned off in iOS Settings.',
);
String remindersOpenSettings(ReminderLang l) => _t(l, 'Abrir Ajustes', 'Open Settings');
String remindersLockScreenNote(ReminderLang l) => _t(
  l,
  'Na tela bloqueada os avisos nunca mostram números, nomes ou datas.',
  'On the Lock Screen, reminders never show numbers, names or dates.',
);
String remindersNotMedical(ReminderLang l) => _t(
  l,
  'Lembretes e resumos são sugestões, não orientação médica.',
  'Reminders and summaries are suggestions, not medical advice.',
);
String remindersZoneFallback(ReminderLang l) => _t(
  l,
  'Fuso horário não reconhecido: o resumo semanal só é reagendado quando você abre a Freya.',
  'Time zone not recognised: the weekly summary is only rescheduled when you open Freya.',
);
String remindersTestMode(ReminderLang l) => _t(l, 'Modo de teste', 'Test mode');
String remindersTestSamples(ReminderLang l) =>
    _t(l, 'Enviar avisos de teste em 1 min', 'Send test reminders in 1 min');
String remindersDiagnostics(ReminderLang l) => _t(l, 'Avisos agendados', 'Scheduled reminders');

String trainingDaysTitle(ReminderLang l) => _t(l, 'Dias de treino', 'Training days');
String trainingDaysIntro(ReminderLang l) => _t(
  l,
  'Escolha os dias em que você costuma treinar. A Freya usa esses dias para mostrar treinos '
      'perdidos no resumo semanal e no aviso da tela inicial. Fica só neste iPhone.',
  'Pick the days you usually train. Freya uses them to show missed workouts in the weekly '
      'summary and on the home screen. Stored on this iPhone only.',
);
String trainingDaysNone(ReminderLang l) => _t(
  l,
  'Nenhum dia escolhido: dias perdidos desligados.',
  'No days chosen: missed days are off.',
);
String trainingDaysSince(ReminderLang l) => _t(
  l,
  'Dias perdidos contam a partir do dia da última alteração.',
  'Missed days count from the day of your last change.',
);
String trainingDaysClear(ReminderLang l) => _t(l, 'Limpar', 'Clear');

const _shortPt = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];
const _shortEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _longPt = [
  'segunda-feira',
  'terça-feira',
  'quarta-feira',
  'quinta-feira',
  'sexta-feira',
  'sábado',
  'domingo',
];
const _longEn = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// isoWeekday: DateTime.monday (1) … DateTime.sunday (7).
String weekdayShort(ReminderLang l, int isoWeekday) =>
    (l == ReminderLang.ptBr ? _shortPt : _shortEn)[isoWeekday - 1];
String weekdayLong(ReminderLang l, int isoWeekday) =>
    (l == ReminderLang.ptBr ? _longPt : _longEn)[isoWeekday - 1];

String weekTitle(ReminderLang l) => _t(l, 'Resumo da semana', 'Weekly summary');
String weekHeadline(ReminderLang l, int done, int expected) => _t(
  l,
  '$done de $expected dias de treino feitos',
  '$done of $expected training days done',
);
String weekHeadlineNoDays(ReminderLang l, int n) =>
    _t(l, '$n treino(s) na semana', '$n workout(s) in the week');

String weekStatus(ReminderLang l, DayStatus status) => switch (status) {
  DayStatus.trained => _t(l, 'Feito', 'Done'),
  DayStatus.missed => _t(l, 'Perdido', 'Missed'),
  DayStatus.extra => 'Extra',
  DayStatus.today => _t(l, 'Hoje', 'Today'),
  DayStatus.planned => _t(l, 'Planejado', 'Planned'),
  DayStatus.none => '—',
};
String weekStatusWorkout(ReminderLang l) => _t(l, 'Treino', 'Workout');

/// What VoiceOver reads for a day chip whose text is a symbol or carries one.
String weekStatusSemantics(ReminderLang l, DayStatus status) => switch (status) {
  DayStatus.trained => _t(l, 'feito', 'done'),
  DayStatus.missed => _t(l, 'perdido', 'missed'),
  DayStatus.none => _t(l, 'sem treino planejado', 'no training planned'),
  _ => weekStatus(l, status),
};
String weekWaitingSyncShort(ReminderLang l) =>
    _t(l, 'aguardando sincronização', 'waiting for sync');
String weekLoadError(ReminderLang l) => _t(
  l,
  'Não foi possível carregar o resumo da semana.',
  "The weekly summary couldn't be loaded.",
);
String weekSetDaysHint(ReminderLang l) => _t(
  l,
  'Defina seus dias de treino para ver os dias perdidos.',
  'Set your training days to see missed days.',
);
String weekSetDays(ReminderLang l) => _t(l, 'Definir dias', 'Set days');
String weekNoProgram(ReminderLang l) =>
    _t(l, 'Nenhum programa ativo nesta semana.', 'No active program this week.');
String weekOpenProgram(ReminderLang l) => _t(l, 'Abrir programa', 'Open program');
String weekPrev(ReminderLang l) => _t(l, 'Semana anterior', 'Previous week');
String weekNext(ReminderLang l) => _t(l, 'Próxima semana', 'Next week');
String weekWaitingSync(ReminderLang l) => _t(l, 'Aguardando sincronização…', 'Waiting for sync…');

String bannerMissed(ReminderLang l, int n) => n == 1
    ? _t(
        l,
        'Você perdeu 1 dia de treino nesta semana.',
        'You missed 1 training day this week.',
      )
    : _t(
        l,
        'Você perdeu $n dias de treino nesta semana.',
        'You missed $n training days this week.',
      );
String bannerView(ReminderLang l) => _t(l, 'Ver semana', 'View week');
String bannerDismiss(ReminderLang l) => _t(l, 'Dispensar', 'Dismiss');
