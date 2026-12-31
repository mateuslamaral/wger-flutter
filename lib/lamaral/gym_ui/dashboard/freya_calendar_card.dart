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

// The Dashboard's calendar in Freya's look. Upstream's widget keeps the state and gathers the entries (weight,
// measurements, workouts, food); this only draws them (gym_ui hooks `cal-*` in calendar.dart).

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:wger/core/formatting/formatting.dart';
import 'package:wger/core/widgets/dashboard/calendar.dart';
import 'package:wger/core/widgets/legacy_material_scope.dart';
import 'package:wger/features/routines/models/session.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/lamaral/gym_ui/strings.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_facts.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_widgets.dart';

import 'freya_dash_parts.dart';
import 'freya_today.dart';

/// Whether upstream's calendar hands its days over to [FreyaCalendarCard].
bool get freyaDrawsCalendar => true;

/// The frame of upstream's loading and error states.
Widget? freyaCalendarShell(Widget body) => FreyaDashCard(
  children: [
    Semantics(
      header: true,
      child: Builder(builder: (context) => _Title(FreyaTexts.of(context).calendar)),
    ),
    const SizedBox(height: 8),
    body,
  ],
);

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: Theme.of(context).textTheme.titleMedium);
}

class FreyaCalendarCard extends ConsumerWidget {
  const FreyaCalendarCard({
    super.key,
    required this.eventsOf,
    required this.selectedEvents,
    required this.sessions,
    required this.zone,
    required this.focusedDay,
    required this.selectedDay,
    required this.rangeStart,
    required this.rangeEnd,
    required this.rangeMode,
    required this.onDaySelected,
    required this.onRangeSelected,
    required this.onMonth,
  });

  final List<Event> Function(DateTime day) eventsOf;
  final List<Event> selectedEvents;
  final List<WorkoutSession> sessions;
  final String? zone;
  final DateTime focusedDay;
  final DateTime? selectedDay;
  final DateTime? rangeStart;
  final DateTime? rangeEnd;
  final RangeSelectionMode rangeMode;
  final OnDaySelected onDaySelected;
  final OnRangeSelected onRangeSelected;

  /// Another month is shown (a swipe or an arrow).
  final ValueChanged<DateTime> onMonth;

  bool _inSelection(DateTime day) {
    if (selectedDay != null) {
      return isSameDay(day, selectedDay);
    }
    if (rangeStart == null) {
      return false;
    }
    final d = DateTime.utc(day.year, day.month, day.day);
    DateTime cut(DateTime v) => DateTime.utc(v.year, v.month, v.day);
    return !d.isBefore(cut(rangeStart!)) && !d.isAfter(cut(rangeEnd ?? rangeStart!));
  }

