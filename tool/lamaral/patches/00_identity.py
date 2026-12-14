"""00_identity: the 8 Dart edits that make upstream wger the family build "Freya".

Ported from freya_patch.py (build 05). Anchors are quoted from pristine HEAD and each must match exactly once.
- Login: our server is the default (server picker hidden, still reachable under Advanced); the register switch is
  hidden (no public signup on health.lamaral.org).
- Naming: the user-visible app name "wger" -> "Freya". Attribution to the wger project is kept (About text, licenses
  legalese) as AGPL and honesty require. Not renamed on purpose: bundle id, the wger:// hand-off link, method channels.
The ARB half of the old script lives in 10_l10n_fixes.py.
"""
from patchlib import insert_after, replace

SERVER = 'https://health.lamaral.org'
NAME = 'Freya'

# I1 Login: default server = ours
replace('lib/core/consts.dart',
        "const DEFAULT_SERVER_PROD = 'https://wger.de';",
        f"const DEFAULT_SERVER_PROD = '{SERVER}'; // lamaral:identity:server-default Freya talks only to our server",
        'lamaral:identity:server-default')
# I2 Bug-report category: don't label our server as wger.de
replace('lib/powersync/sync_diagnostics.dart',
        "DEFAULT_SERVER_PROD => 'wger.de',",
        "DEFAULT_SERVER_PROD => 'self-hosted', // lamaral:identity:server-category",
        'lamaral:identity:server-category')
# I3 + I4 Hide the register switch (collection-if on a const, so the analyzer sees no dead code)
insert_after('lib/core/consts.dart',
             "const MIN_SERVER_VERSION = '2.7';\n",
             "\n/// lamaral:identity:register-flag accounts are created by the admin; no public signup on our server.\n"
             "const SHOW_REGISTER_LINK = bool.fromEnvironment('SHOW_REGISTER_LINK');\n",
             'lamaral:identity:register-flag')
replace('lib/features/auth/widgets/auth_card.dart',
        "                  AuthModeSwitchLink(",
        "                  if (SHOW_REGISTER_LINK) // lamaral:identity:register-link\n"
        "                  AuthModeSwitchLink(",
        'lamaral:identity:register-link')
# I5–I8 Naming
replace('lib/main.dart', "title: 'wger',", f"title: '{NAME}', // lamaral:identity:name-title",
        'lamaral:identity:name-title')
replace('lib/features/auth/screens/auth_screen.dart', "                      'wger',",
        f"                      '{NAME}', // lamaral:identity:name-login", 'lamaral:identity:name-login')
replace('lib/core/widgets/about.dart', "                        'wger',",
        f"                        '{NAME}', // lamaral:identity:name-about", 'lamaral:identity:name-about')
replace('lib/core/widgets/about.dart', "applicationName: 'wger',",
        f"applicationName: '{NAME} (wger)', // lamaral:identity:name-licenses", 'lamaral:identity:name-licenses')
