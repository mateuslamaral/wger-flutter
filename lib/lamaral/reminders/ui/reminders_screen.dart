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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/reminders/engine.dart';
import 'package:wger/lamaral/reminders/providers.dart';
import 'package:wger/lamaral/reminders/scheduler.dart';
import 'package:wger/lamaral/reminders/settings.dart';
import 'package:wger/lamaral/reminders/strings.dart';
import 'package:wger/lamaral/reminders/ui/tiles.dart';
import 'package:wger/lamaral/router.dart';

/// Whether the last foreground plan used the UTC fallback zone (diagnostics prefs; no health values).
final reminderZoneFallbackProvider = FutureProvider.autoDispose<bool>((ref) async {
  final plan = await ref.read(reminderSettingsStoreProvider).lastPlan();
  return plan?['fallback'] == true;
});

String _hhmm(int minuteOfDay) =>
    '${(minuteOfDay ~/ 60).toString().padLeft(2, '0')}:${(minuteOfDay % 60).toString().padLeft(2, '0')}';

/// Taps on the footer that toggle the hidden test mode.
const kFreyaTestModeTaps = 7;

/// "Lembretes": four switches (all off by default), their options, the permission card and the hidden test mode
/// (freya-reminders-PLAN.md §6.2, §11).
class FreyaRemindersScreen extends ConsumerStatefulWidget {
  const FreyaRemindersScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute<void>(builder: (_) => const FreyaRemindersScreen());

  @override
  ConsumerState<FreyaRemindersScreen> createState() => _FreyaRemindersScreenState();
}

class _FreyaRemindersScreenState extends ConsumerState<FreyaRemindersScreen> {
  late final AppLifecycleListener _lifecycle;
  int _footerTaps = 0;
  List<PendingReminder>? _diagnostics;

  @override
  void initState() {
    super.initState();
    // Granted in iOS Settings meanwhile → the card goes away on return.
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(reminderPermissionProvider));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _change(ReminderSettings Function(ReminderSettings) update) =>
      ref.read(reminderSettingsProvider.notifier).change(update);

  /// The first switch turned on asks iOS for permission (once granted for gym mode: no dialog).
  Future<void> _toggle(
    ReminderSettings s,
    bool on,
    ReminderSettings Function(ReminderSettings) update,
  ) async {
    final firstOn = on && !s.anyPushEnabled;
    await _change(update);
    if (firstOn) {
      await ref.read(reminderSchedulerProvider).requestPermission();
      ref.invalidate(reminderPermissionProvider);
    }
  }

