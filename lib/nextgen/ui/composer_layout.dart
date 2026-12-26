import 'package:flutter/material.dart';

import '../nextgen_l10n.dart';
import '../nextgen_preferences.dart';
import '../theme/nextgen_theme.dart';

extension NgComposerLayoutStyle on NgComposerLayout {
  String get label => switch (this) {
    NgComposerLayout.compact => 'Compact',
    NgComposerLayout.spacious => 'Spacious',
  };

  EdgeInsets get editorPadding => switch (this) {
    NgComposerLayout.compact => const EdgeInsets.fromLTRB(12, 12, 12, 6),
    NgComposerLayout.spacious => const EdgeInsets.fromLTRB(14, 16, 14, 14),
  };

  Widget toolbar(NgColors colors, Widget child) {
    if (this == NgComposerLayout.compact) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.stroke)),
      ),
      child: child,
    );
  }
}

/// The editor and its controls share one visible boundary.
class NgComposerFrame extends StatelessWidget {
  const NgComposerFrame({
    super.key,
    required this.layout,
    required this.padding,
    required this.child,
    this.focusNode,
    this.floating = false,
    this.expanded = true,
  });

  final NgComposerLayout layout;
  final EdgeInsetsGeometry padding;
  final Widget child;
  final FocusNode? focusNode;
  final bool floating;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final node = focusNode;
    final colors = NgColors.of(context);
    Widget frame(Widget? child) => Container(
      decoration: BoxDecoration(
        color: floating ? colors.surface2 : colors.input,
        borderRadius: BorderRadius.circular(
          floating
              ? (expanded ? NgRadii.xl : NgRadii.lg)
              : (layout == NgComposerLayout.spacious ? NgRadii.lg : NgRadii.xl),
        ),
        border: Border.all(
          color: node?.hasFocus == true
              ? colors.accentText
              : (floating ? colors.stroke : colors.strokeStrong),
        ),
        boxShadow: floating
            ? const [
                BoxShadow(
                  color: Color(0x24000000),
                  blurRadius: 18,
                  offset: Offset(0, 4),
                ),
              ]
            : null,
      ),
      padding: padding,
      child: child,
    );

    if (node == null) return frame(child);
    return ListenableBuilder(
      listenable: node,
      child: child,
      builder: (context, child) => frame(child),
    );
  }
}

/// Lets messages scroll behind the top edge of the raised composer while
/// reserving enough inset for the newest message to remain readable.
class NgFloatingComposerLayout extends MultiChildLayoutDelegate {
  NgFloatingComposerLayout(this.stripMaxHeight);

  static const transcript = 'transcript';
  static const strip = 'strip';
  static const overlap = 24.0;
  final double stripMaxHeight;

  @override
  void performLayout(Size size) {
    final composer = layoutChild(
      strip,
      BoxConstraints.tightFor(
        width: size.width,
      ).copyWith(minHeight: 0, maxHeight: stripMaxHeight),
    );
    final inset = (composer.height - overlap).clamp(0.0, size.height);
    layoutChild(
      transcript,
      BoxConstraints.tight(Size(size.width, size.height - inset)),
    );
    positionChild(transcript, Offset.zero);
    positionChild(strip, Offset(0, size.height - composer.height));
  }

  @override
  bool shouldRelayout(NgFloatingComposerLayout oldDelegate) =>
      oldDelegate.stripMaxHeight != stripMaxHeight;
}

ButtonStyle ngComposerSendStyle(NgColors colors) => IconButton.styleFrom(
  backgroundColor: colors.inverse,
  foregroundColor: colors.onInverse,
  disabledBackgroundColor: colors.surface3,
  disabledForegroundColor: colors.text3,
);

class NgComposerLayoutPreview extends StatelessWidget {
  const NgComposerLayoutPreview({
    super.key,
    required this.layout,
    this.floating = false,
  });

  final NgComposerLayout layout;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    return Semantics(
      label: '${layout.label} composer preview',
      child: ExcludeSemantics(
        child: NgComposerFrame(
          layout: layout,
          floating: floating,
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: layout.editorPadding,
                child: Text(
                  ngL.ng_message_hermes,
                  style: NgType.body.copyWith(color: colors.textMuted),
                ),
              ),
              (floating ? NgComposerLayout.compact : layout).toolbar(
                colors,
                SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Icon(
                          floating
                              ? Icons.add_rounded
                              : Icons.add_circle_outline,
                          color: colors.text2,
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          floating ? Icons.tune_rounded : Icons.auto_awesome,
                          color: colors.text2,
                          size: 18,
                        ),
                        const Spacer(),
                        Icon(Icons.mic_rounded, color: colors.text2),
                        const SizedBox(width: 8),
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: colors.inverse,
                          foregroundColor: colors.onInverse,
                          child: const Icon(
                            Icons.arrow_upward_rounded,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
