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
// The settings: upstream's and the modules' own rows, in cards by subject, Freya's first.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/account/widgets/settings/certs_not_verified.dart';
import 'package:wger/features/account/widgets/settings/data_privacy.dart';
import 'package:wger/features/account/widgets/settings/health_sync.dart';
import 'package:wger/features/account/widgets/settings/image_cache.dart';
import 'package:wger/features/account/widgets/settings/language.dart';
import 'package:wger/features/account/widgets/settings/theme.dart';
import 'package:wger/features/account/widgets/settings/verbose_logging.dart';
import 'package:wger/features/health/providers/health_repository.dart';
import 'package:wger/features/health/providers/health_sync.dart';
import 'package:wger/features/routines/screens/settings_plates_screen.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/settings_section.dart';

class FreyaSettingsPage extends ConsumerStatefulWidget {
  const FreyaSettingsPage({super.key});

  @override
  ConsumerState<FreyaSettingsPage> createState() => _FreyaSettingsPageState();
}

class _FreyaSettingsPageState extends ConsumerState<FreyaSettingsPage> {
  /// Apple Health's row draws nothing where there is none; its card then stays away too.
  bool _health = false;

  @override
  void initState() {
    super.initState();
    unawaited(_lookForHealth());
  }

  Future<void> _lookForHealth() async {
    final availability = await ref.read(healthSyncProvider.notifier).availability();
    if (mounted) {
      setState(() => _health = availability != HealthPlatformAvailability.unsupported);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final i18n = AppLocalizations.of(context);
    return FreyaPage(
      title: i18n.settingsTitle,
      children: [
        // Nothing unless certificates really go unverified
        const SettingsCertsNotVerified(),
        _Card(
          children: [
            const FreyaSettingsSection(),
            ListTile(
              // Wider than the others' signs, at the same size
              leading: const SizedBox(
                width: 24,
                child: FittedBox(child: FreyaIcon(Icons.fitness_center_rounded, max: 1)),
              ),
              title: Text(i18n.selectAvailablePlates),
              onTap: () =>
                  unawaited(Navigator.of(context).pushNamed(ConfigurePlatesScreen.routeName)),
              trailing: const FreyaIcon(Icons.chevron_right_rounded, max: 1),
            ),
          ],
        ),
        _Card(
          title: t.appearance,
          children: const [SettingsLanguage(), SettingsTheme()],
        ),
        // Its own title comes with it
        if (_health) const _Card(children: [HealthSyncSettingsTile()]),
        _Card(
          title: t.privacyAndData,
          children: const [SettingsDataPrivacy(), SettingsImageCache(), SettingsVerboseLogging()],
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FreyaDashCard(
    padding: const EdgeInsets.symmetric(vertical: 6),
    children: [
      if (title case final title?)
        ListTile(
          title: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.headlineSmall),
          ),
        ),
      ...children,
    ],
  );
}
