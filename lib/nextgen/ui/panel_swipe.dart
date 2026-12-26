import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Opens a chat-side panel on a short horizontal swipe or a quick flick.
/// Nested scroll views and selection gestures keep their own recognizers.
class NgPanelSwipe extends StatefulWidget {
  const NgPanelSwipe({
    super.key,
    this.onRight,
    this.onLeft,
    required this.child,
  });

  final VoidCallback? onRight;
  final VoidCallback? onLeft;
  final Widget child;

  @override
  State<NgPanelSwipe> createState() => _NgPanelSwipeState();
}

class _NgPanelSwipeState extends State<NgPanelSwipe> {
  double _distance = 0;
  bool _startsInside = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onLeft == null && widget.onRight == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: (details) {
        _distance = 0;
        final insets = MediaQuery.systemGestureInsetsOf(context);
        final x = details.globalPosition.dx;
        _startsInside =
            x >= insets.left &&
            x <= MediaQuery.sizeOf(context).width - insets.right;
      },
      onHorizontalDragUpdate: (details) => _distance += details.delta.dx,
      onHorizontalDragEnd: (details) {
        if (!_startsInside) return;
        final velocity = details.primaryVelocity ?? 0;
        final flick =
            _distance.abs() >= kTouchSlop &&
            velocity.abs() >= 450 &&
            velocity.sign == _distance.sign;
        if (_distance.abs() < 36 && !flick) return;
        if (_distance > 0) {
          widget.onRight?.call();
        } else {
          widget.onLeft?.call();
        }
      },
      child: widget.child,
    );
  }
}
