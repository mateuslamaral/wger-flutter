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

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

// Pure: no screen imports here (DG8). The default handlers that open screens live in lamaral.dart.

const FREYA_LINK_SCHEME = 'wger';
const FREYA_LINK_HOST = 'freya';
const FREYA_PAYLOAD_PREFIX = 'freya:';
const FREYA_PAYLOAD_VERSION = 'v1';

const _maxInputLength = 256;
const _maxId = 2147483647;
final _digitsOnly = RegExp(r'^[0-9]+$');
final _logger = Logger('Freya.router');
const _knownKinds = {'routine', 'gym', 'weight', 'week', 'sync', 'settings'};

/// Monotonic process clock for the de-dup window (wall-clock jumps must not re-open or extend it).
final Stopwatch _processStopwatch = Stopwatch()..start();
Duration _monotonicNow() => _processStopwatch.elapsed;

/// The kind of a malformed Freya link/payload for logs: a known first path word, else 'unknown'; never ids.
String _malformedKind(Iterable<String> segments) {
  final first = segments.isEmpty ? '' : segments.first;
  return _knownKinds.contains(first) ? first : 'unknown';
}

/// Where a Freya link or notification payload points (value equality on the canonical path).
/// `path` is the canonical form, e.g. "routine/12".
@immutable
sealed class FreyaTarget {
  const FreyaTarget();

  /// The handler key: one of the exact literals routine, gym, weight, week, sync, settings,
  /// settings/reminders, home.
  String get kind;

  String get path;

  @override
  bool operator ==(Object other) =>
      other is FreyaTarget && other.runtimeType == runtimeType && other.path == path;

  @override
  int get hashCode => Object.hash(runtimeType, path);

  @override
  String toString() => 'FreyaTarget($kind)';
}

final class FreyaRoutineTarget extends FreyaTarget {
  const FreyaRoutineTarget(this.routineId);

  final int routineId;

  @override
  String get kind => 'routine';

  @override
  String get path => 'routine/$routineId';
}

final class FreyaGymTarget extends FreyaTarget {
  const FreyaGymTarget(this.routineId, this.dayId, [this.iteration]);

  final int routineId;
  final int dayId;
  final int? iteration;

  @override
  String get kind => 'gym';

  @override
  String get path =>
      iteration == null ? 'gym/$routineId/$dayId' : 'gym/$routineId/$dayId/$iteration';
}

final class FreyaWeightTarget extends FreyaTarget {
  const FreyaWeightTarget();

  @override
  String get kind => 'weight';

  @override
  String get path => 'weight';
}

final class FreyaWeekTarget extends FreyaTarget {
  const FreyaWeekTarget();

  @override
  String get kind => 'week';

  @override
  String get path => 'week';
}

final class FreyaSyncTarget extends FreyaTarget {
  const FreyaSyncTarget();

  @override
  String get kind => 'sync';

  @override
  String get path => 'sync';
}

final class FreyaSettingsTarget extends FreyaTarget {
  const FreyaSettingsTarget();

  @override
  String get kind => 'settings';

  @override
  String get path => 'settings';
}

final class FreyaRemindersSettingsTarget extends FreyaTarget {
  const FreyaRemindersSettingsTarget();

  @override
  String get kind => 'settings/reminders';

  @override
  String get path => 'settings/reminders';
}

/// Unknown or old target or version: open the home screen.
final class FreyaHomeTarget extends FreyaTarget {
  const FreyaHomeTarget();

  @override
  String get kind => 'home';

  @override
  String get path => 'home';
}

int? _parseId(String s) {
  if (!_digitsOnly.hasMatch(s) || s.length > 10) {
    return null;
  }
  final v = int.tryParse(s);
  return v == null || v < 1 || v > _maxId ? null : v;
}

/// Null = malformed (ignored); FreyaHomeTarget = unknown target.
FreyaTarget? _fromSegments(List<String> segs) {
  if (segs.isEmpty) {
    return const FreyaHomeTarget();
  }
  switch (segs.first) {
    case 'routine':
      if (segs.length != 2) {
        return null;
      }
      final id = _parseId(segs[1]);
      return id == null ? null : FreyaRoutineTarget(id);
    case 'gym':
      if (segs.length != 3 && segs.length != 4) {
        return null;
      }
      final r = _parseId(segs[1]);
      final d = _parseId(segs[2]);
      final it = segs.length == 4 ? _parseId(segs[3]) : null;
      if (r == null || d == null || (segs.length == 4 && it == null)) {
        return null;
      }
      return FreyaGymTarget(r, d, it);
    case 'weight':
      return segs.length == 1 ? const FreyaWeightTarget() : const FreyaHomeTarget();
    case 'week':
      return segs.length == 1 ? const FreyaWeekTarget() : const FreyaHomeTarget();
    case 'sync':
      return segs.length == 1 ? const FreyaSyncTarget() : const FreyaHomeTarget();
    case 'settings':
      if (segs.length == 1) {
        return const FreyaSettingsTarget();
      }
      return segs.length == 2 && segs[1] == 'reminders'
          ? const FreyaRemindersSettingsTarget()
          : const FreyaHomeTarget();
    default:
      return const FreyaHomeTarget();
  }
}

