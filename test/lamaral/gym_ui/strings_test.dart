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

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';

const _dir = 'lib/lamaral/gym_ui';
const _strings = '$_dir/strings.dart';

/// Texts that are the same in both languages, or belong to neither.
const _shared = {
  'RiR',
  'Reps',
  'kg',
  'g/kg',
  'lb',
  'g',
  'OK',
  'Extra',
  'rep',
  'reps',
  'd',
  'min',
  'h',
  's',
  'kcal',
};

/// What a screen's file may spell out, never shown or said: page kinds, date patterns, log messages, a server's name.
const _notShown = {
  // The server's keys
  'body/freya_body.dart': {'WHTR'},
  'body/freya_entries_page.dart': {'category_id'},
  'dashboard/freya_dash_parts.dart': {'EEE', 'EEEE'},
  'dashboard/freya_calendar_card.dart': {'EEEEE'},
  'dashboard/freya_today_card.dart': {'EEEEE'},
  'freya_end_page.dart': {
    'FreyaEndPage',
    'Could not save the session',
    'Max Reps',
    'imperial',
    'metric',
    'session',
  },
  'freya_gym.dart': {'session'},
  'freya_log_page.dart': {'log:', 'timer:'},
  'freya_start_page.dart': {'Max Reps', 'added:'},
  'module.dart': {'gym_ui'},
  'nutrition/freya_log_meal_page.dart': {'FreyaLogMealPage', 'Could not log the meal'},
  // A month's short date without its "de", and a picture
  'routines/freya_routines_page.dart': {'FreyaRoutinesPage', 'routine  did not load'},
  'more/freya_trophies_page.dart': {'FreyaTrophiesPage', 'the trophies did not load'},
  'more/freya_more.dart': {' de ', 'assets/images/freya-icon.png'},
};

/// A widget's key, with its text: `ValueKey('freya-start-button')`.
final _key = RegExp(r"Key(?:<\w+>)?\(\s*'[^']*'\s*,?\s*\)");
final _words = RegExp('[A-Za-zÀ-ÿ]{2}');

/// The string literals of a Dart source with their line, also those inside an interpolation; what is interpolated is
/// left out of the text around it.
List<(int, String)> literals(String src) {
  final out = <(int, String)>[];

  (int, String) read(int start, String quote, bool raw) {
    var i = start + quote.length;
    final text = StringBuffer();
    while (!src.startsWith(quote, i)) {
      if (!raw && src[i] == r'\') {
        // "\u00A0" and the like: no letters of the text
        i += src[i + 1] == 'u' ? 6 : 2;
        text.write(' ');
      } else if (!raw && src.startsWith(r'${', i)) {
        i += 2;
        for (var depth = 1; depth > 0;) {
          if (src[i] == "'" || src[i] == '"') {
            final (end, inner) = read(i, src[i], false);
            out.add(('\n'.allMatches(src.substring(0, i)).length + 1, inner));
            i = end;
            continue;
          }
          depth += switch (src[i]) {
            '{' => 1,
            '}' => -1,
            _ => 0,
          };
          i++;
        }
      } else if (!raw && src[i] == r'$') {
        i += RegExp(r'\$\w+').matchAsPrefix(src, i)![0]!.length;
      } else {
        text.write(src[i++]);
      }
    }
    return (i + quote.length, '$text');
  }

  for (var i = 0; i < src.length;) {
    if (src.startsWith('//', i)) {
      final end = src.indexOf('\n', i);
      i = end < 0 ? src.length : end;
    } else if (src.startsWith('/*', i)) {
      i = src.indexOf('*/', i) + 2;
    } else if (src[i] == "'" || src[i] == '"') {
      final triple = src[i] * 3;
      final raw = i > 0 && src[i - 1] == 'r' && !RegExp(r'\w').hasMatch(src[i - 2]);
      final (end, text) = read(i, src.startsWith(triple, i) ? triple : src[i], raw);
      out.add(('\n'.allMatches(src.substring(0, i)).length + 1, text));
      i = end;
    } else {
      i++;
    }
  }
  return out;
}

/// The arguments of every `_t(pt, en)` in the strings file, as source.
List<List<String>> pairs(String src) {
  final out = <List<String>>[];
  for (final call in RegExp(r'\b_t\(').allMatches(src)) {
    if (src.startsWith('_t(String', call.start)) {
      continue; // its declaration
    }
    final args = [StringBuffer()];
    String? quote;
    var depth = 1;
    for (var i = call.end; depth > 0; i++) {
      final ch = src[i];
      if (quote != null) {
        if (ch == r'\') {
          args.last.write(ch);
          i++;
        } else if (src.startsWith(r'${', i)) {
          final from = i;
          var d = 0;
          do {
            d += switch (src[i]) {
              '{' => 1,
              '}' => -1,
              _ => 0,
            };
            i++;
          } while (d > 0 || i == from + 1);
          args.last.write(src.substring(from, i));
          i--;
          continue;
        } else if (ch == quote) {
          quote = null;
        }
      } else if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
        if (depth == 0) {
          break;
        }
      } else if (ch == ',' && depth == 1) {
        args.add(StringBuffer());
        continue;
      }
      args.last.write(src[i]);
    }
    out.add([
      for (final a in args)
        if ('$a'.trim().isNotEmpty) '$a'.trim(),
    ]);
  }
  return out;
}

