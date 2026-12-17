"""80_watch: the Apple Watch link on the phone (health runbooks/freya-watch-complications-PLAN.md v5, §3.3, §5).

Applied only while watch=on (G skips an off file; no self-guards here, convention 10). The watch app itself is a
separate xcodegen project (tool/lamaral/watch/) archived by release.sh and injected into Runner.app/Watch/ (S1 path
(a)), so no pbxproj edit is needed here. This file appends the inbox writer and the WCSession bridge + channel
`org.lamaral.freya/watch` to Runner; hook H8 (20_hooks) activates the bridge in didFinishLaunching.
Runner already has the HealthKit entitlement (Apple Health sync), which HKHealthStore.startWatchApp needs.
Post-asserts run in tool/lamaral/checks/watch.sh on the written tree.
"""
from patchlib import append_file

PLUGIN = 'ios/RestActivity/RestActivityPlugin.swift'

# WA1 — inbox writer (Foundation only; host-tested)
append_file(PLUGIN, 'swift/watch/freya_watch_inbox.swift', 'lamaral:watch:inbox', require_imports={'UIKit'})
# WA2 — WCSession bridge + Flutter channel
append_file(PLUGIN, 'swift/watch/freya_watch_plugin.swift', 'lamaral:watch:plugin', require_imports={'Flutter'})
# WA3 — the Shortcuts action for the arrival automation (stage 2, §4; W-F7: no parameters, fixed results)
append_file(PLUGIN, 'swift/watch/freya_watch_intent.swift', 'lamaral:watch:intent', require_imports={'Flutter'})
