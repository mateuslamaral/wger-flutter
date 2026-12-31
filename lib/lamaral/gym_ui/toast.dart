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

/// Gym mode's one place for toasts (snackbars): right above the buttons of the page on screen, never over them. The
/// pages mark where their buttons begin with [FreyaToastFloor]; without a mark a toast stays at the bottom.
///
/// It moves every toast, whoever shows it, because it changes the theme this Scaffold draws them with.
class FreyaGymScaffold extends StatefulWidget {
  const FreyaGymScaffold({super.key, required this.body});

  final Widget body;

  @override
  State<FreyaGymScaffold> createState() => _FreyaGymScaffoldState();
}

/// Larger, a toast would reach the clock and the menu at the top of a small iPhone.
const _maxToastScale = 2.0;

class _FreyaGymScaffoldState extends State<FreyaGymScaffold> {
  /// Where each mark on screen lies, from the top; during a page change there are two.
  final _floors = <Object, double>{};

  void _report(Object floor, double? top) {
    if (_floors[floor] == top) {
      return;
    }
    // Reported while painting or leaving the tree
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _floors[floor] != top) {
        setState(() => top == null ? _floors.remove(floor) : _floors[floor] = top);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    // Where a Scaffold ends its floating snackbars: above the home indicator or the keyboard
    final bottom = media.size.height - math.max(media.viewPadding.bottom, media.viewInsets.bottom);
    final floor = _floors.values.fold(bottom, math.min);
    final lift = bottom - floor;
    return _ToastScope(
      state: this,
      child: Theme(
        data: theme.copyWith(
          snackBarTheme: theme.snackBarTheme.copyWith(
            behavior: SnackBarBehavior.floating,
            insetPadding: EdgeInsets.fromLTRB(16, 4, 16, lift > 0 ? lift + 4 : 10),
          ),
        ),
        child: MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(maxScaleFactor: _maxToastScale),
          ),
          child: Scaffold(
            // The page itself keeps the person's text size
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: media.textScaler),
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
    final box = area?.context.findRenderObject();
    if (box != null) {
      area!._report(this, localToGlobal(Offset.zero, ancestor: box).dy);
    }
  }

  @override
  void detach() {
    area?._report(this, null);
    super.detach();
  }
}
