/// Hermes marks a completed check with no user-facing output as silent.
/// Apply the same policy to notifications and to the in-app Digest.
bool scheduledReplyIsVisible(String content) {
  final lines = content
      .replaceAll(
        RegExp(r'[\u200B-\u200F\u202A-\u202E\u2060-\u206F\uFEFF]'),
        '',
      )
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (lines.isEmpty) return false;
  if (lines.length >= 3 &&
      lines.first.startsWith('```') &&
      lines.last == '```') {
    lines.removeLast();
    lines.removeAt(0);
  }
  const tokens = r'(?:SILENT|NO[_ ]REPLY|静默|沉默|审核)';
  const bracketedTokens = r'(?:SILENT|静默|沉默|审核)';
  final bracket =
      '(?:\\[\\s*$bracketedTokens\\s*\\]|【\\s*$bracketedTokens\\s*】)';
  final marker = RegExp(
    '^[`*_]*\\s*(?:$bracket|$tokens)\\s*[`*_.。!]*\$',
    caseSensitive: false,
  );
  final prefix = RegExp('^[`*_]*\\s*$bracket', caseSensitive: false);
  return !prefix.hasMatch(lines.first) &&
      !marker.hasMatch(lines.first) &&
      !marker.hasMatch(lines.last);
}
