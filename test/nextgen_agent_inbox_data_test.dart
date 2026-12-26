import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/nextgen/data/agent_inbox.dart';

Session _session({bool unread = true, double? lastReadAt}) => Session(
  id: 'session-1',
  title: 'Agent chat',
  model: 'test',
  source: 'desktop',
  messageCount: 4,
  isActive: false,
  preview: 'recent activity',
  startedAt: 100,
  lastActive: 500,
  unread: unread,
  lastReadAt: lastReadAt,
);

Session _cronOutput({
  String preview = 'completed output',
  double lastActive = 200,
  bool unread = false,
  double? lastReadAt,
}) => Session(
  id: 'cron_output:job:run-1',
  title: 'Nightly report',
  model: 'test',
  source: 'cron_output',
  messageCount: 0,
  isActive: false,
  preview: preview,
  startedAt: 100,
  lastActive: lastActive,
  unread: unread,
  lastReadAt: lastReadAt,
);

void main() {
  group('agent inbox timestamp normalization', () {
    test('accepts seconds, milliseconds, and ISO timestamps', () {
      expect(
        ngAgentInboxTimestamp(1700000000),
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      expect(
        ngAgentInboxTimestamp(1700000000000),
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
      expect(
        ngAgentInboxTimestamp('2023-11-14T22:13:20Z'),
        DateTime.utc(2023, 11, 14, 22, 13, 20),
      );
      expect(ngAgentInboxTimestamp('bad'), isNull);
      expect(ngAgentInboxTimestamp(double.nan), isNull);
    });
  });

  group('exact unread agent messages', () {
    final history = [
      {'role': 'assistant', 'timestamp': 99, 'content': 'old reply'},
      {'role': 'user', 'timestamp': 110, 'content': 'incoming prompt'},
      {
        'role': 'assistant',
        'timestamp': 120,
        'message_id': 'reply-1',
        'content': 'first reply',
      },
      {'role': 'user', 'timestamp': 125, 'content': 'next prompt'},
      {'role': 'assistant', 'timestamp': 130, 'content': 'Let me check.'},
      {'role': 'tool', 'timestamp': 135, 'content': 'tool details'},
      {
        'role': 'assistant',
        'timestamp': 140,
        'message_id': 'reply-2',
        'content': 'second reply',
      },
    ];

    test('uses shared watermark and includes exact assistant replies only', () {
      final items = ngAgentInboxItemsForSession(
        _session(lastReadAt: 100),
        history,
        profile: 'work',
      );
      expect(items.map((item) => item.messageIdentity), ['reply-1', 'reply-2']);
      expect(items.map((item) => item.preview), [
        'first reply',
        'second reply',
      ]);
      expect(items.every((item) => item.isUnread), isTrue);
      expect(items.every((item) => item.profile == 'work'), isTrue);
      expect(
        items.every((item) => item.kind == AgentInboxMessageKind.agentReply),
        isTrue,
      );
    });

    test(
      'shared unread flag alone selects only the newest assistant reply',
      () {
        final items = ngAgentInboxItemsForSession(
          _session(),
          history,
          profile: null,
        );
        expect(items, hasLength(1));
        expect(items.single.messageIdentity, 'reply-2');
      },
    );

    test('does not infer unread from ordinary recent activity', () {
      final items = ngAgentInboxItemsForSession(
        _session(unread: false, lastReadAt: 1),
        history,
        profile: null,
      );
      expect(items, isEmpty);
    });

    test('excludes replies at or before the shared read watermark', () {
      final items = ngAgentInboxItemsForSession(
        _session(lastReadAt: 130),
        history,
        profile: null,
      );
      expect(items.map((item) => item.messageIdentity), ['reply-2']);
    });

    test('a named profile keeps only replies beyond its local cursor', () {
      final items = ngAgentInboxItemsForSession(
        _session(lastReadAt: 1),
        history,
        profile: 'finance-advisor',
        locallyReadAt: 130,
      );
      expect(items.map((item) => item.messageIdentity), ['reply-2']);
    });
  });

  group('cron output read state', () {
    test('recent completed runs with no preview still appear', () {
      expect(ngIsUnreadCronOutput(_cronOutput(), recentSince: 150), isTrue);
      expect(ngIsUnreadCronOutput(_cronOutput(), recentSince: 250), isFalse);
      expect(
        ngIsUnreadCronOutput(_cronOutput(preview: ''), recentSince: 150),
        isTrue,
      );
      expect(
        ngIsUnreadCronOutput(
          _cronOutput(lastActive: 200),
          recentSince: 150,
          locallyReadAt: 201,
        ),
        isFalse,
      );
    });

    test('shared unread metadata takes precedence over a local baseline', () {
      expect(
        ngIsUnreadCronOutput(
          _cronOutput(unread: true, lastReadAt: 0),
          recentSince: 250,
        ),
        isTrue,
      );
      expect(
        ngIsUnreadCronOutput(
          _cronOutput(unread: false, lastReadAt: 100),
          recentSince: 150,
        ),
        isFalse,
      );
    });
  });

  group('cron result chat scoping', () {
    final result = AgentInboxItem(
      profile: 'finance-advisor',
      sessionId: 'cron_output:daily-finance:run-1',
      title: 'Daily finance',
      preview: 'Finance update',
      timestamp: DateTime.utc(2026, 12, 22, 8),
      kind: AgentInboxMessageKind.cron,
      isUnread: true,
    );

    test('does not project a profile result into a new or different chat', () {
      expect(ngCronResultBelongsToChat(result, chatSessionId: null), isFalse);
      expect(
        ngCronResultBelongsToChat(result, chatSessionId: 'new-chat'),
        isFalse,
      );
    });

    test(
      'keeps the result in its run session or mapped delivery transcript',
      () {
        expect(
          ngCronResultBelongsToChat(result, chatSessionId: result.sessionId),
          isTrue,
        );
        expect(
          ngCronResultBelongsToChat(
            result,
            chatSessionId: 'delivered-chat',
            hasTranscriptDelivery: true,
          ),
          isTrue,
        );
      },
    );
  });
}
