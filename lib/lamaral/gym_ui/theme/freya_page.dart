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
// The page of a title and cards that nutrition and the body share.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:wger/core/form_screen.dart';
import 'package:wger/core/material.dart';
import 'package:wger/core/wide_screen_wrapper.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';

/// A title, its buttons and cards below each other; [bottom] stays in reach of the thumb.
class FreyaPage extends StatelessWidget {
  const FreyaPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.bottom,
    this.longTitle = false,
  });

  final String title;

  /// The title stands large above the cards, on as many lines as it needs: a name someone gave, not a page's.
  final bool longTitle;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final bottom = this.bottom;
    return Scaffold(
      appBar: AppBar(
        title: longTitle ? null : Text(title),
        actions: [...actions, const SizedBox(width: 4)],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: WidescreenWrapper(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              8,
              16,
              bottom == null ? 24 + MediaQuery.paddingOf(context).bottom : 8,
            ),
            children: [
              if (longTitle)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: freyaHeroStyle(context),
                      textScaler: freyaTitleScaler(context),
                    ),
                  ),
                ),
              ...children,
            ],
          ),
        ),
      ),
      // Here a toast stays above it
      bottomNavigationBar: bottom == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                // A button alone would take all the height it may have
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: MATERIAL_MD_BREAKPOINT),
                      child: bottom,
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// A button of the title bar.
class FreyaBarButton extends StatelessWidget {
  const FreyaBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: FreyaIcon(icon, size: 24, max: 1.3),
  );
}

void freyaOpenForm(BuildContext context, String title, Widget form, {bool list = false}) =>
    unawaited(
      Navigator.pushNamed(
        context,
        FormScreen.routeName,
        arguments: FormScreenArguments(title, hasListView: list, form),
      ),
    );

/// A "…" with an icon before each of its choices.
Widget freyaMenu<T>({
  required String label,
  required List<(T, IconData, String)> items,
  required void Function(T) onSelected,
}) => PopupMenuButton<T>(
  tooltip: label,
  icon: const FreyaIcon(Icons.more_horiz_rounded, size: 24, max: 1.3),
  onSelected: onSelected,
  itemBuilder: (_) => [
    for (final (value, icon, text) in items)
      PopupMenuItem(
        value: value,
        child: Row(
          children: [
            FreyaIcon(icon, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
  ],
);

/// The fields of one of upstream's forms, with room between them.
List<Widget> freyaFormGaps(List<Widget> fields) => [
  for (final (i, field) in fields.indexed)
    Padding(
      padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
      child: field,
    ),
];
