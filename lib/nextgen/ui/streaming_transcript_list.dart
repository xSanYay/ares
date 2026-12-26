import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A reversed list that keeps a laid-out row in place while a reply grows.
class StreamingTranscriptList extends ListView {
  StreamingTranscriptList({
    super.key,
    required super.controller,
    required super.padding,
    required this.preserveReading,
    this.firstReadingIndex = 0,
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
    required ChildIndexGetter findChildIndexCallback,
  }) : super.builder(
         reverse: true,
         itemCount: itemCount,
         itemBuilder: itemBuilder,
         findChildIndexCallback: findChildIndexCallback,
       );

  final bool Function() preserveReading;

  /// Skips rows before the transcript, such as the current turn's status.
  final int firstReadingIndex;

  @override
  Widget buildChildLayout(BuildContext context) => _ReadingSliver(
    delegate: childrenDelegate,
    preserveReading: preserveReading,
    firstReadingIndex: firstReadingIndex,
  );
}

class _ReadingSliver extends SliverList {
  const _ReadingSliver({
    required super.delegate,
    required this.preserveReading,
    required this.firstReadingIndex,
  });

  final bool Function() preserveReading;
  final int firstReadingIndex;

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderReadingSliver(
        childManager: context as SliverMultiBoxAdaptorElement,
        preserveReading: preserveReading,
        firstReadingIndex: firstReadingIndex,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReadingSliver renderObject,
  ) {
    renderObject.preserveReading = preserveReading;
    renderObject.firstReadingIndex = firstReadingIndex;
  }
}

class _RenderReadingSliver extends RenderSliverList {
  _RenderReadingSliver({
    required super.childManager,
    required this.preserveReading,
    required this.firstReadingIndex,
  });

  bool Function() preserveReading;
  int firstReadingIndex;
  Map<RenderBox, double> _visible = {};
  double? _previousOffset;
  double? _previousViewport;

  @override
  void performLayout() {
    super.performLayout();
    final layout = geometry!;
    if (layout.scrollOffsetCorrection != null) return;
    final offset = constraints.scrollOffset;
    final viewport = constraints.viewportMainAxisExtent;
    final preserve =
        _previousOffset == offset &&
        _previousViewport == viewport &&
        preserveReading();
    final visible = <RenderBox, double>{};
    var anchorEnd = double.infinity;
    var delta = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (indexOf(child) < firstReadingIndex) continue;
      final start = childScrollOffset(child);
      if (start == null) continue;
      final end = start + child.size.height;
      if (preserve) {
        final previousEnd = _visible[child];
        if (previousEnd != null && previousEnd < anchorEnd) {
          anchorEnd = previousEnd;
          delta = end - previousEnd;
        }
      }
      if (end > offset && start < offset + constraints.remainingPaintExtent) {
        // In a reversed list the end coordinate is the row's visual top.
        visible[child] = end;
      }
    }
    _visible = visible;
    _previousOffset = offset;
    _previousViewport = viewport;
    // Leave short conversations pinned to the bottom until they fill the
    // viewport. A negative offset would expose space before the newest row.
    final correction = delta.clamp(-offset, double.infinity).toDouble();
    if (correction.abs() > 0.5 &&
        (offset > 0 || layout.scrollExtent > viewport)) {
      geometry = SliverGeometry(scrollOffsetCorrection: correction);
    }
  }
}
