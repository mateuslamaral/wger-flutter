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

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:wger/core/app_settings_notifier.dart';
import 'package:wger/database/powersync/powersync.dart';
import 'package:wger/features/account/providers/user_profile_notifier.dart';
import 'package:wger/features/routines/providers/routines_notifier.dart';
import 'package:wger/features/routines/providers/workout_session_notifier.dart';
import 'package:wger/lamaral/feature_roster.dart';
import 'package:wger/lamaral/reminders/calendar.dart';
import 'package:wger/lamaral/reminders/scheduler.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';

// In-app providers (freya-reminders-PLAN.md §8.5, §9). Order matters in missedBannerProvider: nothing that reads
// prefs, sessions or routines is touched while the feature is off or no training days are set.

/// FreyaFeatures.reminders, overridable in tests.
final remindersFeatureOnProvider = Provider<bool>((ref) => FreyaFeatures.reminders);

/// The language of the reminder texts: the app's locale override, else the system locale (re-read when the system
/// locales change).
final reminderLangProvider = Provider<ReminderLang>((ref) {
  final binding = _bindingOrNull();
  if (binding != null) {
    final observer = _LocaleObserver(ref.invalidateSelf);
    binding.addObserver(observer);
    ref.onDispose(() => binding.removeObserver(observer));
  }
  return reminderLang(
    ref.watch(appSettingsProvider.select((s) => s.value?.userLocale)),
    (binding?.platformDispatcher ?? PlatformDispatcher.instance).locale,
  );
});

WidgetsBinding? _bindingOrNull() {
  try {
    return WidgetsBinding.instance;
  } on FlutterError {
    return null; // plain Dart tests without a binding
  }
}

class _LocaleObserver with WidgetsBindingObserver {
  _LocaleObserver(this._changed);

  final void Function() _changed;

  @override
  void didChangeLocales(List<Locale>? locales) => _changed();
}

/// How long the app must have been in the background for a resume to count as a new open.
const kFreyaNewOpenAfter = Duration(minutes: 30);

/// When this open started: first read in this process, reset by a resume after ≥ 30 min in the background.
final freyaOpenedAtProvider = NotifierProvider<FreyaOpenedAt, DateTime>(FreyaOpenedAt.new);

class FreyaOpenedAt extends Notifier<DateTime> {
  DateTime? _hiddenAt;

  @override
  DateTime build() {
    final listener = AppLifecycleListener(
      onHide: () => _hiddenAt = clock.now(),
      onResume: () {
        final hidden = _hiddenAt;
        _hiddenAt = null;
        if (hidden != null && clock.now().difference(hidden) >= kFreyaNewOpenAfter) {
          state = clock.now();
        }
      },
    );
    ref.onDispose(listener.dispose);
    return clock.now();
  }
}

/// PowerSync's last completed checkpoint (a warm start replays an earlier run's). Overridable in tests.
final freyaLastSyncedAtProvider = Provider<DateTime?>(
  (ref) => ref.watch(syncStatus.select((s) => s.lastSyncedAt)),
);

/// Latches true once a checkpoint at or after this open's start arrives; offline it stays false (no false
/// "Perdido").
final freyaFirstSyncProvider = NotifierProvider<FreyaFirstSync, bool>(FreyaFirstSync.new);

class FreyaFirstSync extends Notifier<bool> {
  @override
  bool build() {
    final openedAt = ref.watch(freyaOpenedAtProvider);
    bool synced(DateTime? at) => at != null && !at.isBefore(openedAt);
    ref.listen<DateTime?>(freyaLastSyncedAtProvider, (_, at) {
      if (!state && synced(at)) {
        state = true;
      }
    });
    return synced(ref.read(freyaLastSyncedAtProvider));
  }
}

/// Date-only "today" in the owner zone. The midnight Timer and the resume listener exist only while training
/// days are set (their only consumers); upstream dashboard tests (no days) see neither.
final freyaTodayProvider = NotifierProvider<FreyaTodayNotifier, DateTime>(FreyaTodayNotifier.new);

