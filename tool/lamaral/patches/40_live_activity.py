"""40_live_activity: the whole-workout Live Activity's Swift (health runbooks/freya-live-activity-PLAN.md §10).

Four EOF appends, no edit of any upstream line, no marker text in the snippets (patchlib writes begin/end), each
host's frameworks proven with require_imports. No self-guard (convention 10): G skips this file when
live_activity=off. The 2 registration lines are tagged lines in G's freya_plugins.swift / freya_widgets.swift.
"""
from patchlib import append_file

SW = 'swift/live_activity'

# Wire model + pure sync/end rules (Foundation only; both targets; also built by the macOS logic harness)
append_file('ios/RestActivity/RestAttributes.swift', f'{SW}/model.swift', 'lamaral:live_activity:model',
            require_imports={'Foundation'})
# FreyaWorkoutAttributes (both targets)
append_file('ios/RestActivity/RestAttributes.swift', f'{SW}/attributes.swift', 'lamaral:live_activity:attributes',
            require_imports={'ActivityKit', 'Foundation'})
# FreyaWorkoutActivityPlugin (Runner)
append_file('ios/RestActivity/RestActivityPlugin.swift', f'{SW}/plugin.swift', 'lamaral:live_activity:plugin',
            require_imports={'ActivityKit', 'Flutter', 'UIKit'})
# FreyaWorkoutWidget + views + previews (extension)
append_file('ios/RestActivity/RestWidget.swift', f'{SW}/widget.swift', 'lamaral:live_activity:widget',
            require_imports={'ActivityKit', 'SwiftUI', 'WidgetKit'})