  Future<void> _pickTime(int current, void Function(int minute) set) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current ~/ 60, minute: current % 60),
    );
    if (picked != null) {
      set(picked.hour * 60 + picked.minute);
    }
  }

  Future<void> _footerTapped(ReminderSettings s) async {
    _footerTaps++;
    if (_footerTaps >= kFreyaTestModeTaps) {
      _footerTaps = 0;
      await _change((x) => x.copyWith(testMode: !s.testMode));
    }
  }

  Future<void> _loadDiagnostics() async {
    final list = await ref.read(remindersEngineProvider).diagnostics();
    if (mounted) {
      setState(() => _diagnostics = list);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = reminderLangOf(context);
    final theme = Theme.of(context);
    final s = ref.watch(reminderSettingsProvider).value;
    if (s == null) {
      return Scaffold(
        appBar: AppBar(title: Text(remindersTitle(l))),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final denied = ref.watch(reminderPermissionProvider).value == false;
    final fallback = ref.watch(reminderZoneFallbackProvider).value ?? false;
    final delays = [
      R1Delay.m30,
      R1Delay.m60,
      R1Delay.m90,
      R1Delay.m120,
      if (s.testMode || s.r1Delay == R1Delay.test2) R1Delay.test2,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(remindersTitle(l))),
      body: ListView(
        children: [
          if (denied && s.anyPushEnabled)
            Card(
              key: const ValueKey('freya-perm-card'),
              margin: const EdgeInsets.all(16),
              color: theme.colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      remindersPermissionDenied(l),
                      style: TextStyle(color: theme.colorScheme.onErrorContainer),
                    ),
                    const SizedBox(height: 8),
                    FilledButton(
                      key: const ValueKey('freya-open-settings'),
                      onPressed: () =>
                          unawaited(ref.read(reminderSchedulerProvider).openSystemSettings()),
                      child: Text(remindersOpenSettings(l)),
                    ),
                  ],
                ),
              ),
            ),
          SwitchListTile(
            key: const ValueKey('freya-reminders-r1'),
            title: Text(remindersR1Title(l)),
            subtitle: Text(remindersR1Subtitle(l)),
            value: s.r1Enabled,
            onChanged: (v) => _toggle(s, v, (x) => x.copyWith(r1Enabled: v)),
          ),
          if (s.r1Enabled)
            ListTile(
              title: Text(remindersR1Delay(l)),
              trailing: DropdownButton<R1Delay>(
                key: const ValueKey('freya-r1-delay'),
                value: s.r1Delay,
                items: [
                  for (final d in delays)
                    DropdownMenuItem(value: d, child: Text(remindersDelay(l, d))),
                ],
                onChanged: (d) => d == null ? null : _change((x) => x.copyWith(r1Delay: d)),
              ),
            ),
          SwitchListTile(
            key: const ValueKey('freya-reminders-r5'),
            title: Text(remindersR5Title(l)),
            subtitle: Text(remindersR5Subtitle(l)),
            value: s.r5Enabled,
            onChanged: (v) => _toggle(s, v, (x) => x.copyWith(r5Enabled: v)),
          ),
          if (s.r5Enabled)
            ListTile(
              key: const ValueKey('freya-r5-time'),
              title: Text(remindersTime(l)),
              trailing: Text(_hhmm(s.r5MinuteOfDay)),
              onTap: () => _pickTime(
                s.r5MinuteOfDay,
                (m) => _change((x) => x.copyWith(r5MinuteOfDay: m)),
              ),
            ),
          SwitchListTile(
            key: const ValueKey('freya-reminders-r6'),
            title: Text(remindersR6Title(l)),
            subtitle: Text(remindersR6Subtitle(l)),
            value: s.r6Enabled,
            onChanged: (v) => _toggle(s, v, (x) => x.copyWith(r6Enabled: v)),
          ),
          SwitchListTile(
            key: const ValueKey('freya-reminders-r8'),
            title: Text(remindersR8Title(l)),
            subtitle: Text(remindersR8Subtitle(l)),
            value: s.r8Enabled,
            onChanged: (v) => _toggle(s, v, (x) => x.copyWith(r8Enabled: v)),
          ),
          if (s.r8Enabled) ...[
            ListTile(
              title: Text(remindersR8Weekday(l)),
              trailing: DropdownButton<int>(
                key: const ValueKey('freya-r8-weekday'),
                value: s.r8Weekday,
                items: [
                  for (var d = DateTime.monday; d <= DateTime.sunday; d++)
                    DropdownMenuItem(value: d, child: Text(weekdayLong(l, d))),
                ],
                onChanged: (d) => d == null ? null : _change((x) => x.copyWith(r8Weekday: d)),
              ),
            ),
            ListTile(
              key: const ValueKey('freya-r8-time'),
              title: Text(remindersTime(l)),
              trailing: Text(_hhmm(s.r8MinuteOfDay)),
              onTap: () => _pickTime(
                s.r8MinuteOfDay,
                (m) => _change((x) => x.copyWith(r8MinuteOfDay: m)),
              ),
            ),
          ],
          const Divider(),
          const FreyaTrainingDaysTile(),
          const Divider(),
          if (fallback)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(remindersZoneFallback(l), style: theme.textTheme.bodySmall),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(remindersLockScreenNote(l), style: theme.textTheme.bodySmall),
          ),
          if (s.testMode) ...[
            const Divider(),
            ListTile(title: Text(remindersTestMode(l), style: theme.textTheme.titleSmall)),
            ListTile(
              key: const ValueKey('freya-test-samples'),
              leading: const Icon(Icons.send),
              title: Text(remindersTestSamples(l)),
              onTap: () => unawaited(ref.read(remindersEngineProvider).scheduleTestSamples()),
            ),
            ListTile(
              key: const ValueKey('freya-diagnostics'),
              leading: const Icon(Icons.list),
              title: Text(remindersDiagnostics(l)),
              subtitle: _diagnostics == null
                  ? null
                  : Text(
                      _diagnostics!
                          .map((p) => '${p.id} ${freyaTargetFromPayload(p.payload)?.kind ?? '-'}')
                          .join('\n'),
                    ),
              onTap: () => unawaited(_loadDiagnostics()),
            ),
          ],
          GestureDetector(
            key: const ValueKey('freya-footer'),
            behavior: HitTestBehavior.opaque,
            onTap: () => unawaited(_footerTapped(s)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(remindersNotMedical(l), style: theme.textTheme.bodySmall),
            ),
          ),
        ],
      ),
    );
  }
}
