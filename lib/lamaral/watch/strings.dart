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

// Freya (lamaral fork) — health runbooks/freya-watch-complications-PLAN.md v5 §8 (phone strings)

import 'package:wger/lamaral/watch/ledger.dart';

// The watch feature's phone texts (convention 5: top-level functions, PT rule = freyaIsPt passed in as `pt`).
// The watch's own texts live in its xcstrings.

String _t(bool pt, String ptText, String enText) => pt ? ptText : enText;

String _two(int n) => n.toString().padLeft(2, '0');

String watchTileTitle(bool pt) => 'Apple Watch';

/// W-F5 opt-in (per account, off by default).
String watchOptIn(bool pt) => _t(pt, 'Usar o Apple Watch', 'Use the Apple Watch');

String watchOptInHint(bool pt) => _t(
  pt,
  'Envia o treino de hoje ao relógio e traz as séries feitas nele. Só para esta conta.',
  "Sends today's workout to the watch and brings back the sets logged there. This account only.",
);

String watchOff(bool pt) => _t(pt, 'Desligado', 'Off');

String watchSessionOpen(bool pt) =>
    _t(pt, 'Treino em andamento no relógio', 'Workout in progress on the watch');

/// "Revisar (2)".
String watchReview(bool pt, int n) => _t(pt, 'Revisar ($n)', 'Review ($n)');

String watchReviewTitle(bool pt) => _t(pt, 'Revisar', 'Review');

String watchReviewEmpty(bool pt) => _t(pt, 'Nada para revisar', 'Nothing to review');

String watchRejectedServer(bool pt) => _t(pt, 'Recusado pelo servidor', 'Rejected by the server');

/// "Recusado: data no futuro".
String watchRejected(bool pt, String reason) => _t(pt, 'Recusado: $reason', 'Rejected: $reason');

/// The fixed reason codes (W-F9) as text.
String watchReasonText(bool pt, WatchReason? r) => switch (r) {
  WatchReason.server || null => _t(pt, 'servidor', 'server'),
  WatchReason.idCollision => _t(pt, 'id já usado', 'id already used'),
  WatchReason.dateFuture => _t(pt, 'data no futuro', 'date in the future'),
  WatchReason.dateOld => _t(pt, 'data com mais de 30 dias', 'date older than 30 days'),
  WatchReason.bounds => _t(pt, 'valor fora do limite', 'value out of range'),
  WatchReason.unit => _t(pt, 'unidade desconhecida', 'unknown unit'),
  WatchReason.unknownRef => _t(
    pt,
    'rotina ou exercício não encontrado',
    'routine or exercise not found',
  ),
  WatchReason.notOptedIn => _t(
    pt,
    'Apple Watch desligado nesta conta',
    'Apple Watch is off for this account',
  ),
  WatchReason.session => _t(pt, 'treino em revisão', 'workout under review'),
  WatchReason.logout => _t(pt, 'apagado ao sair', 'deleted at logout'),
};

/// The Revisar title of a held item.
String watchHeldTitle(bool pt, WatchLedgerState state, WatchReason? r) =>
    state == WatchLedgerState.rejected && (r == null || r == WatchReason.server)
    ? watchRejectedServer(pt)
    : watchRejected(pt, watchReasonText(pt, r));

String watchCopyToToday(bool pt) =>
    _t(pt, 'Copiar para a rotina de hoje', "Copy to today's routine");

String watchDiscard(bool pt) => _t(pt, 'Descartar', 'Discard');

/// A Together set from the watch that arrived after the phone finished the workout (health review §4.2).
String watchLateCommandTitle(bool pt) => _t(
  pt,
  'Série do relógio chegou depois do fim do treino',
  'A watch set arrived after the workout ended',
);

String watchKeep(bool pt) => _t(pt, 'Manter', 'Keep');

/// A late watch set whose saved values can't be read now.
String watchUnreadable(bool pt) => _t(pt, 'valores ilegíveis', 'values unreadable');

String watchQuarantined(bool pt) => _t(pt, 'Arquivo do relógio ilegível', 'Unreadable watch file');

/// Owner mismatch (R2-9).
String watchOtherAccount(bool pt, String name) => _t(
  pt,
  'Dados do relógio de outra conta: sincronize como $name',
  'Watch data from another account: sync as $name',
);

String watchOtherAccountUnknown(bool pt) => _t(pt, 'outra conta', 'another account');

String watchDuplicateTitle(bool pt) =>
    _t(pt, 'Série registrada no iPhone e no relógio', 'Set logged on the iPhone and the watch');

String watchKeepBoth(bool pt) => _t(pt, 'Manter as duas', 'Keep both');

String watchDeletePhone(bool pt) => _t(pt, 'Apagar a do iPhone', 'Delete the iPhone one');

