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

// Freya (lamaral fork) — PROTOCOL.md §6; health runbooks/freya-watch-SECURITY-REVIEW.md W-F1

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The name of the one watch directory under Application Support (W-F1).
const String watchDirName = 'freya_watch';

/// Every phone-side watch file lives under ONE root, `<Application Support>/freya_watch/` (W-F1). The native bridge
/// creates it, marks it excluded from backup and writes `inbox/`; Dart owns the rest.
@immutable
class WatchPaths {
  const WatchPaths(this.root);

  final Directory root;

  /// Native writes `<receivedAtMillis>-<uuid>.json` here (temp `.<name>.tmp` + atomic rename).
  Directory get inbox => Directory(p.join(root.path, 'inbox'));

  /// Imported (or held for Revisar) event files, deleted once their id is final.
  Directory get imported => Directory(p.join(root.path, 'imported'));

  /// Files that failed the strict parse 3 times (`Arquivo do relógio ilegível`), ≤ 30 days.
  Directory get quarantine => Directory(p.join(root.path, 'quarantine'));

  /// Events of another account (owner mismatch), ≤ 30 days.
  Directory get mismatch => Directory(p.join(root.path, 'mismatch'));

  /// PROTOCOL §8: native writes the watch's queued Together commands (`freya_cmd`) here, named like the inbox.
  Directory get cmdInbox => Directory(p.join(root.path, 'cmd_inbox'));

  /// The Together link (PROTOCOL §8): each link session's plan (`<sessionId>.plan.json`) and the late commands held
  /// for Revisar (`cmd-<sessionId>-<seq>.json`).
  Directory get commands => Directory(p.join(root.path, 'commands'));

  /// The local-only ledger (outside PowerSync: survives `disconnectAndClear`, never uploaded).
  File get ledger => File(p.join(root.path, 'ledger.sqlite'));

  List<FileSystemEntity> get all => [
    inbox,
    imported,
    quarantine,
    mismatch,
    cmdInbox,
    commands,
    ledger,
  ];

  Future<void> ensure() async {
    for (final d in [inbox, imported, quarantine, mismatch, cmdInbox, commands]) {
      await d.create(recursive: true);
    }
  }
}

final RegExp _eventFile = RegExp(r'^(\d{1,16})-[0-9a-zA-Z_-]{1,64}\.json$');

/// The receivedAt millis of a native inbox file name, or null for anything else (temp files, strays).
int? watchFileMillis(String name) {
  final m = _eventFile.firstMatch(name);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// Event files of [dir], oldest receivedAt first (then by name). Missing dir → [].
Future<List<File>> watchEventFiles(Directory dir) async {
  if (!dir.existsSync()) {
    return const [];
  }
  final files = <File>[];
  await for (final e in dir.list(followLinks: false)) {
    if (e is File && watchFileMillis(p.basename(e.path)) != null) {
      files.add(e);
    }
  }
  files.sort((a, b) {
    final ma = watchFileMillis(p.basename(a.path))!;
    final mb = watchFileMillis(p.basename(b.path))!;
    return ma != mb ? ma.compareTo(mb) : p.basename(a.path).compareTo(p.basename(b.path));
  });
  return files;
}

/// `<Application Support>/freya_watch/` (tests override it).
final freyaWatchPathsProvider = FutureProvider<WatchPaths>((ref) async {
  final support = await getApplicationSupportDirectory();
  return WatchPaths(Directory(p.join(support.path, watchDirName)));
});
