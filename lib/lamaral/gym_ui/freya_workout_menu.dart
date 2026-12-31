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

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/providers/gym_state.dart';
import 'package:wger/features/routines/providers/gym_state_notifier.dart';
import 'package:wger/features/routines/widgets/gym_mode/workout_menu.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/freya_log_page.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

/// The workout menu in place of upstream's two tabs: one list of the exercises (a tap goes there) with their sets and a
/// swap button, one button to add an exercise at the end, and the way out.
class FreyaWorkoutMenu extends ConsumerStatefulWidget {
  const FreyaWorkoutMenu({super.key, required this.canEnd});

  /// Whether it offers to end the workout.
  final bool canEnd;

  @override
  ConsumerState<FreyaWorkoutMenu> createState() => _FreyaWorkoutMenuState();
}

class _FreyaWorkoutMenuState extends ConsumerState<FreyaWorkoutMenu> {
  /// The exercise being swapped; [_adding]: a new one is being picked. Never both.
  String? _swapping;
  bool _adding = false;

  /// What opened, once it is there: below the last exercise it would stay out of sight.
  final _opened = GlobalKey();

  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_opened.currentContext case final context?) {
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 200),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
  });

  void _go(int page) {
    ref.read(gymStateProvider.notifier).goTo(page);
    Navigator.of(context).pop();
  }

  /// A new exercise is in, [before] are all the pages there were, empty slots too. Added from the end page, it took that page's place: it is
  /// opened, or its page would keep the form of the last set and save over it. On the way there it only waits its turn.
  void _added(List<PageEntry> before) {
    setState(() => _adding = false);
    final keys = {for (final p in before) p.key};
    final gym = ref.read(gymStateProvider);
    final page = gym.pages.firstWhereOrNull(
      (p) => p.type == PageType.set && !keys.contains(p.key),
    );
    if (page != null && page.pageIndex <= gym.currentPage) {
      _go(page.pageIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final t = FreyaTexts.of(context);
    final gym = ref.watch(gymStateProvider);
    final pages = gym.pages.where((p) => p.type == PageType.set && p.exercises.isNotEmpty).toList();
    final big = freyaBigText(context);

    final close = FreyaIconTile(
      icon: Icons.keyboard_arrow_down_rounded,
      label: t.close,
      onPressed: () => Navigator.of(context).pop(),
    );
    final finish = widget.canEnd
        ? FreyaSecondaryButton(
            icon: Icons.sports_score_rounded,
            label: t.finish,
            onPressed: () => _go(freyaGymEndPageIndex(gym)),
          )
        : null;

    // Large text and a keyboard leave the list no room: the buttons then come after it
    final below = big && MediaQuery.viewInsetsOf(context).bottom > 0;
    final buttons = [
      const SizedBox(height: 10),
      if (big) ...[
        ?finish,
        const SizedBox(height: 12),
        close,
      ] else
        Row(
          spacing: 12,
          children: [
            close,
            if (finish != null) Expanded(child: finish),
          ],
        ),
    ];

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      backgroundColor: c.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, page) in pages.indexed) ...[
                      if (i > 0) Divider(height: 1, color: c.separator),
                      _exercise(gym, page),
                      if (_swapping == page.key)
                        ExerciseSwapWidget(
                          page.key,
                          key: _opened,
                          onDone: () => setState(() => _swapping = null),
                        ),
                    ],
                    if (pages.lastOrNull case final last?) ...[
                      const SizedBox(height: 10),
                      FreyaSecondaryButton(
                        icon: Icons.add_rounded,
                        label: t.exercise,
                        spoken: t.addExercise,
                        onPressed: () {
                          setState(() {
                            _adding = !_adding;
                            _swapping = null;
                          });
                          _show();
                        },
                      ),
                      if (_adding)
                        ExerciseAddWidget(
                          last.key,
                          key: _opened,
                          onDone: () => _added(gym.pages),
                        ),
                    ],
                    if (below) ...buttons,
                  ],
                ),
              ),
            ),
            if (!below) ...buttons,
          ],
        ),
      ),
    );
  }

  Widget _exercise(GymModeState gym, PageEntry page) {
    final t = FreyaTexts.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final sets = page.slotPages.where((s) => s.type == SlotPageType.log).toList();
    final names = page.exercises.map((e) => e.getTranslation(lang).name).toList();
    final name = Semantics(
      container: true,
      button: true,
      label: [
        t.goTo(names.join(', ')),
        t.setsDone(sets.where((s) => gym.progressOf(s.key).done).length, sets.length),
      ].join('. '),
      excludeSemantics: true,
      onTap: () => _go(page.pageIndex),
      child: InkWell(
        onTap: () => _go(page.pageIndex),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(names.join('\n'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final s in sets)
                    FreyaSetDot(
                      done: gym.progressOf(s.key).done,
                      current: gym.currentPage == s.pageIndex,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    // Swapped once every set is done, the exercise done would be lost
    if (gym.allLogsDone(page)) {
      return name;
    }
    final swap = FreyaSquareButton(
      icon: Icons.swap_horiz_rounded,
      tooltip: '${t.swapExercise}: ${names.join(', ')}',
      onPressed: () {
        setState(() {
          _swapping = _swapping == page.key ? null : page.key;
          _adding = false;
        });
        _show();
      },
    );
    return freyaBigText(context)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              name,
              Align(
                alignment: Alignment.centerRight,
                child: Padding(padding: const EdgeInsets.only(bottom: 12), child: swap),
              ),
            ],
          )
        : Row(
            children: [
              Expanded(child: name),
              const SizedBox(width: 12),
              swap,
            ],
          );
  }
}