/// Null unless scheme wger + host freya (so `wger://app-auth` is never seen); over-long input is ignored.
FreyaTarget? freyaTargetFromUri(Uri uri) {
  if (uri.scheme != FREYA_LINK_SCHEME || uri.host != FREYA_LINK_HOST) {
    return null;
  }
  if (uri.toString().length > _maxInputLength) {
    return null;
  }
  return _fromSegments(uri.pathSegments.where((s) => s.isNotEmpty).toList());
}

/// Null unless it starts with "freya:"; another version → home.
FreyaTarget? freyaTargetFromPayload(String? p) {
  if (p == null || !p.startsWith(FREYA_PAYLOAD_PREFIX) || p.length > _maxInputLength) {
    return null;
  }
  final rest = p.substring(FREYA_PAYLOAD_PREFIX.length);
  final colon = rest.indexOf(':');
  if (colon < 0 || rest.substring(0, colon) != FREYA_PAYLOAD_VERSION) {
    return const FreyaHomeTarget();
  }
  final path = rest.substring(colon + 1).split('?').first.split('#').first;
  return _fromSegments(path.split('/').where((s) => s.isNotEmpty).toList());
}

/// `wger://freya/<path>`
Uri freyaUri(FreyaTarget t) => Uri.parse('$FREYA_LINK_SCHEME://$FREYA_LINK_HOST/${t.path}');

/// `freya:v1:<path>`
String freyaPayload(FreyaTarget t) => '$FREYA_PAYLOAD_PREFIX$FREYA_PAYLOAD_VERSION:${t.path}';

/// loading → pending; loggedIn → open; any other status → closed.
enum FreyaAuthGate { pending, open, closed }

/// Convention 3 as amended in v3: handlers get the runtime's Ref (to read routines, gym visibility, settings).
typedef FreyaRouteHandler = void Function(Ref ref, NavigatorState navigator, FreyaTarget target);

// Process-wide state: cold-start sources are read once per process, and only the active router gets taps.
bool _initialLinkRead = false;
bool _launchPayloadRead = false;
FreyaRouter? _activeRouter;

void _defaultScheduleFrame(VoidCallback callback) {
  SchedulerBinding.instance
    ..addPostFrameCallback((_) => callback())
    ..ensureVisualUpdate();
}

/// Routes `wger://freya/<target>` links and `freya:v1:<target>` notification payloads to screens, once the user
/// is logged in and a navigator exists. Logging prints only the target kind, never a full link.
class FreyaRouter {
  FreyaRouter({
    required Ref ref,
    required NavigatorState? Function() navigator,
    required Map<String, FreyaRouteHandler> handlers,
    Stream<Uri>? links,
    Future<Uri?> Function()? initialLink,
    Future<String?> Function()? launchPayload,
    void Function(VoidCallback callback)? scheduleFrame,
    Duration Function()? elapsed,
    Duration dedupWindow = const Duration(seconds: 5),
    int maxFrameRetries = 10,
  }) : _ref = ref,
       _navigator = navigator,
       _handlers = Map.of(handlers),
       _links = links,
       _initialLink = initialLink,
       _launchPayload = launchPayload,
       _scheduleFrame = scheduleFrame ?? _defaultScheduleFrame,
       _elapsed = elapsed ?? _monotonicNow,
       _dedupWindow = dedupWindow,
       _maxFrameRetries = maxFrameRetries {
    if (!_handlers.containsKey('home')) {
      throw ArgumentError.value(handlers, 'handlers', "a 'home' handler is required");
    }
  }

  final Ref _ref;
  final NavigatorState? Function() _navigator;
  final Map<String, FreyaRouteHandler> _handlers;
  final Stream<Uri>? _links;
  final Future<Uri?> Function()? _initialLink;
  final Future<String?> Function()? _launchPayload;
  final void Function(VoidCallback callback) _scheduleFrame;

  /// Monotonic time (default: a process Stopwatch); tests inject a fake.
  final Duration Function() _elapsed;
  final Duration _dedupWindow;
  final int _maxFrameRetries;

  FreyaAuthGate _gate = FreyaAuthGate.pending;
  FreyaTarget? _pending;
  String? _lastPath;
  Duration? _lastAt;
  bool _frameScheduled = false;
  int _frameRetries = 0;
  bool _disposed = false;
  StreamSubscription<Uri>? _sub;

  @visibleForTesting
  FreyaTarget? get pending => _pending;

