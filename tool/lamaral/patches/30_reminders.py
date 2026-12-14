"""30_reminders: feature-private anchors only (health runbooks/freya-reminders-PLAN.md §12).

Applied only while reminders=on (G skips an off file; no self-guards here, convention 10).
Exactly 2 edits in 1 file, each marker once. Both anchors are quoted from pristine HEAD and end in a newline.
"""
from patchlib import insert_after, replace

DASH = 'lib/core/dashboard.dart'

# The banner widget import, on its own line after the last import ('l10n' < 'lamaral' for directives_ordering)
insert_after(DASH,
             "import 'package:wger/l10n/generated/app_localizations.dart';\n",
             "import 'package:wger/lamaral/reminders/ui/missed_day_banner.dart'; // lamaral:reminders:dash-import\n",
             'lamaral:reminders:dash-import', count=1)

# The missed-day banner above the dashboard routines card (null banner = the card alone)
replace(DASH,
        "        return const DashboardRoutineWidget();\n",
        "        // lamaral:reminders:dash-banner\n"
        "        return const FreyaMissedDayBanner(child: DashboardRoutineWidget());\n",
        'lamaral:reminders:dash-banner', count=1)
