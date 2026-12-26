import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/cron_notification_worker.dart';

void main() {
  bool hasReply(String content) => cronResultHasReply([
    {'role': 'assistant', 'content': content},
  ]);

  test('silent scheduled replies do not trigger a notification', () {
    for (final response in [
      '',
      ' [ SILENT ] ',
      '[SILENT] No changes detected',
      'No changes detected\nNO REPLY',
      '```text\n[​SILENT]\n```',
      '【静默】',
      '沉默。',
    ]) {
      expect(hasReply(response), isFalse, reason: response);
    }
  });

  test('visible scheduled replies may mention silence or contain code', () {
    for (final response in [
      'The task finished.',
      'Silent retry succeeded.',
      'Run status: [SILENT] is a reserved marker.',
      '```sh\necho done\n```',
    ]) {
      expect(hasReply(response), isTrue, reason: response);
    }
  });

  test('the latest assistant reply decides whether the run is silent', () {
    expect(
      cronResultHasReply([
        {'role': 'assistant', 'content': 'Checking.'},
        {'role': 'tool', 'content': 'Finished.'},
        {'role': 'assistant', 'content': '[SILENT]'},
      ]),
      isFalse,
    );
    expect(
      cronResultHasReply([
        {'role': 'user', 'content': 'Check the status.'},
        {'role': 'tool', 'content': 'Finished.'},
      ]),
      isFalse,
    );
  });
}
