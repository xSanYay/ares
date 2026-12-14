import 'package:flutter/material.dart';

import '../nextgen_preferences.dart';
import '../nextgen_l10n.dart';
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

  BoxDecoration frameDecoration(NgColors colors, {bool agent = false}) =>
      BoxDecoration(
        color: colors.input,
        borderRadius: BorderRadius.circular(
          agent || this == NgComposerLayout.spacious ? NgRadii.lg : NgRadii.xl,
        ),
        border: Border.all(color: colors.stroke),
      );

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

class NgComposerLayoutPreview extends StatelessWidget {
  const NgComposerLayoutPreview({super.key, required this.layout});

  final NgComposerLayout layout;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    return Semantics(
      label: '${layout.label} composer preview',
      child: ExcludeSemantics(
        child: Container(
          decoration: layout.frameDecoration(colors),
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
              layout.toolbar(
                colors,
                SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        Icon(Icons.add_circle_outline, color: colors.text2),
                        const SizedBox(width: 10),
                        Icon(Icons.auto_awesome, color: colors.text2, size: 18),
                        const Spacer(),
                        Icon(Icons.mic_rounded, color: colors.text2),
                        const SizedBox(width: 8),
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: colors.accent,
                          foregroundColor: colors.onAccent,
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
