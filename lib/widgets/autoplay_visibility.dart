// SPDX-FileCopyrightText: 2026-Present Contributors to HairyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Reports whether [child] is mostly inside its scrollable's viewport, its
/// route is the topmost one and the app is in the foreground.
class AutoplayVisibility extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool> onActiveChanged;
  final double threshold;

  const AutoplayVisibility({
    required this.child,
    required this.onActiveChanged,
    this.threshold = 0.5,
    super.key,
  });

  @override
  State<AutoplayVisibility> createState() => _AutoplayVisibilityState();
}

class _AutoplayVisibilityState extends State<AutoplayVisibility>
    with WidgetsBindingObserver {
  ScrollPosition? _position;
  bool _active = false;
  bool _foreground = true;
  bool _checkScheduled = false;
  bool _routeCurrent = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_schedule);
      _position = position?..addListener(_schedule);
    }
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _schedule();
  }

  @override
  void didUpdateWidget(AutoplayVisibility oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _position?.removeListener(_schedule);
    super.dispose();
  }

  void _schedule() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (mounted) _check();
    });
  }

  double _visibleFraction() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return 0;
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return 1;
    final area = box.size.width * box.size.height;
    if (area <= 0) return 0;
    final origin = box.localToGlobal(Offset.zero, ancestor: viewport);
    final rect = (origin & box.size).intersect(Offset.zero & viewport.size);
    if (rect.width <= 0 || rect.height <= 0) return 0;
    return rect.width * rect.height / area;
  }

  void _check() {
    final active =
        _foreground && _routeCurrent && _visibleFraction() >= widget.threshold;
    if (active == _active) return;
    _active = active;
    widget.onActiveChanged(active);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
