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
// The pages opened rarely: the login, the settings, the photos and the trophies, and what they share.

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/more/freya_login_page.dart';
import 'package:wger/lamaral/gym_ui/more/freya_photos_page.dart';
import 'package:wger/lamaral/gym_ui/more/freya_settings_page.dart';
import 'package:wger/lamaral/gym_ui/more/freya_trophies_page.dart';

// --- the hooks in upstream's screens (90_gym_ui.py U14); null keeps upstream's ---------------------------------------

Widget? freyaLoginPage() => const FreyaLoginPage();
Widget? freyaSettingsPage() => const FreyaSettingsPage();
Widget? freyaPhotosPage() => const FreyaPhotosPage();
Widget? freyaTrophiesPage() => const FreyaTrophiesPage();

/// A form that isn't a list begins below the title and scrolls, in place of standing at the bottom and being cut there.
Widget freyaFormBody(FormScreenArguments args) => SingleChildScrollView(
  child: Padding(padding: args.padding, child: args.widget),
);

// --- shared ----------------------------------------------------------------------------------------------------------

/// "27 dez 2026": photos and trophies are looked at years later.
String freyaDayOfYear(BuildContext context, DateTime day, {bool spoken = false}) {
  final locale = formatLocale(context).toString();
  return spoken
      ? DateFormat.yMMMMd(locale).format(day)
      : DateFormat.yMMMd(locale).format(day).replaceAll(' de ', ' ').replaceAll('.', '');
}

/// The app's icon, as on the Home Screen.
class FreyaAppIcon extends StatelessWidget {
  const FreyaAppIcon({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.225),
      child: Image.asset('assets/images/freya-icon.png', width: size, height: size),
    ),
  );
}

/// A setting with a list to choose from: beside its name, or below it with large text. In place of upstream's
/// [ListTile], which has no room for both then and draws nothing at all.
class FreyaChoiceTile extends StatelessWidget {
  const FreyaChoiceTile({super.key, required this.title, required this.trailing});

  final Widget title;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final name = DefaultTextStyle.merge(
      style: Theme.of(context).textTheme.bodyLarge,
      child: title,
    );
    // One for VoiceOver: the name with its choice
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 24, 6),
        child: freyaBigText(context)
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, trailing])
            : Row(
                children: [
                  Expanded(flex: 4, child: name),
                  const SizedBox(width: 12),
                  Expanded(flex: 5, child: trailing),
                ],
              ),
      ),
    );
  }
}
