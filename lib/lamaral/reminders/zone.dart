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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-*.md

import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:logging/logging.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:wger/lamaral/reminders/calendar.dart';

final _logger = Logger('Freya.reminders.zone');

/// The zone reminders fire in (the device's; freya-reminders-PLAN.md §10.4). fallback = no known zone: UTC
/// instants of local wall times, and R8 becomes a one-shot re-armed at each open.
@immutable
class ResolvedZone {
  const ResolvedZone(this.location, {this.fallback = false, this.requested});

  final tz.Location location;
  final bool fallback;
  final String? requested;
}

/// Device zone first, then the owner's zone; neither known → UTC fallback. Never sets tz.local.
ResolvedZone resolveZone(String? deviceId, String? ownerZone) {
  for (final name in [deviceId, ownerZone]) {
    if (name == null || name.isEmpty) {
      continue;
    }
    try {
      return ResolvedZone(tz.getLocation(name), requested: name);
    } on tz.LocationNotFoundException {
      _logger.info('unknown zone, trying the next one');
    }
  }
  return ResolvedZone(tz.UTC, fallback: true, requested: deviceId);
}

Future<String> _detectDeviceZone() async => (await FlutterTimezone.getLocalTimezone()).identifier;

Future<ResolvedZone> resolveDeviceZone({
  Future<String> Function()? detect,
  String? ownerZone,
}) async {
  String? device;
  try {
    device = await (detect ?? _detectDeviceZone)();
  } catch (e) {
    _logger.info('device zone unavailable (${e.runtimeType})');
  }
  return resolveZone(device, ownerZone);
}

/// minuteOfDay on day as a wall-clock time in the zone (DST gap → after the gap; ambiguous → first offset).
tz.TZDateTime wallClock(ResolvedZone z, DateTime day, int minuteOfDay) {
  final h = minuteOfDay ~/ 60;
  final m = minuteOfDay % 60;
  if (!z.fallback) {
    return tz.TZDateTime(z.location, day.year, day.month, day.day, h, m);
  }
  return tz.TZDateTime.from(DateTime(day.year, day.month, day.day, h, m), tz.UTC);
}

/// Today (date-only) where the reminders fire: the zone, or the device's local day in fallback mode.
DateTime todayIn(ResolvedZone z, DateTime now) =>
    z.fallback ? dateOnly(now.toLocal()) : dateOnly(tz.TZDateTime.from(now, z.location));

/// An absolute instant expressed in the zone.
tz.TZDateTime wallClockIn(ResolvedZone z, DateTime instant) =>
    tz.TZDateTime.from(instant, z.location);
