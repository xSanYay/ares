import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

MarkdownStyleSheet reportMarkdownStyle(BuildContext context, TextStyle body) =>
    MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
      p: body,
      tableBody: body,
      tableHead: body.copyWith(fontWeight: FontWeight.w600),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      tableBorder: TableBorder(
        horizontalInside: BorderSide(color: Theme.of(context).dividerColor),
        bottom: BorderSide(color: Theme.of(context).dividerColor),
      ),
    );

/// Renders report text without automatically fetching images from its source.
class ReportMarkdown extends StatelessWidget {
  const ReportMarkdown({
    required this.text,
    required this.style,
    this.openLinks = false,
    super.key,
  });

  final String text;
  final TextStyle style;
  final bool openLinks;

  @override
  Widget build(BuildContext context) => MarkdownBody(
    data: text,
    extensionSet: md.ExtensionSet.gitHubFlavored,
    fitContent: false,
    sizedImageBuilder: (image) => Text(image.alt ?? ''),
    styleSheet: reportMarkdownStyle(context, style),
    onTapLink: !openLinks
        ? null
        : (_, href, _) async {
            final uri = Uri.tryParse(href ?? '');
            if (uri != null &&
                (uri.scheme == 'https' || uri.scheme == 'http')) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
  );
}
