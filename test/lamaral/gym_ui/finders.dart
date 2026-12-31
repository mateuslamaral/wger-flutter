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

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';

/// What VoiceOver says for [w] in place of its text or picture; null: nothing of its own.
String? _spoken(Widget w) => switch (w) {
  final Text t => t.semanticsLabel ?? t.data,
  final FreyaIcon i => i.semanticLabel,
  final Tooltip t => t.message,
  final Semantics s => s.properties.label,
  _ => null,
};

/// An icon or a text builds a Semantics of its own, with the same words.
bool _isPart(Element e) {
  var part = false;
  var steps = 0;
  e.visitAncestorElements((a) {
    part = a.widget is FreyaIcon || a.widget is Text;
    return !part && ++steps < 14;
  });
  return part;
}

/// What stands on screen or is said by VoiceOver as [words] (~ is a space that doesn't break): most of Freya's buttons
/// are an icon with a name.
Finder spoken(Pattern words) {
  final what = words is String ? words.replaceAll('~', '\u00A0') : words;
  return find.byElementPredicate((e) {
    final said = _spoken(e.widget);
    if (said == null || (e.widget is Semantics && _isPart(e))) {
      return false;
    }
    return what is RegExp ? what.hasMatch(said) : said == what;
  }, description: 'spoken "$words"');
}

/// Freya's icon by Material's name for it, whatever is drawn.
Finder freyaIcon(IconData icon) => find.byWidgetPredicate(
  (w) => w is FreyaIcon && w.icon == icon,
  description: 'Freya icon $icon',
);

/// Everything VoiceOver says for the widgets on screen, spaces made plain.
List<String> spokenTexts(WidgetTester t) => [
  for (final e in find.byWidgetPredicate((w) => _spoken(w)?.isNotEmpty ?? false).evaluate())
    _spoken(e.widget)!.replaceAll('\u00A0', ' '),
];
