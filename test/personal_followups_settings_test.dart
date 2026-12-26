import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/agent_inbox.dart';
import 'package:hermes_android/nextgen/data/seen_chats.dart';
import 'package:hermes_android/nextgen/ui/personal_followups_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/parallel_workspace_fixture.dart';

class _FollowupsFixture extends ParallelFixture {
  _FollowupsFixture() : super(profile: 'personal', dashboard: true);
  final edits = <Object?>[];
  var runLimit = '';

  @override
  MockClient client() => MockClient((request) async {
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    if (request.url.path.startsWith('/api/cron/')) {
      expect(request.url.queryParameters['profile'], 'personal');
    }
    Object data = {};
    switch (request.url.path) {
      case '/api/cron/jobs':
        data = [
          {
            'id': 'followups',
            'script': 'personal_followups.py',
            'name': 'Personal follow-ups',
            'deliver': 'inbox',
            'schedule': {'expr': '15 9-18 * * *'},
          },
        ];
      case '/api/cron/delivery-targets':
        data = {
          'targets': [
            {'id': 'signal', 'name': 'Signal', 'home_target_set': true},
            {'id': 'slack', 'name': 'Slack', 'home_target_set': false},
          ],
        };
      case '/api/cron/jobs/followups':
        expect(request.method, 'PUT');
        edits.add(jsonDecode(request.body));
      case '/api/sessions':
        data = {
          'sessions': [
            {
              'id': 'older',
              'title': 'Older',
              'source': 'local',
              'last_active': now - 150,
            },
            {
              'id': 'latest',
              'title': 'Latest',
              'source': 'local',
              'last_active': now - 30,
            },
            {
              'id': 'tg',
              'title': 'DM',
              'source': 'telegram',
              'last_active': now - 10,
            },
          ],
          'total': 3,
        };
      case '/api/cron/jobs/followups/runs':
        runLimit = request.url.queryParameters['limit']!;
        data = {
          'runs': [
            {
              'id': 'run-1',
              'source': 'cron',
              'started_at': now - 60,
              'is_active': false,
            },
            {
              'id': 'run-2',
              'source': 'cron',
              'started_at': now - 90,
              'is_active': false,
            },
            {
              'id': 'old-run',
              'source': 'cron',
              'started_at': now - 90000,
              'is_active': false,
            },
          ],
        };
      case '/api/sessions/run-1/messages':
      case '/api/sessions/run-2/messages':
        data = {
          'messages': [
            {
              'role': 'assistant',
              'content': 'Send the form?',
              'timestamp': now - 60,
            },
          ],
        };
    }
    return http.Response(
      jsonEncode(data),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('settings edits frequency and adds a configured destination', (
    tester,
  ) async {
    final fixture = _FollowupsFixture();
    final gateway = ParallelFixtureGateway(fixture);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PersonalFollowupsSettings(gateway: gateway)),
      ),
    );
    await tester.tap(find.text('Personal follow-ups'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Slack'), findsNothing);
    await tester.tap(find.text('10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Also send to Signal'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(fixture.edits, [
      {
        'updates': {'schedule': '15,45 9-18 * * *', 'deliver': 'inbox,signal'},
      },
    ]);
  });

  test(
    'all recent follow-ups have one existing Personal chat destination',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fixture = _FollowupsFixture();
      final gateway = ParallelFixtureGateway(fixture);
      addTearDown(gateway.dispose);
      final inbox = NextGenAgentInbox(
        gateway,
        NgSeenStore(
          await SharedPreferences.getInstance(),
          gateway.connection.id,
        ),
      );
      final snapshot = await inbox.load();
      expect(snapshot.errors, isEmpty);
      expect(fixture.runLimit, '40');
      expect(
        snapshot.messages.map((item) => item.sessionId),
        unorderedEquals(['run-1', 'run-2']),
      );
      for (final item in snapshot.messages) {
        expect(item.deliveryChatId, 'latest');
        expect(
          ngCronResultBelongsToChat(item, chatSessionId: 'latest'),
          isTrue,
        );
        expect(
          ngCronResultBelongsToChat(item, chatSessionId: 'older'),
          isFalse,
        );
        expect(
          ngCronResultBelongsToChat(item, chatSessionId: item.sessionId),
          isFalse,
        );
      }
    },
  );
}
