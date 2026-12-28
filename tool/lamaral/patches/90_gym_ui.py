"""90_gym_ui: Freya direction A "neon runic" gym UI (health runbooks/freya-direction-A-PLAN.md), gym build 2026-12-29.

Applied only while gym_ui=on (G skips an off file; no self-guards here, convention 10). The Dart side lives in
lib/lamaral/gym_ui: the theme (FreyaAppShell wraps the app when the feature is on) and the log and rest pages. Here:
U1 one hook in upstream gym_mode.dart that asks freyaGymPage() first (null = upstream page), and U2 VoiceOver names
and a 44 pt hit area on upstream's gym navigation (accessibility audit A-006/A-007).
Post-asserts run in tool/lamaral/checks/gym_ui.sh on the written tree.
"""
from patchlib import insert_before, replace

GYM = 'lib/features/routines/widgets/gym_mode/gym_mode.dart'
NAV = 'lib/features/routines/widgets/gym_mode/navigation.dart'

# U1 — Freya's log and rest pages replace upstream's; every other page type stays upstream's
insert_before(GYM, "import 'exercise_overview.dart';\n",
              "import 'package:wger/lamaral/gym_ui/freya_gym.dart'; // lamaral:gym_ui:import\n\n",
              'lamaral:gym_ui:import')
insert_before(GYM, "        if (slotPage.type == SlotPageType.exerciseOverview) {\n",
              "        // lamaral:gym_ui:pages Freya log/rest pages (lib/lamaral/gym_ui)\n"
              "        final freyaPage = freyaGymPage(_controller, slotPage);\n"
              "        if (freyaPage != null) {\n"
              "          out.add(freyaPage);\n"
              "          continue;\n"
              "        }\n\n",
              'lamaral:gym_ui:pages')

# U2 — names for the icon buttons, and the progress bar as a named button with a 44 pt hit area
for anchor, label, mk in (
    ("          icon: const Icon(Icons.close),\n", 'Fechar', 'close'),
    ("          icon: const Icon(Icons.menu),\n", 'Menu do treino', 'menu'),
    ("            icon: const Icon(Icons.chevron_left),\n", 'Anterior', 'prev'),
    ("            icon: const Icon(Icons.chevron_right),\n", 'Próximo', 'next'),
):
    indent = anchor[:len(anchor) - len(anchor.lstrip())]
    insert_before(NAV, anchor, f"{indent}tooltip: '{label}', // lamaral:gym_ui:nav-{mk}\n", f'lamaral:gym_ui:nav-{mk}')

replace(NAV,
        "          child: GestureDetector(\n"
        "            onTap: () => showDialog(\n"
        "              context: context,\n"
        "              builder: (ctx) => const WorkoutMenuDialog(initialIndex: 1),\n"
        "            ),\n"
        "            child: Padding(\n"
        "              padding: const EdgeInsets.symmetric(vertical: 15),\n"
        "              child: LinearProgressIndicator(\n"
        "                minHeight: 3,\n"
        "                value: gymState.ratioCompleted,\n"
        "              ),\n"
        "            ),\n"
        "          ),\n",
        "          // lamaral:gym_ui:progress — a named button with a 44 pt hit area (audit A-006/A-007).\n"
        "          child: Semantics(\n"
        "            button: true,\n"
        "            label: 'Progresso do treino. Abrir a lista de exercícios',\n"
        "            value: '${(gymState.ratioCompleted * 100).round()} %',\n"
        "            excludeSemantics: true,\n"
        "            child: GestureDetector(\n"
        "              behavior: HitTestBehavior.opaque,\n"
        "              onTap: () => showDialog(\n"
        "                context: context,\n"
        "                builder: (ctx) => const WorkoutMenuDialog(initialIndex: 1),\n"
        "              ),\n"
        "              child: Padding(\n"
        "                padding: const EdgeInsets.symmetric(vertical: 20.5),\n"
        "                child: LinearProgressIndicator(\n"
        "                  minHeight: 3,\n"
        "                  value: gymState.ratioCompleted,\n"
        "                ),\n"
        "              ),\n"
        "            ),\n"
        "          ),\n",
        'lamaral:gym_ui:progress')

# U3 — the exercise overview page (the first page of each exercise in gym mode) at 2x/3x text: the category and
# equipment chips wrap instead of overflowing, and the muscle legend's label may shrink (test/lamaral/gym_ui).
CHIPS = 'lib/features/exercises/widgets/detail/category_equipment_row.dart'
MUSCLES = 'lib/features/exercises/widgets/exercises.dart'
replace(CHIPS,
        "    return Row(\n      children: [\n        Padding(\n",
        "    // lamaral:gym_ui:chips-wrap — wraps at large text sizes\n"
        "    return Wrap(\n      runSpacing: 4,\n      children: [\n        Padding(\n",
        'lamaral:gym_ui:chips-wrap')
replace(MUSCLES,
        "        const SizedBox(width: 2),\n"
        "        Text(\n"
        "          main\n"
        "              ? AppLocalizations.of(context).muscles\n"
        "              : AppLocalizations.of(context).musclesSecondary,\n"
        "          style: const TextStyle(fontWeight: FontWeight.bold),\n"
        "        ),\n",
        "        const SizedBox(width: 2),\n"
        "        // lamaral:gym_ui:muscle-label — may shrink at large text sizes\n"
        "        Flexible(\n"
        "          child: Text(\n"
        "            main\n"
        "                ? AppLocalizations.of(context).muscles\n"
        "                : AppLocalizations.of(context).musclesSecondary,\n"
        "            style: const TextStyle(fontWeight: FontWeight.bold),\n"
        "          ),\n"
        "        ),\n",
        'lamaral:gym_ui:muscle-label')
