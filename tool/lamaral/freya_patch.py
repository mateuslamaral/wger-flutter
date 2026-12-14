#!/usr/bin/env python3
"""Build-time "Freya" patch on top of upstream wger (never committed, re-run after every rebase).

Each edit states how many times its anchor must match; if upstream moves the code, the script fails
loudly instead of silently building an unpatched app. Idempotent: an already-patched file is detected
by its replacement text.

What it does (plan: health repo runbooks/wger-app-fork-IMPLEMENTATION.md, "Freya adjustments"):
- Login: our server is the default, so the server picker stays hidden (still reachable under Advanced);
  the "New to wger? Register" switch is hidden (no public signup on health.lamaral.org).
- Naming: user-visible app name "wger" -> "Freya" (task switcher, login header, About, licenses page
  title, PT/EN strings). Attribution to the wger project is kept (About text, licenses legalese) as
  AGPL and honesty require.
- Not renamed on purpose: bundle id (fixed by the App Store record), the wger:// login link (the server
  hands the token back through it), method-channel names (internal).
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SERVER = 'https://health.lamaral.org'
NAME = 'Freya'

failures = []


def edit(path, old, new, count=1):
    p = ROOT / path
    s = p.read_text()
    if new in s:
        return  # already applied (also covers insertions, where old is a prefix of new)
    n = s.count(old)
    if n != count:
        failures.append(f'{path}: expected {count} x {old!r}, found {n}')
        return
    p.write_text(s.replace(old, new))


def arb(lang, values):
    """Replace whole values of the given keys, keeping the file's formatting."""
    path = f'lib/l10n/app_{lang}.arb'
    p = ROOT / path
    s = p.read_text()
    data = json.loads(s)
    for key, new in values.items():
        if key not in data:
            failures.append(f'{path}: key {key} missing')
            continue
        old_line = f'"{key}": {json.dumps(data[key], ensure_ascii=False)}'
        new_line = f'"{key}": {json.dumps(new, ensure_ascii=False)}'
        if old_line == new_line:
            continue
        if s.count(old_line) != 1:
            failures.append(f'{path}: cannot locate value of {key}')
            continue
        s = s.replace(old_line, new_line)
    p.write_text(s)
    json.loads(s)  # still valid JSON


# --- Login: default server = ours --------------------------------------------------------------
edit('lib/core/consts.dart',
     "const DEFAULT_SERVER_PROD = 'https://wger.de';",
     f"const DEFAULT_SERVER_PROD = '{SERVER}'; // lamaral: Freya talks only to our server")
# Bug-report category: don't label our server as wger.de.
edit('lib/powersync/sync_diagnostics.dart',
     "DEFAULT_SERVER_PROD => 'wger.de',",
     "DEFAULT_SERVER_PROD => 'self-hosted',")
# Hide the register switch (collection-if on a const, so the analyzer sees no dead code).
edit('lib/core/consts.dart',
     "const MIN_SERVER_VERSION = '2.7';",
     "const MIN_SERVER_VERSION = '2.7';\n\n/// lamaral: accounts are created by the admin; no public signup on our server.\n"
     "const SHOW_REGISTER_LINK = bool.fromEnvironment('SHOW_REGISTER_LINK');")
edit('lib/features/auth/widgets/auth_card.dart',
     "                  AuthModeSwitchLink(",
     "                  if (SHOW_REGISTER_LINK)\n                  AuthModeSwitchLink(")

# --- Naming ------------------------------------------------------------------------------------
edit('lib/main.dart', "title: 'wger',", f"title: '{NAME}',")
edit('lib/features/auth/screens/auth_screen.dart', "                      'wger',", f"                      '{NAME}',")
edit('lib/core/widgets/about.dart', "                        'wger',", f"                        '{NAME}',")
edit('lib/core/widgets/about.dart', "applicationName: 'wger',", f"applicationName: '{NAME} (wger)',")

arb('pt_BR', {
    'customServerUrl': 'URL do servidor',
    'aboutDescription': 'Freya é a versão da família do wger, um projeto colaborativo de código aberto feito por '
                        'entusiastas do fitness de todo o mundo. Obrigado, wger!',
    'productNotFoundDescription': 'O produto com o código de barras escaneado {barcode} não foi encontrado no banco de dados',
    'refreshTokenHelperText': 'Gere um token de atualização JWT no site da Freya e cole-o aqui. Isso é útil quando seu '
                              'servidor está atrás de um proxy de autenticação ou quando você deseja ignorar o fluxo de '
                              'login normal.',
    'tokenSubtitle': 'Gere um no site da Freya',
    'newToWger': 'É nova(o) na Freya?',
})
arb('pt', {
    'customServerUrl': 'URL do servidor',
    'aboutDescription': 'Freya é a versão da família do wger, um projeto colaborativo de código aberto feito por '
                        'entusiastas do fitness de todo o mundo. Obrigado, wger!',
})
arb('en', {
    'refreshTokenHelperText': 'Generate a JWT refresh token on the Freya website and paste it here. Useful when your '
                              'server sits behind an auth proxy or when you want to skip the regular login flow.',
    'customServerUrl': 'Server URL',
    'tokenSubtitle': 'Generate one on the Freya website',
    'newToWger': 'New to Freya?',
    'aboutDescription': 'Freya is the family build of wger, a collaborative open source project made by fitness '
                        'enthusiasts from around the world. Thank you, wger!',
    'powerSyncUnreachableContent': 'Your Freya server is reachable, but the (separate) service that handles offline '
                                   'sync is not responding. Check that the PowerSync service is running correctly.',
    'productNotFoundDescription': 'The product with the scanned barcode {barcode} was not found in the database',
    'healthSyncNoData': 'No health data was found. Check in {platform} that Freya is allowed to read your data.',
    'calculationUnknown': 'This calculation was set up in a newer version of Freya and cannot be changed here.',
    'calculationEntryInfo': 'This value is calculated by Freya and cannot be edited',
})

if failures:
    print('freya_patch FAILED:\n  ' + '\n  '.join(failures))
    sys.exit(1)
print(f'freya_patch OK: server {SERVER}, name {NAME}, register link hidden')
