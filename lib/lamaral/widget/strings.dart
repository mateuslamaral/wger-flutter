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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.7

// The widget feature's in-app texts (convention 5: top-level consts/functions, no classes; PT rule = freyaIsPt,
// passed in as `pt`). The widget's own texts live in Swift (FreyaTodayStrings); widgetLockScreenTextsPt/En mirror
// its fixed state texts (test MOD4).

String _t(bool pt, String ptText, String enText) => pt ? ptText : enText;

String _two(int n) => n.toString().padLeft(2, '0');

/// A warm-up-only exercise in the widget's list, LA's convention ("Aquecimento · …", owner decision 2026-12-14).
String widgetWarmUp(bool pt) => _t(pt, 'Aquecimento', 'Warm-up');

String widgetTileTitle(bool pt) => _t(pt, 'Widget da Tela de Início', 'Home Screen widget');

String widgetTileNone(bool pt) => _t(pt, 'Nenhum widget adicionado', 'No widget added');

/// "2 widgets · peso em 1" / "1 widget" / "2 widgets · weight on 1".
String widgetTileCount(bool pt, int widgets, int weightOn) {
  if (widgets == 0) {
    return widgetTileNone(pt);
  }
  final count = '$widgets ${widgets == 1 ? 'widget' : 'widgets'}';
  if (weightOn == 0) {
    return count;
  }
  return _t(pt, '$count · peso em $weightOn', '$count · weight on $weightOn');
}

String widgetTileNeedsIos17(bool pt) => _t(pt, 'Requer iOS 17', 'Requires iOS 17');

String widgetTileUnavailable(bool pt) =>
    _t(pt, 'Indisponível neste iPhone', 'Not available on this iPhone');

String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';

/// "Última atualização: hoje 19:42" · "… ontem 19:42" · "… 12/12 19:42" · "… nunca".
String widgetSheetLastWrite(bool pt, DateTime? at, DateTime now) {
  final label = _t(pt, 'Última atualização', 'Last update');
  if (at == null) {
    return '$label: ${_t(pt, 'nunca', 'never')}';
  }
  final a = at.toLocal();
  final n = now.toLocal();
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(a.year, a.month, a.day)).inDays;
  final day = switch (days) {
    0 => _t(pt, 'hoje', 'today'),
    1 => _t(pt, 'ontem', 'yesterday'),
    _ => '${_two(a.day)}/${_two(a.month)}',
  };
  return '$label: $day ${_clock(a)}';
}

/// "Treino carregado: agora" · "há 2 min" · "há 3 h" · "há 2 dias" · "ainda não".
String widgetSheetDaysFetched(bool pt, DateTime? at, DateTime now) {
  final label = _t(pt, 'Treino carregado', 'Workout loaded');
  if (at == null) {
    return '$label: ${_t(pt, 'ainda não', 'not yet')}';
  }
  final d = now.difference(at);
  final String ago;
  if (d.inMinutes < 1) {
    ago = _t(pt, 'agora', 'just now');
  } else if (d.inHours < 1) {
    ago = _t(pt, 'há ${d.inMinutes} min', '${d.inMinutes} min ago');
  } else if (d.inDays < 1) {
    ago = _t(pt, 'há ${d.inHours} h', '${d.inHours} h ago');
  } else {
    ago = _t(pt, 'há ${d.inDays} ${d.inDays == 1 ? 'dia' : 'dias'}', '${d.inDays} d ago');
  }
  return '$label: $ago';
}

/// "Peso no widget: ligado em 1 widget" / "Peso no widget: desligado".
String widgetSheetWeightOn(bool pt, int weightOn) {
  final label = _t(pt, 'Peso no widget', 'Weight on the widget');
  if (weightOn == 0) {
    return '$label: ${_t(pt, 'desligado', 'off')}';
  }
  final w = weightOn == 1 ? 'widget' : 'widgets';
  return '$label: ${_t(pt, 'ligado em $weightOn $w', 'on in $weightOn $w')}';
}

String widgetSheetRefresh(bool pt) => _t(pt, 'Atualizar widget agora', 'Update widget now');

/// Verify these iOS labels on the device before shipping (plan §5.7, memory "verify UI paths").
String widgetSheetHowTo(bool pt) => _t(
  pt,
  'Para adicionar: toque e segure a Tela de Início → Editar → Adicionar widget → Freya.',
  'To add it: touch and hold the Home Screen → Edit → Add Widget → Freya.',
);

String widgetSheetPrivacy(bool pt) => _t(
  pt,
  'O widget mostra seu treino a quem olhar a tela. O peso só aparece nos widgets em que você ligar '
      '"Mostrar peso" (toque e segure o widget → Editar widget). Ao desligar, o peso some do widget na hora, mas '
      'continua guardado no iPhone até a próxima vez que você abrir a Freya. Na tela bloqueada (Hoje e Em Espera), '
      'nomes e peso ficam ocultos quando o iOS permite.',
  'The widget shows your workout to anyone looking at the screen. Your weight only appears on widgets where you '
      'turn on "Mostrar peso" (touch and hold the widget → Edit Widget). Turned off, the weight disappears from the '
      'widget at once, but stays stored on the iPhone until the next time you open Freya. On the locked screen '
      '(Today View and StandBy), names and weight are hidden where iOS allows it.',
);

String widgetSheetNotMedical(bool pt) => _t(
  pt,
  'Valores de referência, não é orientação médica.',
  'Reference values, not medical advice.',
);

String widgetSheetError(bool pt) => _t(
  pt,
  'O widget não consegue gravar os dados (App Group ausente).',
  'The widget cannot store its data (App Group missing).',
);

/// The widget's fixed state texts (Swift FreyaTodayStrings.pt, labelled fields openFreya … weightOpen): shown
/// unredacted on locked surfaces. No names, no numbers. Not returned as the module's lockScreenTexts (contract v3
/// convention 5: that allow-list is for bodies the feature's Dart code produces; see WidgetModule).
const List<String> widgetLockScreenTextsPt = [
  'Abra a Freya',
  'Nenhum programa ativo',
  'Programa encerrado',
  'Abra a Freya com internet para carregar o treino',
  'Descanso',
  'Sem treino hoje',
  'Abra a Freya para atualizar',
  'Peso: abra a Freya',
];

const List<String> widgetLockScreenTextsEn = [
  'Open Freya',
  'No active program',
  'Program ended',
  'Open Freya online to load your workout',
  'Rest day',
  'No workout today',
  'Open Freya to refresh',
  'Weight: open Freya',
];