String _textOf(String arg) => literals(arg).map((l) => l.$2).join(' ').trim();

Iterable<File> _screens() => Directory(_dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart') && f.path != _strings)
    // Only what builds something can show a text.
    .where((f) => f.readAsStringSync().contains('BuildContext'));

void main() {
  final source = File(_strings).readAsStringSync();
  final all = pairs(source);

  test('every text is there in Portuguese and in English', () {
    expect(all.length, greaterThan(150));
    for (final p in all) {
      expect(p, hasLength(2), reason: '$p');
      final [pt, en] = p.map(_textOf).toList();
      expect(pt, isNotEmpty, reason: 'no Portuguese: $p');
      expect(en, isNotEmpty, reason: 'no English: $p');
      // The same words twice: one was forgotten. "d MMM" is a date pattern.
      expect(p[0], isNot(p[1]), reason: 'one language twice: $p');
      // Portuguese comes first
      expect(en, isNot(matches(RegExp('[À-ÿ]'))), reason: 'the languages changed places: $p');
      expect(pt.split(RegExp('[^a-z]')), isNot(contains('the')), reason: '$p');
    }
  });

  test('each language gets its own', () {
    expect(const FreyaTexts(true).weight, 'Peso');
    expect(const FreyaTexts(false).weight, 'Weight');
  });

  test('a text outside the pairs is the same in both languages', () {
    var rest = source;
    for (final p in all) {
      for (final a in p) {
        rest = rest.replaceFirst(a, '');
      }
    }
    final left = [
      for (final (_, text) in literals(rest))
        if (_words.hasMatch(text) && !text.startsWith('package:'))
          text.trim().replaceAll(RegExp(' +'), ' '),
    ];
    expect(left.toSet().difference({..._shared, '1st', '2nd', '3rd', 'th', 'h min'}), isEmpty);
  });

  test('weight and reps are never called a goal', () {
    final goal = RegExp(r'\b(metas?|goals?|targets?|objetivos?|alvos?)\b', caseSensitive: false);
    for (final p in all) {
      // A nutrition plan does have goals, and that is its page's heading
      if (p.join() == "'Metas''Goals'") {
        continue;
      }
      expect(goal.hasMatch(p.map(_textOf).join(' ')), isFalse, reason: '$p');
    }
  });

  test('no screen has a text of its own', () {
    final files = _screens().toList();
    expect(files.length, greaterThan(12));
    final own = [
      for (final f in files)
        for (final (line, text) in literals(f.readAsStringSync().replaceAll(_key, '')))
          if (_words.hasMatch(text) &&
              !RegExp(r'^dart:|\.dart$').hasMatch(text) &&
              !(_notShown[f.path.substring(_dir.length + 1)]?.contains(text) ?? false) &&
              !_fonts.contains(text))
            '${f.path}:$line "$text"',
    ];
    expect(own, isEmpty, reason: 'put it in $_strings, in both languages');
  });

  test('neither do the patches of upstream screens', () {
    final patch = File('tool/lamaral/patches/90_gym_ui.py').readAsStringSync();
    final own =
        RegExp(
              r"(?:Text\(|Label:|label:|labelText:|tooltip:|title:|subtitle:|hintText:)\s*'([^']*)'",
            )
            .allMatches(patch)
            .map((m) => m[1]!.replaceAll(RegExp(r'\$\{\{.*?\}\w*\}\}|\$\{[^}]*\}|\$\w+'), ''));
    expect(own.where(_words.hasMatch), isEmpty);
  });

  test("a text of wger's own is translated to Portuguese", () {
    Map<String, dynamic> arb(String locale) =>
        jsonDecode(File('lib/l10n/app_$locale.arb').readAsStringSync()) as Map<String, dynamic>;
    final pt = {...arb('pt'), ...arb('pt_BR')};
    final en = arb('en');
    final used = {
      for (final f in [..._screens(), File('tool/lamaral/patches/90_gym_ui.py')])
        for (final m in RegExp(
          r'(?:i18n|AppLocalizations\.of\(\s*context,?\s*\))\s*\.(\w+)',
        ).allMatches(f.readAsStringSync()))
          m[1]!,
    }.where(en.containsKey).toSet();
    expect(used, contains('duration'));
    // Only looked up, to give the cloud button Freya's names; the others are in upstream code the patch takes out.
    used.removeWhere((k) => k.startsWith('syncStatus') || k == 'topSet');
    expect(used.where((k) => !pt.containsKey(k)), isEmpty);
  });

  test('the reader of literals sees through interpolations, comments and raw strings', () {
    expect(
      literals(r"""
a('um ${b ? 'dois' : "três"} $c.'); // 'não'
        r'q$uatro'; 'cinco\u00A0kg'"""),
      [(1, 'dois'), (1, 'três'), (1, 'um  .'), (2, r'q$uatro'), (2, 'cinco kg')],
    );
    expect(pairs(r"_t('a, ${f('b, c')}', 'd')"), [
      [r"'a, ${f('b, c')}'", "'d'"],
    ]);
  });
}

const _fonts = {'FreyaRounded', 'CupertinoSystemDisplay', '.SF Pro Display'};