String watchDeleteWatch(bool pt) => _t(pt, 'Apagar a do relógio', 'Delete the watch one');

String watchFromWatch(bool pt) => _t(pt, 'Relógio', 'Watch');

String watchFromPhone(bool pt) => 'iPhone';

/// Settings tile + the start result (intent results share these texts, plan §4).
String watchStart(bool pt) => _t(pt, 'Iniciar no relógio', 'Start on the watch');

String watchStarted(bool pt) =>
    _t(pt, 'Treino iniciado no relógio', 'Workout started on the watch');

String watchUnavailable(bool pt) => _t(pt, 'Relógio indisponível', 'Watch unavailable');

String watchNotInstalled(bool pt) =>
    _t(pt, 'Freya não está instalada no relógio', 'Freya is not installed on the watch');

/// The iOS intent's title (Swift side; kept here for parity).
String watchIntentTitle(bool pt) =>
    _t(pt, 'Iniciar treino de hoje no relógio', "Start today's workout on the watch");

/// `Desligar relógio` (plan §14).
String watchTurnOff(bool pt) => _t(pt, 'Desligar relógio', 'Turn off the watch');

/// "3 itens do relógio ainda não confirmados" (plural variants).
String watchUnconfirmed(bool pt, int n) => n == 1
    ? _t(pt, '1 item do relógio ainda não confirmado', '1 watch item not confirmed yet')
    : _t(pt, '$n itens do relógio ainda não confirmados', '$n watch items not confirmed yet');

String watchTurnOffBody(bool pt) => _t(
  pt,
  'O relógio apaga a rotina e as séries guardadas nele. Depois, remova a Freya do relógio no app Watch do '
      'iPhone.',
  'The watch deletes the routine and the sets stored on it. Then remove Freya from the watch in the iPhone '
      'Watch app.',
);

/// `Desligar relógio` while a watch workout runs (wipe:all would end it and cancel its transfers).
String watchTurnOffSessionOpen(bool pt) =>
    _t(pt, 'Encerre o treino no relógio primeiro', 'End the workout on the watch first');

/// The logout warning's extra line while a watch workout runs (logout stays allowed, W-D11).
String watchLogoutSessionOpen(bool pt) => _t(
  pt,
  'Há um treino em andamento no relógio; as séries dele serão perdidas',
  'A workout is in progress on the watch; its sets will be lost',
);

String watchTurnOffConfirm(bool pt) => _t(pt, 'Desligar', 'Turn off');

String watchTurnedOff(bool pt) => _t(pt, 'Relógio desligado', 'Watch turned off');

String watchCancel(bool pt) => _t(pt, 'Cancelar', 'Cancel');

/// W-D11 logout warning (plural variants).
/// W-D11: what the confirmed logout deletes — this account's unsynced sets, and its unsynced workouts if any.
String watchLogoutWarning(bool pt, int n, {int sessions = 0}) {
  final sets = n == 1
      ? _t(pt, '1 série do relógio ainda não sincronizada', '1 watch set not synced yet')
      : _t(pt, '$n séries do relógio ainda não sincronizadas', '$n watch sets not synced yet');
  final workouts = sessions == 0
      ? ''
      : sessions == 1
      ? _t(pt, ' e 1 treino', ' and 1 workout')
      : _t(pt, ' e $sessions treinos', ' and $sessions workouts');
  final plural = n + sessions > 1;
  return pt
      ? '$sets$workouts ${plural ? 'serão apagados' : 'será apagada'}'
      : '$sets$workouts will be deleted';
}

/// Revisar: events from a newer watch app (unknown protocol version) wait in the inbox, untouched.
String watchNewerVersion(bool pt, int n) => n == 1
    ? _t(
        pt,
        '1 registro de uma versão mais nova do relógio. Atualize a Freya.',
        '1 record from a newer watch app. Update Freya.',
      )
    : _t(
        pt,
        '$n registros de uma versão mais nova do relógio. Atualize a Freya.',
        '$n records from a newer watch app. Update Freya.',
      );

/// The logout warning's line for what the watch itself still holds (its queue report, PROTOCOL §4), when the logout
/// wipes the watch. The watch's count can include the phone's: they are not added up.
String watchLogoutOnWatch(bool pt, int n) => n == 1
    ? _t(
        pt,
        'No relógio: 1 item não confirmado (pode ser um dos de cima). Ele será apagado.',
        'On the watch: 1 unconfirmed item (it may be one of those above). It will be deleted.',
      )
    : _t(
        pt,
        'No relógio: $n itens não confirmados (podem incluir os de cima). Eles serão apagados.',
        'On the watch: $n unconfirmed items (they may include those above). They will be deleted.',
      );