  /// The day or days picked, each written by [name].
  String _picked(String Function(DateTime day) name) =>
      switch ((selectedDay, rangeStart, rangeEnd)) {
        (final DateTime d, _, _) => name(d),
        (_, final DateTime a, final DateTime b) => '${name(a)} – ${name(b)}',
        (_, final DateTime a, _) => name(a),
        _ => '',
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = FreyaColors.of(context);
    final t = FreyaTexts.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodyMedium!.copyWith(color: c.secondaryLabel);
    final locale = formatLocale(context).toString();
    final now = clock.now();
    final first = now.subtract(const Duration(days: 1000));
    final last = now.add(const Duration(days: 365));
    final inMonth = sessions.where((s) {
      final d = s.localDayIn(zone);
      return d.year == focusedDay.year && d.month == focusedDay.month;
    }).length;

    void month(int by) {
      final to = DateTime(focusedDay.year, focusedDay.month + by);
      onMonth(to.isBefore(first) ? first : (to.isAfter(last) ? last : to));
    }

    final routines = ref.watch(routinesRiverpodProvider).value?.routines ?? const [];
    // Upstream lists a range only once it has an end.
    final entries = rangeStart != null && rangeEnd == null ? eventsOf(rangeStart!) : selectedEvents;
    // An icon or, for a measurement, its name; what it says; for VoiceOver the icon's word.
    final rows = <(IconData?, String, String)>[
      for (final s in sessions.where((s) => _inSelection(s.localDayIn(zone))))
        (
          Icons.fitness_center_rounded,
          t.workout,
          [
            ?freyaSessionDayName(s, routines),
            if (freyaDurationOf(s) case final Duration d) freyaDurationText(d),
          ].join(' · '),
        ),
      for (final e in entries)
        ...switch (e.type) {
          EventType.session => const <(IconData?, String, String)>[],
          EventType.weight => [(Icons.monitor_weight_outlined, t.weight, e.description)],
          EventType.caloriesDiary => [
            (Icons.restaurant_rounded, t.diary, _kcal(e.description, locale)),
          ],
          EventType.measurement => [_measurement(t, e.description)],
        },
    ];

    return FreyaDashCard(
      // Seven days of 44 pt side by side on a 375 pt iPhone.
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Title(
                      freyaCapital(
                        (focusedDay.year == now.year
                                ? DateFormat.MMMM(locale)
                                : DateFormat.yMMMM(locale))
                            .format(focusedDay),
                      ),
                    ),
                    FreyaFact(
                      '$inMonth',
                      icon: Icons.check_rounded,
                      color: c.success,
                      style: quiet,
                      label: t.workouts(inMonth),
                    ),
                  ],
                ),
              ),
            ),
            FreyaSquareButton(
              icon: Icons.chevron_left_rounded,
              tooltip: t.previousMonth,
              onPressed: () => month(-1),
            ),
            const SizedBox(width: 8),
            FreyaSquareButton(
              icon: Icons.chevron_right_rounded,
              tooltip: t.nextMonth,
              onPressed: () => month(1),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LegacyMaterialScope(
          child: TableCalendar<Event>(
            locale: locale,
            firstDay: first,
            lastDay: last,
            focusedDay: focusedDay,
            headerVisible: false,
            rowHeight: 48,
            daysOfWeekHeight: 28,
            selectedDayPredicate: (day) => isSameDay(selectedDay, day),
            rangeStartDay: rangeStart,
            rangeEndDay: rangeEnd,
            rangeSelectionMode: rangeMode,
            availableGestures: AvailableGestures.horizontalSwipe,
            availableCalendarFormats: const {CalendarFormat.month: ''},
            startingDayOfWeek: StartingDayOfWeek.monday,
            calendarStyle: const CalendarStyle(outsideDaysVisible: false),
            onDaySelected: onDaySelected,
            onRangeSelected: onRangeSelected,
            onPageChanged: onMonth,
            calendarBuilders: CalendarBuilders(
              dowBuilder: (context, day) => ExcludeSemantics(
                child: Center(
                  child: MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.6,
                    child: Text(
                      DateFormat('EEEEE', locale).format(day),
                      style: quiet.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ),
              // The package names the day; this adds what it says to the same tap area.
              markerBuilder: (context, day, _) {
                final events = eventsOf(day);
                final trained = events.any((e) => e.type == EventType.session);
                final other = events.any((e) => e.type != EventType.session);
                return Semantics(
                  button: true,
                  selected: _inSelection(day),
                  label: [
                    if (isSameDay(day, now)) t.today,
                    if (trained) t.workoutLogged,
                    if (trained && other) t.otherEntries else if (other) t.withEntries,
                  ].join(', '),
                  child: const SizedBox.expand(),
                );
              },
              prioritizedBuilder: (context, day, focused) => day.month != focused.month
                  ? const SizedBox.shrink()
                  : _Day(
                      day: day,
                      isToday: isSameDay(day, now),
                      selected: _inSelection(day),
                      events: eventsOf(day),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Divider(height: 1, thickness: 1, color: c.separator),
        const SizedBox(height: 12),
        Text(
          _picked((d) => freyaLongDate(context, d)),
          semanticsLabel: _picked((d) => freyaSpokenDate(context, d)),
          style: text.titleMedium,
        ),
        const SizedBox(height: 4),
        if (rows.isEmpty) Text('–', semanticsLabel: t.nothingLogged, style: quiet),
        for (final (icon, label, value) in rows)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                children: [
                  if (icon != null)
                    FreyaIcon(icon, size: 20, color: c.secondaryLabel, semanticLabel: label)
                  else
                    Text(label, style: quiet),
                  if (value.isNotEmpty)
                    Text(value, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Upstream's "1448 kcal" with the grouping the food card has.
  static String _kcal(String description, String locale) => description.replaceFirstMapped(
    RegExp(r'^\d+'),
    (m) => NumberFormat('#,##0', locale).format(int.parse(m[0]!)),
  );

  /// Upstream's "Cintura: 84 cm" in two.
  static (IconData?, String, String) _measurement(FreyaTexts t, String description) {
    final at = description.lastIndexOf(': ');
    return at < 0
        ? (null, t.measurement, description)
        : (null, description.substring(0, at), description.substring(at + 2));
  }
}

/// A day: its number, a check for a workout and a dot for anything else recorded.
class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.isToday,
    required this.selected,
    required this.events,
  });

  final DateTime day;
  final bool isToday;
  final bool selected;
  final List<Event> events;

  @override
  Widget build(BuildContext context) {
    final c = FreyaColors.of(context);
    final trained = events.any((e) => e.type == EventType.session);
    final other = events.any((e) => e.type != EventType.session);
    return Container(
      margin: const EdgeInsets.all(1),
      decoration: selected
          ? BoxDecoration(
              color: c.fill,
              borderRadius: const BorderRadius.all(Radius.circular(10)),
              border: Border.all(color: c.accentBright, width: 1.5),
            )
          : null,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Seven to a row: the numbers can't grow past the cell.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.6,
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: isToday ? c.accentBright : c.label,
                    fontWeight: isToday ? FontWeight.w800 : null,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 14,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (trained) FreyaIcon(max: 1.3, Icons.check_rounded, size: 14, color: c.success),
                if (trained && other) const SizedBox(width: 3),
                if (other)
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(color: c.secondaryLabel, shape: BoxShape.circle),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