class FreyaTodayNotifier extends Notifier<DateTime> {
  @override
  DateTime build() {
    final zone = ref.watch(ownerTimeZoneProvider);
    final noDays = ref.watch(
      reminderSettingsProvider.select((s) => s.value?.trainingDays.isEmpty ?? true),
    );
    final now = clock.now();
    final today = ownerToday(zone);
    if (!noDays) {
      final timer = Timer(_untilNextMidnight(now, zone), ref.invalidateSelf);
      final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(() {
        timer.cancel();
        listener.dispose();
      });
    }
    return today;
  }

  static Duration _untilNextMidnight(DateTime now, String? zone) {
    if (zone != null && zone.isNotEmpty) {
      try {
        final loc = tz.getLocation(zone);
        final z = tz.TZDateTime.from(now, loc);
        return tz.TZDateTime(loc, z.year, z.month, z.day + 1).difference(now) +
            const Duration(seconds: 1);
      } on tz.LocationNotFoundException {
        // falls through to the device zone, like dayIn
      }
    }
    final l = now.toLocal();
    return DateTime(l.year, l.month, l.day + 1).difference(l) + const Duration(seconds: 1);
  }
}

/// The week report for the week starting at weekStart (a Monday). Live: sessions syncing in update it.
final weekReportProvider = Provider.family<AsyncValue<WeekReport>, DateTime>((ref, weekStart) {
  final settings = ref.watch(reminderSettingsProvider);
  final routines = ref.watch(routinesRiverpodProvider);
  final sessions = ref.watch(workoutSessionProvider);
  final zone = ref.watch(ownerTimeZoneProvider);
  final today = ref.watch(freyaTodayProvider);
  for (final v in <AsyncValue<Object?>>[settings, routines, sessions]) {
    if (v.hasError && !v.hasValue) {
      return AsyncError(v.error!, v.stackTrace ?? StackTrace.current);
    }
    if (!v.hasValue) {
      return const AsyncLoading();
    }
  }
  return AsyncData(
    buildWeekReport(
      weekStart: weekStart,
      today: today,
      trainingDays: settings.value!.trainingDays,
      routines: routines.value!.routines,
      sessionsPerDay: sessionsPerDayOf(sessions.value!, zone),
    ),
  );
});

final bannerDismissalProvider = AsyncNotifierProvider<BannerDismissalNotifier, BannerDismissal?>(
  BannerDismissalNotifier.new,
);

class BannerDismissalNotifier extends AsyncNotifier<BannerDismissal?> {
  @override
  Future<BannerDismissal?> build() => ref.read(reminderSettingsStoreProvider).bannerDismissal();

  Future<void> dismiss(BannerDismissal d) async {
    state = AsyncData(d);
    await ref.read(reminderSettingsStoreProvider).setBannerDismissal(d);
  }
}

@immutable
class MissedBanner {
  const MissedBanner(this.weekStart, this.missed);

  final DateTime weekStart;
  final int missed;
}

/// Null = render nothing. Feature off → null before any prefs read; no days → null before sessions/routines/sync.
final missedBannerProvider = Provider<MissedBanner?>((ref) {
  if (!ref.watch(remindersFeatureOnProvider)) {
    return null;
  }
  final settings = ref.watch(reminderSettingsProvider).value;
  if (settings == null || settings.trainingDays.isEmpty) {
    return null;
  }
  if (!ref.watch(freyaFirstSyncProvider)) {
    return null;
  }
  final weekStart = weekStartOf(ref.watch(freyaTodayProvider));
  final report = ref.watch(weekReportProvider(weekStart)).value;
  if (report == null || report.missed == 0) {
    return null;
  }
  final dismissal = ref.watch(bannerDismissalProvider).value;
  if (dismissal != null &&
      dismissal.weekStart == weekStart &&
      dismissal.missedCount >= report.missed) {
    return null;
  }
  return MissedBanner(weekStart, report.missed);
});

/// Whether iOS lets Freya notify (null = unknown / not iOS); re-read on resume by the reminders screen.
final reminderPermissionProvider = FutureProvider.autoDispose<bool?>(
  (ref) => ref.read(reminderSchedulerProvider).permissionEnabled(),
);