/// The same line when the watch's report can't be read.
String watchLogoutOnWatchUnknown(bool pt) => _t(
  pt,
  'Não dá para saber quantos itens o relógio ainda guarda. Eles também serão apagados.',
  "Can't tell how many items the watch still holds. They will be deleted too.",
);

/// The logout notice when only the watch holds unconfirmed items: the logout keeps them (routine wipe only).
String watchLogoutWatchKeeps(bool pt, int n) => n == 1
    ? _t(
        pt,
        'O relógio guarda 1 item não confirmado. Ele fica no relógio e é enviado quando você entrar de novo.',
        'The watch holds 1 unconfirmed item. It stays on the watch and is sent when you sign in again.',
      )
    : _t(
        pt,
        'O relógio guarda $n itens não confirmados. Eles ficam no relógio e são enviados quando você entrar de novo.',
        'The watch holds $n unconfirmed items. They stay on the watch and are sent when you sign in again.',
      );

/// The same notice when the watch's report can't be read.
String watchLogoutWatchKeepsUnknown(bool pt) => _t(
  pt,
  'O relógio pode guardar itens não confirmados. Eles ficam no relógio.',
  'The watch may hold unconfirmed items. They stay on the watch.',
);

/// The logout button when nothing is deleted.
String watchLogoutPlain(bool pt) => _t(pt, 'Sair', 'Log out');

String watchLogoutConfirm(bool pt) => _t(pt, 'Sair e apagar', 'Log out and delete');

String watchNotMedical(bool pt) => _t(
  pt,
  'Valores de referência, não é orientação médica.',
  'Reference values, not medical advice.',
);

/// "17/12 14:02" (Revisar item dates, local time).
String watchWhen(DateTime at) {
  final a = at.toLocal();
  return '${_two(a.day)}/${_two(a.month)} ${_two(a.hour)}:${_two(a.minute)}';
}

// Gym mode's chip (gym_link.dart, health review §4.2); the watch's own workout reuses [watchSessionOpen].
String watchFollowing(bool pt) => _t(pt, 'Relógio acompanhando', 'Watch following');

// --- Step 5: the phone follows a workout started on the watch (STEP5-PLAN.md §4) ----------------------------------

/// The follower's top-bar sign, read after the time.
String watchLeadsSign(bool pt) => _t(pt, 'Treino do relógio', "The watch's workout");

/// Under the exercise: the phone shows and steers the watch's workout; the sets are the watch's.
String watchLeadsHint(bool pt) =>
    _t(pt, 'Este treino começou no relógio.', 'This workout started on the watch.');

String watchLeadsSetsDone(bool pt, int n) =>
    pt ? (n == 1 ? '1 série feita' : '$n séries feitas') : (n == 1 ? '1 set done' : '$n sets done');

String watchLeadsPaused(bool pt) => _t(pt, 'Pausado no relógio', 'Paused on the watch');

String watchLeadsPause(bool pt) => _t(pt, 'Pausar', 'Pause');

String watchLeadsResume(bool pt) => _t(pt, 'Retomar', 'Resume');

String watchLeadsEnd(bool pt) => _t(pt, 'Encerrar treino', 'End workout');

String watchLeadsEndTitle(bool pt) => _t(pt, 'Encerrar o treino?', 'End the workout?');

String watchLeadsEndBody(bool pt) => _t(
  pt,
  'O treino termina no relógio e é salvo no Saúde.',
  'The workout ends on the watch and is saved to Health.',
);

String watchLeadsCancel(bool pt) => _t(pt, 'Cancelar', 'Cancel');

/// No `freya_led` in the watch's context: an older watch app, the phone only shows.
String watchLeadsReadOnly(bool pt) => _t(
  pt,
  'Para registrar daqui, atualize o app do relógio.',
  'To log from here, update the watch app.',
);

String watchLeadsOutOfReach(bool pt) => _t(
  pt,
  'Relógio fora de alcance. O treino segue nele.',
  'Watch out of reach. The workout goes on there.',
);

String watchLeadsNotSent(bool pt) => _t(pt, 'Não enviado ao relógio.', 'Not sent to the watch.');

String watchLeadsLastSetNotLogged(bool pt) =>
    _t(pt, 'A última série não foi registrada.', "The last set wasn't logged.");

String watchLeadsEnded(bool pt) =>
    _t(pt, 'Treino encerrado no relógio', 'Workout ended on the watch');

String watchLeadsEndedHint(bool pt) => _t(
  pt,
  'As séries chegam ao iPhone com o próximo envio do relógio.',
  "The sets reach the iPhone with the watch's next transfer.",
);

String watchLeadsMinus(bool pt, String label) => _t(pt, 'Menos $label', 'Less $label');

String watchLeadsPlus(bool pt, String label) => _t(pt, 'Mais $label', 'More $label');
