import 'package:flutter/widgets.dart';

/// In a reversed transcript, new content extends the bottom, pushing older
/// text up. Offset that growth once when the reader has scrolled away.
class StreamingScrollPhysics extends ScrollPhysics {
  const StreamingScrollPhysics({required this.preserveReading, super.parent});

  final bool preserveReading;

  @override
  StreamingScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      StreamingScrollPhysics(
        preserveReading: preserveReading,
        parent: buildParent(ancestor),
      );

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final growth = newPosition.maxScrollExtent - oldPosition.maxScrollExtent;
    if (preserveReading &&
        velocity == 0 &&
        oldPosition.pixels == newPosition.pixels &&
        oldPosition.extentBefore > 24 &&
        !oldPosition.outOfRange &&
        oldPosition.viewportDimension == newPosition.viewportDimension &&
        growth.isFinite &&
        growth > 0) {
      return newPosition.pixels + growth;
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}
