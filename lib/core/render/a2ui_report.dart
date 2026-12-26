import 'package:flutter/material.dart';

import '../widgets/markdown_code_block.dart';
import '../widgets/report_markdown.dart';
import 'a2ui_preview.dart';

/// Scheduled reports bypass the assistant transcript, but use the same card
/// renderer. A Digest preview can display a form without owning its actions.
class A2uiReport extends StatelessWidget {
  const A2uiReport({
    required this.text,
    required this.style,
    this.openLinks = false,
    this.onIntent,
    super.key,
  });

  final String text;
  final TextStyle style;
  final bool openLinks;
  final Future<void> Function(String prompt)? onIntent;

  @override
  Widget build(BuildContext context) {
    Widget prose(String value) =>
        ReportMarkdown(text: value, style: style, openLinks: openLinks);

    if (!text.contains('```a2ui')) return prose(text);
    final blocks = splitMarkdownCodeBlocks(text, selectable: false);
    if (!blocks.whereType<MarkdownCodeBlock>().any(
      (block) => block.language == 'a2ui',
    )) {
      return prose(text);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final block in blocks)
          switch (block) {
            MarkdownCodeBlock(language: 'a2ui', :final code) => A2uiPreview(
              code: code,
              fallback: block,
              onIntent: onIntent,
            ),
            final Widget widget => widget,
            final String value when value.trim().isNotEmpty => prose(value),
            _ => const SizedBox.shrink(),
          },
      ],
    );
  }
}
