"""70_app_lock: "Bloquear com Face ID" (health runbooks/freya-login-passkey-PLAN.md §8.2, stage S5).

Applied only while app_lock=on (G skips an off file; no self-guards here, convention 10). The Dart side lives in
lib/lamaral/app_lock and mounts through hook H7 (FreyaAppShell, 20_hooks.py) and H6 (settings tile); this file adds
the Face ID usage string and the native channel `org.lamaral.freya/app_lock` (cover + LocalAuthentication).
The setting is off by default; nothing locks until the user turns it on.
Post-asserts run in tool/lamaral/checks/app_lock.sh on the written tree.
"""
from patchlib import append_file, insert_before

PLIST = 'ios/Runner/Info.plist'
PLUGIN = 'ios/RestActivity/RestActivityPlugin.swift'

# A1 — Face ID usage string (required before LAContext may use Face ID; PT-BR, the family's language)
insert_before(PLIST, '\t\t<key>NSCameraUsageDescription</key>\n',
              '\t\t<!-- lamaral:app_lock:faceid-usage -->\n'
              '\t\t<key>NSFaceIDUsageDescription</key>\n'
              '\t\t<string>O Freya usa o Face ID para desbloquear o app e proteger seus dados de saúde.</string>\n',
              'lamaral:app_lock:faceid-usage')

# A2/A3 — the cover state machine (Foundation only, host-tested) and the plugin
append_file(PLUGIN, 'swift/app_lock/freya_app_lock_logic.swift', 'lamaral:app_lock:logic')
append_file(PLUGIN, 'swift/app_lock/freya_app_lock_plugin.swift', 'lamaral:app_lock:plugin',
            require_imports={'Flutter', 'UIKit'})
