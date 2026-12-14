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

// Freya (lamaral fork) — see tool/lamaral and health runbooks/freya-widget-PLAN.md §5.6

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// = Swift FreyaWidgetPlugin.channelName.
const String freyaWidgetChannelName = 'org.lamaral.freya/widget';

/// = Swift FreyaWidgetShared.kind.
const String freyaWidgetKind = 'FreyaToday';

enum FreyaWriteResult {
  written,
  protectedDataUnavailable,
  noContainer,
  tooLarge,
  unsupported,
  unavailable,
  failed,
}

/// `read`'s answer: `definite` false = the file could not be read right now (protected data unavailable).
typedef FreyaReadResult = ({bool definite, String? text});

@immutable
class FreyaPlacedWidget {
  const FreyaPlacedWidget({required this.kind, required this.family, required this.showWeight});

  final String kind;

  /// "systemSmall" · "systemMedium" · …
  final String family;
  final bool showWeight;
}

sealed class FreyaWidgetConfigs {
  const FreyaWidgetConfigs();
}

final class FreyaWidgetConfigsOk extends FreyaWidgetConfigs {
  const FreyaWidgetConfigsOk(this.widgets);

  final List<FreyaPlacedWidget> widgets;

  /// Placed Freya widgets (any family).
  int get placed => widgets.where((w) => w.kind == freyaWidgetKind).length;

  /// Some placed Freya widget has "Mostrar peso" on.
  bool get wantsWeight => widgets.any((w) => w.kind == freyaWidgetKind && w.showWeight);
}

/// iOS < 17: no widget can exist, so nothing is ever written.
final class FreyaWidgetConfigsUnsupported extends FreyaWidgetConfigs {
  const FreyaWidgetConfigsUnsupported();
}

/// WidgetCenter failed, or the plugin is absent (MissingPluginException → [missingPlugin]).
final class FreyaWidgetConfigsFailed extends FreyaWidgetConfigs {
  const FreyaWidgetConfigsFailed({this.missingPlugin = false});

  final bool missingPlugin;
}

/// The Swift side (FreyaWidgetPlugin). `write`/`read`/`configurations` never throw: errors map to results.
/// `clear` throws MissingPluginException when the plugin is absent (the janitor and G's runner swallow it).
class FreyaWidgetChannel {
  FreyaWidgetChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(freyaWidgetChannelName);

  final MethodChannel _channel;

  Future<FreyaWriteResult> write(String json) async {
    try {
      await _channel.invokeMethod<Object?>('write', {'json': json});
      return FreyaWriteResult.written;
    } on MissingPluginException {
      return FreyaWriteResult.unavailable;
    } on PlatformException catch (e) {
      return switch (e.code) {
        'TOO_LARGE' => FreyaWriteResult.tooLarge,
        'NO_CONTAINER' => FreyaWriteResult.noContainer,
        'PROTECTED_DATA_UNAVAILABLE' => FreyaWriteResult.protectedDataUnavailable,
        'UNSUPPORTED' => FreyaWriteResult.unsupported,
        _ => FreyaWriteResult.failed,
      };
    }
  }

  /// The file's text (null: absent, unreadable or the plugin is absent). Not `definite` while
  /// protected data is unavailable (locked): the file may exist, its content is unknown, so nothing may be merged
  /// with "no previous snapshot" yet.
  Future<FreyaReadResult> read() async {
    try {
      return (definite: true, text: await _channel.invokeMethod<String>('read'));
    } on MissingPluginException {
      return (definite: true, text: null);
    } on PlatformException catch (e) {
      return (definite: e.code != 'PROTECTED_DATA_UNAVAILABLE', text: null);
    }
  }

  Future<void> clear() => _channel.invokeMethod<void>('clear');

  Future<FreyaWidgetConfigs> configurations() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('configurations');
      return FreyaWidgetConfigsOk([
        for (final e in raw ?? const <Object?>[])
          if (e is Map)
            FreyaPlacedWidget(
              kind: e['kind'] as String? ?? '',
              family: e['family'] as String? ?? '',
              // Anything but an explicit true is "off" (privacy wins).
              showWeight: e['showWeight'] == true,
            ),
      ]);
    } on MissingPluginException {
      return const FreyaWidgetConfigsFailed(missingPlugin: true);
    } on PlatformException catch (e) {
      return e.code == 'UNSUPPORTED'
          ? const FreyaWidgetConfigsUnsupported()
          : const FreyaWidgetConfigsFailed();
    }
  }
}

final freyaWidgetChannelProvider = Provider<FreyaWidgetChannel>((_) => FreyaWidgetChannel());
