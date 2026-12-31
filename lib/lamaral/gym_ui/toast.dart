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

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_icon.dart';
import 'package:wger/lamaral/gym_ui/theme/freya_theme.dart';

/// Shows [message] in a toast that says how it went ([freyaToastContent]).
void showFreyaToast(
  BuildContext context,
  String message, {
  required bool worked,
  bool center = false,
  Duration duration = const Duration(seconds: 4),
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: freyaToastContent(message, worked: worked, center: center),
      duration: duration,
    ),
  );
}

/// [message] with a bold icon for how it went: a check when it [worked], a warning sign when not. The words say it too,
/// so VoiceOver reads only them. A question or a neutral message gets no icon: not this one. The app's own messages for
/// no connection and an ended session use it too (90_gym_ui.py).
Widget freyaToastContent(String message, {required bool worked, bool center = false}) {
  // A toast is dark in light mode too
  final c = freyaColors(Brightness.dark);
  return Row(
    mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
    spacing: 10,
    children: [
      FreyaIcon(
        worked ? Icons.check_circle_rounded : Icons.warning_rounded,
        size: 24,
        color: worked ? c.success : c.accentBright,
      ),
      Flexible(child: Text(message, textAlign: center ? TextAlign.center : null)),
    ],
  );
}

/// Gym mode's one place for toasts (snackbars): right above the buttons of the page on screen, never over them. The
/// pages mark where their buttons begin with [FreyaToastFloor]; without a mark a toast stays at the bottom.
///
/// It moves every toast, whoever shows it, because this Scaffold draws them all.
class FreyaGymScaffold extends StatefulWidget {
  const FreyaGymScaffold({super.key, required this.body});

  final Widget body;

  @override
  State<FreyaGymScaffold> createState() => _FreyaGymScaffoldState();
}

/// Larger, a toast would reach the clock and the menu at the top of a small iPhone.
const _maxToastScale = 2.0;

/// The gym pages' top row, below the clock: menu and close button.
const _headerHeight = 60.0;

/// Room for the longest toast on a small iPhone: at normal text size, and for each 100 % of a larger one.
const _toastRoom = 76.0;
const _toastRoomPerScale = 125.0;

class _FreyaGymScaffoldState extends State<FreyaGymScaffold> {
  /// Where each mark on screen lies, from the top; during a page change there are two.
  final _floors = <_RenderToastFloor, double>{};
  bool _measuring = false;

  /// [floor] was painted or left the tree: if it moved, the marks are measured once this frame is done.
  void _moved(_RenderToastFloor floor) {
    if (_floors[floor] == _topOf(floor)) {
      return;
    }
    _floors.putIfAbsent(floor, () => double.infinity);
    if (_measuring) {
      return;
    }
    _measuring = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _measuring = false;
        if (mounted) {
          setState(() {
            // All of them: a page can leave the screen without a word
            for (final f in [..._floors.keys]) {
              if (_topOf(f) case final top?) {
                _floors[f] = top;
              } else {
                _floors.remove(f);
              }
            }
          });
        }
      })
      ..ensureVisualUpdate();
  }

  /// Null when the page isn't on screen; one that is only kept alive has no position (NaN).
  double? _topOf(_RenderToastFloor floor) {
    if (!floor.attached) {
      return null;
    }
    final box = context.findRenderObject();
    final top = floor.localToGlobal(Offset.zero, ancestor: box).dy;
    return top.isFinite ? top : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // The bottom of the free screen: above the home indicator or the keyboard
    final bottom = media.size.height - math.max(media.viewPadding.bottom, keyboard);
    final header = media.viewPadding.top + _headerHeight;
    // Never over the clock and the menu: without room above the buttons (they scroll when the keyboard is open) the
    // text grows less, and at normal size the toast stays lower.
    final floor = math.max(
      _floors.values.fold(bottom - 6, math.min),
      math.min(bottom - 6, header + _toastRoom),
    );
    final scale = ((floor - header) / _toastRoomPerScale).clamp(1.0, _maxToastScale);
    return _ToastScope(
      state: this,
      child: Theme(
        data: theme.copyWith(
          snackBarTheme: theme.snackBarTheme.copyWith(
            behavior: SnackBarBehavior.floating,
            insetPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          ),
        ),
        child: MediaQuery(
          // A Scaffold ends its floating snackbars at the view padding: that moves the whole toast. Lifted by its own
          // margin instead, it would lie over the buttons for VoiceOver.
          data: media.copyWith(
            textScaler: media.textScaler.clamp(maxScaleFactor: scale),
            viewInsets: media.viewInsets.copyWith(bottom: 0),
            viewPadding: media.viewPadding.copyWith(bottom: media.size.height - floor),
          ),
          child: Scaffold(
            // The page gets what any Scaffold's body gets: the room above the keyboard, and the person's text size
            resizeToAvoidBottomInset: false,
            body: MediaQuery(
              data: media.removeViewInsets(removeBottom: true),
              child: Padding(
                padding: EdgeInsets.only(bottom: keyboard),
                child: widget.body,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToastScope extends InheritedWidget {
  const _ToastScope({required this.state, required super.child});

  final _FreyaGymScaffoldState state;

  @override
  bool updateShouldNotify(_ToastScope old) => state != old.state;
}

/// Marks the top of a gym page's buttons: around them, or alone in a column right before them.
class FreyaToastFloor extends SingleChildRenderObjectWidget {
  const FreyaToastFloor({super.key, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderToastFloor(context.dependOnInheritedWidgetOfExactType<_ToastScope>()?.state);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderToastFloor).area = context
          .dependOnInheritedWidgetOfExactType<_ToastScope>()
          ?.state;
}

class _RenderToastFloor extends RenderProxyBox {
  _RenderToastFloor(this.area);

  _FreyaGymScaffoldState? area;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    area?._moved(this);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // A page that was kept alive comes back with its old picture: without this it wouldn't be measured
    markNeedsPaint();
  }

  @override
  void detach() {
    super.detach();
    area?._moved(this);
  }
}
