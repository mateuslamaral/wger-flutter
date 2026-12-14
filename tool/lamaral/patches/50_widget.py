"""50_widget: the iOS 17 Home Screen widget "Freya: treino de hoje" (health runbooks/freya-widget-PLAN.md §9).

Applied only while widget=on (G skips an off file; no self-guards here, convention 10).
W1/W2 give Runner and the WgerRestWidget extension the App Group `group.org.lamaral.wger` (the widget's only data
path is one JSON file in that group container); W3–W7 append the Swift snippets at EOF (patchlib writes the
begin/end markers; snippets carry none, convention 6). Post-asserts (plutil, PlistBuddy, the 6/3 pbxproj counts,
the tagged lines) run in tool/lamaral/checks/widget.sh on the written tree: patchlib edits are one in-memory
transaction, so they cannot be checked from here.
"""
from pathlib import Path

from patchlib import PBXPROJ, PatchError, append_file, insert_before

SW = 'swift/widget'
EXT_ENTITLEMENTS = '../tool/lamaral/ios/FreyaRestWidget.entitlements'  # relative to SRCROOT (= ios/)

# Pre-assert (plan §9): exactly Runner's 3 CODE_SIGN_ENTITLEMENTS lines exist before we add the extension's 3. If
# upstream or #1409 ever gives the extension its own entitlements, re-plan instead of stacking a second setting.
# Lines carrying our own marker are not counted: `targets` / `markers` also run on an already patched tree.
_pbx = Path(__file__).resolve().parents[3] / PBXPROJ
if _pbx.is_file():
    _txt = _pbx.read_text(encoding='utf-8')
    _n = _txt.count('CODE_SIGN_ENTITLEMENTS = ') - _txt.count('/* lamaral:widget:ext-entitlements */')
    if _n != 3:
        raise PatchError(f'{PBXPROJ}: expected 3 × CODE_SIGN_ENTITLEMENTS before 50_widget (Runner only), found {_n}')

# W1: Runner joins the App Group
insert_before('ios/Runner/Runner.entitlements',
              '</dict>\n</plist>',
              '\t<!-- lamaral:widget:group-runner -->\n'
              '\t<key>com.apple.security.application-groups</key>\n'
              '\t<array>\n'
              '\t\t<string>group.org.lamaral.wger</string>\n'
              '\t</array>\n',
              'lamaral:widget:group-runner', count=1)

# W2: the extension gets an entitlements file (it has none upstream), once per build configuration (Debug, Release,
# Profile) ⇒ the marker occurs 3 times (convention 7)
insert_before(PBXPROJ,
              '\t\t\t\tINFOPLIST_FILE = RestActivity/Info.plist;\n',
              f'\t\t\t\tCODE_SIGN_ENTITLEMENTS = {EXT_ENTITLEMENTS}; /* lamaral:widget:ext-entitlements */\n',
              'lamaral:widget:ext-entitlements', count=3)

# W3: constants, the snapshot mirror and the "Mostrar peso" intent (Runner + extension)
append_file('ios/RestActivity/RestAttributes.swift', f'{SW}/freya_widget_shared.swift', 'lamaral:widget:shared',
            require_imports={'Foundation'})
# W4: the App Group file + WidgetCenter (Runner)
append_file('ios/RestActivity/RestActivityPlugin.swift', f'{SW}/freya_widget_store.swift', 'lamaral:widget:store',
            require_imports={'UIKit'})
# W5: the Flutter channel glue (Runner)
append_file('ios/RestActivity/RestActivityPlugin.swift', f'{SW}/freya_widget_plugin.swift', 'lamaral:widget:plugin',
            require_imports={'Flutter'})
# W6: the Foundation-only timeline logic (extension; host-tested by checks/widget.sh)
append_file('ios/RestActivity/RestWidget.swift', f'{SW}/freya_widget_logic.swift', 'lamaral:widget:logic',
            require_imports={'SwiftUI'})
# W7: provider, views, the widget and FreyaTodayWidgets.all (extension)
append_file('ios/RestActivity/RestWidget.swift', f'{SW}/freya_today_widget.swift', 'lamaral:widget:ext',
            require_imports={'SwiftUI', 'WidgetKit'})