  /// Becomes the active router; reads the cold-start sources once per PROCESS; listens to links.
  Future<void> start() async {
    _activeRouter = this;
    final links = _links;
    if (links != null) {
      _sub = links.listen(
        handleUri,
        onError: (Object e, StackTrace st) => _logger.warning('link stream error', e, st),
      );
    }
    if (!_initialLinkRead && _initialLink != null) {
      _initialLinkRead = true;
      try {
        final uri = await _initialLink();
        if (uri != null) {
          handleUri(uri);
        }
      } catch (e, st) {
        _logger.warning('initial link failed', e, st);
      }
    }
    if (!_launchPayloadRead && _launchPayload != null) {
      _launchPayloadRead = true;
      try {
        handlePayload(await _launchPayload());
      } catch (e, st) {
        _logger.warning('launch payload failed', e, st);
      }
    }
  }

  /// open → drain the pending target; closed → drop it.
  void setAuth(FreyaAuthGate gate) {
    _gate = gate;
    if (gate == FreyaAuthGate.closed) {
      if (_pending != null) {
        _forgetDropped();
      }
      _pending = null;
    } else if (gate == FreyaAuthGate.open) {
      _drain();
    }
  }

  void handleUri(Uri uri) {
    final t = freyaTargetFromUri(uri);
    if (t == null) {
      if (uri.scheme == FREYA_LINK_SCHEME && uri.host == FREYA_LINK_HOST) {
        _logger.fine(
          'malformed Freya link ignored (${_malformedKind(uri.pathSegments.where((s) => s.isNotEmpty))})',
        );
      }
      return;
    }
    _accept(t);
  }

  void handlePayload(String? payload) {
    final t = freyaTargetFromPayload(payload);
    if (t == null) {
      if (payload != null && payload.startsWith(FREYA_PAYLOAD_PREFIX)) {
        final rest = payload.substring(FREYA_PAYLOAD_PREFIX.length);
        final path = rest.contains(':') ? rest.substring(rest.indexOf(':') + 1) : '';
        _logger.fine(
          'malformed Freya payload ignored (${_malformedKind(path.split('/').where((s) => s.isNotEmpty))})',
        );
      }
      return;
    }
    _accept(t);
  }

  /// Reminders I-4's `register(target, builder)`: one registry keyed by target kind (routine, gym, weight, week,
  /// sync, settings, settings/reminders, home — exact literals). Later registration wins (modules register after
  /// the defaults, so a module's handler replaces the default for that kind).
  void register(String kind, FreyaRouteHandler handler) {
    _handlers[kind] = handler;
  }

  void _accept(FreyaTarget t) {
    if (_disposed) {
      return;
    }
    final now = _elapsed();
    if (_lastPath == t.path && _lastAt != null && now - _lastAt! < _dedupWindow) {
      _logger.fine('duplicate ${t.kind} target within the de-dup window ignored');
      return;
    }
    if (_gate == FreyaAuthGate.closed) {
      _logger.fine('${t.kind} target dropped: logged out');
      return;
    }
    _lastPath = t.path;
    _lastAt = now;
    _pending = t;
    _frameRetries = 0;
    if (_gate == FreyaAuthGate.open) {
      _drain();
    }
  }

  void _drain() {
    final t = _pending;
    if (t == null || _gate != FreyaAuthGate.open || _disposed) {
      return;
    }
    final nav = _navigator();
    if (nav != null) {
      _pending = null;
      _frameRetries = 0;
      _navigate(nav, t);
      return;
    }
    if (_frameScheduled) {
      return;
    }
    if (_frameRetries >= _maxFrameRetries) {
      _logger.info('${t.kind} target dropped: no navigator after $_maxFrameRetries frames');
      _forgetDropped();
      _pending = null;
      _frameRetries = 0;
      return;
    }
    _frameRetries++;
    _frameScheduled = true;
    _scheduleFrame(() {
      _frameScheduled = false;
      _drain();
    });
  }

  /// A dropped target was never handled: a repeat of it must not be swallowed by the de-dup window.
  void _forgetDropped() {
    _lastPath = null;
    _lastAt = null;
  }

  void _navigate(NavigatorState nav, FreyaTarget t) {
    final handler = _handlers[t.kind] ?? _handlers['home']!;
    try {
      handler(_ref, nav, t);
    } catch (e, st) {
      _logger.warning('handler for ${t.kind} failed', e, st);
    }
  }

  /// Cancels the link subscription; stops being the active router.
  Future<void> dispose() async {
    _disposed = true;
    _pending = null;
    if (identical(_activeRouter, this)) {
      _activeRouter = null;
    }
    await _sub?.cancel();
    _sub = null;
  }
}

/// H5 target. Main isolate only; without an active router it does nothing (background engine).
/// Non-Freya payloads (upstream workout notifications) are ignored.
void freyaNotificationTap(NotificationResponse response) {
  _activeRouter?.handlePayload(response.payload);
}

@visibleForTesting
void debugResetFreyaRouterProcessState() {
  _initialLinkRead = false;
  _launchPayloadRead = false;
  _activeRouter = null;
}
