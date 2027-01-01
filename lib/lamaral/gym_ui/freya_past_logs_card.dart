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

// Gym mode's "Última vez" card, shared by gym mode's log page and the follower's set page (the watch leads) so the two
// can't drift apart: the last earlier workout's set, opened into the list; a tap copies a set's numbers ([onCopy]).

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/features/routines/models/log.dart';
import 'package:wger/l10n/generated/app_localizations.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/freya_gym.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';
import 'package:wger/lamaral/gym_ui/toast.dart';

class FreyaPastLogsCard extends StatefulWidget {
  const FreyaPastLogsCard({super.key, required this.logs, required this.onCopy});

  /// This exercise's sets in this routine, newest first.
  final List<Log> logs;

  /// A tapped set: its numbers go into the set on screen. Null: the sets can't be tapped.
  final void Function(Log log)? onCopy;

  @override
  State<FreyaPastLogsCard> createState() => _FreyaPastLogsCardState();
}

class _FreyaPastLogsCardState extends State<FreyaPastLogsCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final logs = widget.logs;
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    // "Última vez" = the last earlier workout: today's sets are the ones being logged now.
    final today = DateUtils.dateOnly(clock.now());
    final earlier = logs.where((l) => DateUtils.dateOnly(l.date).isBefore(today)).toList();
    if (logs.isEmpty) {
      return const SizedBox.shrink();
    }
    final last = earlier.isEmpty ? null : earlier.first;
    final when = last == null ? t.today : freyaShortAgo(context, last.date);
    final whenSpoken = last == null ? t.today : freyaAgo(context, last.date);
    return FreyaChamferCard(
      padding: EdgeInsets.zero,
      cut: freyaCutSmall,
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  FreyaIcon(
                    Icons.history_rounded,
                    semanticLabel: last == null ? t.lastSet : t.lastTimeTitle,
                    color: c.secondaryLabel,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    // Only today's sets so far: the last of them, and the list stays so a set can be copied.
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: _logText(context, last ?? logs.first),
                            style: freyaNumberStyle(text.bodyLarge!.fontSize!, color: c.label),
                          ),
                          TextSpan(
                            text: ' · $when',
                            semanticsLabel: ', $whenSpoken',
                            style: TextStyle(color: c.secondaryLabel),
                          ),
                        ],
                      ),
                      style: text.bodyLarge,
                    ),
                  ),
                  FreyaIcon(
                    _open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                    color: c.secondaryLabel,
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            for (final l in logs) ...[
              Divider(indent: 16, color: c.separator),
              ListTile(
                key: ValueKey('freya-past-log-${l.id}'),
                // Side by side while there is room, else the date below
                title: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    Text(_logText(context, l)),
                    if (!DateUtils.isSameDay(l.date, clock.now()))
                      Text(
                        freyaShortAgo(context, l.date),
                        semanticsLabel: freyaAgo(context, l.date),
                        style: text.bodyMedium!.copyWith(color: c.secondaryLabel),
                      ),
                  ],
                ),
                onTap: widget.onCopy == null
                    ? null
                    : () {
                        widget.onCopy!(l);
                        ScaffoldMessenger.of(context).hideCurrentSnackBar();
                        showFreyaToast(
                          context,
                          AppLocalizations.of(context).dataCopied,
                          worked: true,
                        );
                      },
              ),
            ],
        ],
      ),
    );
  }
}

/// "10 × 60 kg (1,5 RiR)": a past log the pt_BR way (upstream's repText prints "1.5").
String _logText(BuildContext context, Log l) {
  final set =
      freyaSetText(
        context,
        l.repetitions,
        l.weight,
        l.weightUnitObj?.name,
        repUnit: freyaRepUnit(l.repetitionsUnitObj),
      ) ??
      '–';
  return l.rir == null ? set : '$set (${freyaNum(context, l.rir!)}\u00A0${FreyaTexts.rir})';
}
