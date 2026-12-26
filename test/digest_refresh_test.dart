import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/agent_inbox.dart';
import 'package:hermes_android/nextgen/data/seen_chats.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/parallel_workspace_fixture.dart';

class _InboxFixture extends ParallelFixture {
  _InboxFixture() : super(profile: 'personal', dashboard: true);
  int outstanding = 0;
  int peak = 0;
  final arrivals = <String>[];
  final gate = Completer<void>();
  final secondProfile = Completer<void>();

  @override
  MockClient client() => MockClient((request) async {
    final profile = request.url.queryParameters['profile']!;
    final path = request.url.path;
    final now = DateTime.now().millisecondsSinceEpoch / 1000;
    outstanding++;
    if (peak < outstanding) peak = outstanding;
    try {
      if (path == '/api/sessions') {
        arrivals.add(profile);
        if (arrivals.length == 2) secondProfile.complete();
        await gate.future;
      }
      await Future<void>.delayed(const Duration(milliseconds: 3));
      if (profile == 'offline') return http.Response('{}', 503);
      final Object data = switch (path) {
        '/api/sessions' => {
          'sessions': [
            {
              'id': 'cron_output:skip',
              'source': 'cron_output',
              'started_at': now,
              'is_active': false,
              'preview': '[SILENT]',
            },
          ],
          'total': 1,
        },
        '/api/cron/jobs' => {
          'jobs': [
            for (var i = 0; i < 5; i++) {'id': 'job-$i', 'name': 'Job $i'},
          ],
        },
        _ when path.endsWith('/runs') => {
          'runs': [
            {
              'id': 'cron_output:${request.url.pathSegments[3]}',
              'source': 'cron_output',
              'started_at': now,
              'is_active': false,
              'preview': path.contains('job-0')
                  ? 'NO_REPLY'
                  : 'Check your calendar',
            },
            if (path.contains('job-1'))
              {
                'id': 'silent-run',
                'source': 'cron',
                'started_at': now,
                'is_active': false,
                'preview': 'Private prompt',
              },
          ],
        },
        _ when path.endsWith('/messages') => {
          'messages': [
            {'role': 'assistant', 'content': '[SILENT]', 'timestamp': now},
          ],
        },
        _ => {},
      };
      return http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json'},
      );
    } finally {
      outstanding--;
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Digest overlaps two profile reads, caps requests and omits silent output',
    () async {
      SharedPreferences.setMockInitialValues({});
      final fixture = _InboxFixture();
      final gateway = ParallelFixtureGateway(fixture);
      addTearDown(gateway.dispose);
      final inbox = NextGenAgentInbox(
        gateway,
        NgSeenStore(
          await SharedPreferences.getInstance(),
          fixture.connection.id,
        ),
      );
      final pending = inbox.load(
        profiles: ['personal', 'work', 'offline', 'personal'],
      );
      try {
        await fixture.secondProfile.future.timeout(const Duration(seconds: 3));
        expect(fixture.arrivals, ['personal', 'work']);
      } finally {
        fixture.gate.complete();
      }
      final result = await pending;
      expect(fixture.peak, inInclusiveRange(2, 4));
      expect(fixture.arrivals, ['personal', 'work', 'offline']);
      expect(result.errors.keys, everyElement(startsWith('offline:')));
      expect(result.errors, isNotEmpty);
      expect(result.messages.length, 8);
      expect(
        result.messages.map((item) => item.preview),
        everyElement('Check your calendar'),
      );
      expect(result.messages.map((item) => item.profile).toSet(), {
        'personal',
        'work',
      });
    },
  );
}
