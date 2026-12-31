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

// Freya (lamaral fork) — where the watch link stands (gym_link.dart sets it), apart from the link so the gym UI can
// show it without importing the link (which imports the gym UI).

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the link stands, for the watch status in gym mode's top bar (`FreyaGymTopBar`).
enum FreyaLinkState {
  /// No Together session (gym mode closed, not opted in, or Together off).
  off,

  /// The watch app was asked to follow; no `live` from it yet.
  starting,

  /// The watch answered with this session's `live`: "Relógio acompanhando".
  following,

  /// The watch answered with another session's `live`: its own workout runs ("Treino em andamento no relógio"),
  /// and the phone stops sending (§4.2 "A workout started on both").
  watchBusy,

  /// The watch didn't start or doesn't answer: Phone alone. The phone's own rest alerts work as always.
  alone,

  /// Step 5: the phone follows the watch's own workout (Watch-led); it holds no workout of its own meanwhile.
  watchLeads,
}

class FreyaLinkStateNotifier extends Notifier<FreyaLinkState> {
  @override
  FreyaLinkState build() => FreyaLinkState.off;

  void set(FreyaLinkState s) => state = s;
}

final freyaLinkStateProvider = NotifierProvider<FreyaLinkStateNotifier, FreyaLinkState>(
  FreyaLinkStateNotifier.new,
);
