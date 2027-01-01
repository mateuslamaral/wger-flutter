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
// An exercise: its picture, how to do it, its muscles and its variations. The videos and the two
// figures are upstream's.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/consts.dart';
import 'package:wger/core/i18n.dart';
import 'package:wger/features/exercises/models/exercise.dart';
import 'package:wger/features/exercises/models/image.dart';
import 'package:wger/features/exercises/models/muscle.dart';
import 'package:wger/features/exercises/providers/exercises_notifier.dart';
import 'package:wger/features/exercises/screens/exercise_screen.dart';
import 'package:wger/features/exercises/widgets/detail/videos_section.dart';
import 'package:wger/features/exercises/widgets/exercises.dart';
import 'package:wger/features/exercises/widgets/images.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

class FreyaExercisePage extends ConsumerWidget {
  const FreyaExercisePage(this.exercise, {super.key});

  final Exercise exercise;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final own = exercise.getTranslation(Localizations.localeOf(context).languageCode);
    final group = exercise.variationGroup;
    final variations = group == null
        ? const <Exercise>[]
        : (ref
                  .watch(exercisesProvider)
                  .value
                  ?.findByVariationGroup(
                    group,
                    exerciseIdToExclude: exercise.id,
                  ) ??
              const <Exercise>[]);
    return FreyaPage(
      title: own.name,
      longTitle: true,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(_kind(context, exercise), style: text.bodyLarge),
              if (own.aliases.isNotEmpty)
                Text(
                  '${t.alsoCalled}${own.aliases.map((a) => a.alias).join(', ')}',
                  style: quiet,
                ),
            ],
          ),
        ),
        VideosSection(exercise: exercise),
        if (exercise.images.isNotEmpty) _Pictures(exercise.images, name: own.name),
        if (own.description.isNotEmpty)
          _Card(
            title: t.howTo,
            children: [HtmlWidget(own.description, textStyle: text.bodyLarge)],
          ),
        if (own.notes.isNotEmpty)
          _Card(
            title: t.notes,
            children: [
              for (final note in own.notes) Text(note.comment, style: text.bodyLarge),
            ],
          ),
        if (exercise.muscles.isNotEmpty || exercise.musclesSecondary.isNotEmpty)
          _Card(
            title: t.muscles,
            children: [
              // The names below say what the figures show
              ExcludeSemantics(
                child: MuscleRowWidget(
                  muscles: exercise.muscles,
                  musclesSecondary: exercise.musclesSecondary,
                ),
              ),
              const SizedBox(height: 4),
              if (exercise.muscles.isNotEmpty)
                _Muscles(t.mainMuscles, exercise.muscles, COLOR_MAIN_MUSCLES),
              if (exercise.musclesSecondary.isNotEmpty)
                _Muscles(t.otherMuscles, exercise.musclesSecondary, COLOR_SECONDARY_MUSCLES),
            ],
          ),
        if (variations.isNotEmpty)
          _Card(
            title: t.variations,
            children: [
              for (final (i, v) in variations.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 1, color: c.separator),
                FreyaLinkRow(
                  title: v.getTranslation(Localizations.localeOf(context).languageCode).name,
                  note: _kind(context, v),
                  style: text.bodyLarge,
                  onTap: () => unawaited(
                    Navigator.of(context).pushNamed(ExerciseDetailScreen.routeName, arguments: v),
                  ),
                ),
              ],
            ],
          ),
      ],
    );
  }
}

/// The pictures, one at a time.
class _Pictures extends StatefulWidget {
  const _Pictures(this.images, {required this.name});

  final List<ExerciseImage> images;
  final String name;

  @override
  State<_Pictures> createState() => _PicturesState();
}

class _PicturesState extends State<_Pictures> {
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final images = widget.images;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          SizedBox(
            height: 220,
            child: PageView.builder(
              itemCount: images.length,
              onPageChanged: (page) => setState(() => _page = page),
              itemBuilder: (context, i) => Semantics(
                image: images.length > 1,
                // A single one shows what the page's name says
                label: images.length == 1
                    ? null
                    : FreyaTexts.of(context).pictureOf(widget.name, i + 1, images.length),
                excludeSemantics: true,
                child: DecoratedBox(
                  // Black lines on nothing: in the dark they need paper under them
                  decoration: BoxDecoration(
                    color: images[i].style == ExerciseImageStyle.lineArt ? Colors.white : null,
                    borderRadius: const BorderRadius.all(Radius.circular(14)),
                  ),
                  child: ExerciseImageWidget(image: images[i], height: 220),
                ),
              ),
            ),
          ),
          if (images.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 8,
                children: [
                  for (var i = 0; i < images.length; i++)
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == _page ? c.accentBright : c.fill,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "Peito · Banco, Haltere".
String _kind(BuildContext context, Exercise exercise) => [
  getServerStringTranslation(exercise.category.name, context),
  if (exercise.equipment.isNotEmpty)
    exercise.equipment.map((e) => getServerStringTranslation(e.name, context)).join(', '),
].join(' · ');

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FreyaDashCard(
    children: [
      Semantics(
        header: true,
        child: Text(title, style: Theme.of(context).textTheme.titleMedium),
      ),
      const SizedBox(height: 8),
      ...children,
    ],
  );
}

/// "◆ Principais: Peito" in the colour the figures have.
class _Muscles extends StatelessWidget {
  const _Muscles(this.title, this.muscles, this.color);

  final String title;
  final List<Muscle> muscles;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: FreyaSetIcon(color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: '$title: ',
                  style: TextStyle(color: FreyaColors.of(context).secondaryLabel),
                ),
                TextSpan(
                  // The everyday name; the Latin one where there is no other
                  text: muscles
                      .map(
                        (m) => m.nameEn.isEmpty
                            ? m.name
                            : getServerStringTranslation(m.nameEn, context),
                      )
                      .join(', '),
                ),
              ],
            ),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
      ],
    ),
  );
}
