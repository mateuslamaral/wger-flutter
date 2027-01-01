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
// The trophies: those won with their day, then the others with how far they are. Their names come from the server, in
// English only.

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/network/network_provider.dart';
import 'package:wger/features/trophies/models/user_trophy_progression.dart';
import 'package:wger/features/trophies/providers/trophy_notifier.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_dash_parts.dart';
import 'package:wger/lamaral/gym_ui/dashboard/freya_today_card.dart';
import 'package:wger/lamaral/gym_ui/more/freya_more.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_page.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

final _logger = Logger('FreyaTrophiesPage');

class FreyaTrophiesPage extends ConsumerStatefulWidget {
  const FreyaTrophiesPage({super.key});

  @override
  ConsumerState<FreyaTrophiesPage> createState() => _FreyaTrophiesPageState();
}

class _FreyaTrophiesPageState extends ConsumerState<FreyaTrophiesPage> {
  /// Asked, and nothing came. The notifier keeps an error to itself, and every server has trophies.
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!ref.read(networkStatusProvider) ||
        ref.read(trophyStateProvider).trophyProgression.isNotEmpty) {
      return;
    }
    try {
      await ref.read(trophyStateProvider.notifier).fetchAll();
    } catch (e, s) {
      _logger.warning('the trophies did not load', e, s);
    }
    if (mounted) {
      setState(() => _failed = true);
    }
  }

  void _again() {
    setState(() => _failed = false);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final all = ref.watch(trophyStateProvider).trophyProgression;
    final online = ref.watch(networkStatusProvider);
    ref.listen(networkStatusProvider, (_, now) {
      if (now) {
        _again();
      }
    });
    final day = DateTime.utc(1);
    final won = all
        .where((p) => p.isEarned)
        .sorted((a, b) => (b.earnedAt ?? day).compareTo(a.earnedAt ?? day));
    final open = all.where((p) => !p.isEarned).sorted((a, b) => b.progress.compareTo(a.progress));
    return FreyaPage(
      title: t.trophies,
      children: [
        // They come from the server each time and are not kept
        if (all.isEmpty)
          if (!online)
            FreyaNoteCard(sign: Icons.cloud_off_rounded, title: t.offline)
          else if (_failed)
            FreyaNoteCard(
              sign: Icons.emoji_events_outlined,
              title: t.notLoaded,
              titleLabel: t.notLoadedNamed(t.trophies),
              button: t.tryAgain,
              icon: Icons.refresh_rounded,
              iconOnly: true,
              onPressed: _again,
            )
          else
            FreyaLoadingCard(title: t.trophies, heights: const [52, 52]),
        if (won.isNotEmpty) _Group(t.trophiesWon, won),
        if (open.isNotEmpty) _Group(t.trophiesOpen, open),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group(this.title, this.trophies);

  final String title;
  final List<UserTrophyProgression> trophies;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return FreyaDashCard(
      children: [
        Semantics(
          header: true,
          child: Text('$title · ${trophies.length}', style: text.titleMedium),
        ),
        for (final trophy in trophies) _Trophy(trophy),
      ],
    );
  }
}

class _Trophy extends StatelessWidget {
  const _Trophy(this.p);

  final UserTrophyProgression p;

  @override
  Widget build(BuildContext context) {
    final t = FreyaTexts.of(context);
    final c = FreyaColors.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final side = freyaIconSize(context, 52, max: 1.3);
    final sign = Center(
      child: FreyaIcon(
        Icons.emoji_events_outlined,
        size: 28,
        max: 1.3,
        color: p.isEarned ? c.accentBright : c.secondaryLabel,
      ),
    );
    final earnedAt = p.earnedAt;
    // The server writes the numbers the English way
    final number = NumberFormat.decimalPattern(formatLocale(context).toString())
      ..maximumFractionDigits = 1;
    final shown = switch ((p.currentValue, p.targetValue)) {
      (final now?, final goal?) => '${number.format(now)} / ${number.format(goal)}',
      _ => p.progressDisplay ?? '',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: MergeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: side,
                child: Opacity(
                  opacity: p.isEarned ? 1 : 0.45,
                  child: p.trophy.image.isEmpty
                      ? sign
                      : ClipOval(
                          child: Image.network(
                            p.trophy.image,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => sign,
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(p.trophy.name, style: text.titleSmall),
                  Text(p.trophy.description, style: quiet),
                  if (p.isEarned && earnedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: FreyaFact(
                        freyaDayOfYear(context, earnedAt),
                        icon: Icons.check_rounded,
                        color: c.success,
                        label: t.trophyWonOn(freyaDayOfYear(context, earnedAt, spoken: true)),
                      ),
                    ),
                  if (!p.isEarned && p.trophy.isProgressive) ...[
                    const SizedBox(height: 8),
                    FreyaBar(value: (p.progress / 100).clamp(0, 1).toDouble()),
                    if (shown.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(shown, style: quiet),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
