/*
 * This file is part of wger Workout Manager <https://github.com/wger-project>.
 * Copyright (c) 2020 - 2026 wger Team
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

import 'package:material_ui/material_ui.dart';
import 'package:wger/features/auth/widgets/auth_card.dart';

class AuthScreen extends StatelessWidget {
  const AuthScreen();

  static const routeName = '/auth';

  @override
  Widget build(BuildContext context) {
    final deviceSize = MediaQuery.sizeOf(context);
    final bigText = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;
    final scheme = Theme.of(context).colorScheme;
    // The banner carries the white logo, so it has to stay dark in both modes.
    // primary is the dark tone in light mode, primaryContainer in dark mode.
    final isDark = scheme.brightness == Brightness.dark;
    // lamaral:oled:login-banner — true black in dark mode: OLED pixels off, and the runic heart glows on it.
    final bannerColor = isDark ? Colors.black : scheme.primary;
    final onBannerColor = isDark ? Colors.white : scheme.onPrimary;

    return Scaffold(
      backgroundColor: isDark ? Colors.black : scheme.surface, // lamaral:oled:login-banner
      body: Stack(
        children: [
          Positioned(
            top: 0,
            right: 0,
            left: 0,
            child: Container(
              height: 0.55 * deviceSize.height,
              color: bannerColor,
            ),
          ),
          SingleChildScrollView(
            child: SizedBox(
              height: deviceSize.height,
              width: deviceSize.width,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  // lamaral:a11y:login-top-gap — less air above the logo with large text, so the form keeps room.
                  SizedBox(height: (bigText ? 0.05 : 0.15) * deviceSize.height),
                  // lamaral:identity:logo-login — the app icon's runic heart, on its own black tile so it reads
                  // on the crimson banner too.
                  const ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(26)),
                    child: Image(
                      image: AssetImage('assets/images/freya-heart.png'),
                      width: 112,
                      height: 112,
                      excludeFromSemantics: true, // the title below already reads "Freya"
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 20.0),
                    // lamaral:a11y:login-title — full-strength colour (the 70 % white was 3.4:1 on crimson) and no
                    // fixed side padding, so large text scales the word down instead of breaking it (audit A-002).
                    padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 24.0),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Freya', // lamaral:identity:name-login
                        style: TextStyle(
                          color: onBannerColor,
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: 0.025 * deviceSize.height),
                  const Flexible(child: AuthCard()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
