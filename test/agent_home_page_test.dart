import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/ui/agent_home_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ReconnectGateway extends NextGenGateway {
  _ReconnectGateway(super.connection, {required super.dashboard});

  final reconnects = StreamController<void>.broadcast();

  @override
  Stream<void> get reconnected => reconnects.stream;

  @override
  void dispose() {
    unawaited(reconnects.close());
    super.dispose();
  }
}

void main() {
  testWidgets('profile home opens an agent or an exact unread chat', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = ConnectionManager(prefs);
    final connection = SavedConnection(
      id: 'agents-home-fixture',
      label: 'Test gateway',
      host: 'gateway.example',
      port: 443,
      apiKey: '',
      useHttps: true,
      desktopGatewayUrl: 'https://gateway.example',
      singleLogin: true,
      dashboardProxied: true,
    );
    var journalTranscriptReads = 0;
    final scheduledAt = DateTime.now().millisecondsSinceEpoch / 1000;
    var online = false;
    final gateway = _ReconnectGateway(
      connection,
      dashboard: DashboardClient.fromConnection(
        connection,
        httpClient: MockClient((request) async {
          if (!online) return http.Response('{}', 503);
          final profile = request.url.queryParameters['profile'];
          if (request.url.path == '/api/sessions/unseen-session/messages') {
            journalTranscriptReads++;
          }
          final data = switch (request.url.path) {
            '/api/profiles' => {
              'profiles': [
                {'name': 'default'},
                {'name': 'devsan'},
                {'name': 'finance-advisor'},
                {'name': 'journal'},
                {'name': 'learning'},
                {'name': 'personal'},
              ],
            },
            '/api/sessions' => {
              'sessions': [
                if (profile == 'journal')
                  {
                    'id': 'unseen-session',
                    'title': 'Unseen journal',
                    'unread': true,
                    'last_read_at': 1749999900,
                    'last_active': 1750000000,
                  },
                if (profile == 'finance-advisor')
                  {
                    'id': 'current-finance',
                    'title': 'Current finance chat',
                    'unread': false,
                    'last_active': 1750000000,
                  },
              ],
            },
            '/api/sessions/unseen-session/messages' => {
              'messages': [
                {
                  'id': 'reply-1',
                  'role': 'assistant',
                  'content': 'The journal update is ready.',
                  'timestamp': 1750000000,
                },
              ],
            },
            '/api/sessions/search' => {
              'results': profile == 'finance-advisor'
                  ? [
                      {
                        'session_id': 'old-finance-delivery',
                        'source': 'desktop',
                      },
                      {
                        'session_id': 'matching-finance-delivery',
                        'source': 'desktop',
                      },
                    ]
                  : [],
            },
            '/api/sessions/old-finance-delivery/messages' ||
            '/api/sessions/matching-finance-delivery/messages' => {
              'messages': [
                {
                  'id': 'delivery',
                  'role': 'user',
                  'content':
                      '[Cron delivery: Daily finance]\n**Finance update**',
                  'timestamp': request.url.path.contains('old-')
                      ? scheduledAt - 86400
                      : scheduledAt,
                },
              ],
            },
            '/api/cron/jobs' => {
              'jobs': profile == 'finance-advisor'
                  ? [
                      {'id': 'daily-finance', 'name': 'Daily finance'},
                    ]
                  : [],
            },
            '/api/cron/jobs/daily-finance/runs' => {
              'runs': [
                {
                  'id': 'cron_output:daily-finance:exec:0',
                  'title': 'Script-only run',
                  'source': 'cron_output',
                  'is_active': false,
                  'started_at': scheduledAt,
                },
                {
                  'id': 'cron_output:daily-finance:exec:1',
                  'title': 'Read run',
                  'source': 'cron_output',
                  'preview': '**Already read**',
                  'is_active': false,
                  'unread': false,
                  'last_read_at': DateTime.now().millisecondsSinceEpoch / 1000,
                  'started_at': DateTime.now().millisecondsSinceEpoch / 1000,
                },
              ],
            },
            _ => <String, dynamic>{},
          };
          return http.Response(
            jsonEncode(data),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    addTearDown(gateway.dispose);
    final opened = <(String?, String?)>[];
    final workspaceOpened = <(String?, String?)>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgAgentHomePage(
            onOpenAgent: (_, profile, sessionId) async {
              opened.add((profile, sessionId));
            },
            onOpenWorkspaceChat: (_, profile, sessionId) async {
              workspaceOpened.add((profile, sessionId));
            },
            workspaceChat: const Center(child: Text('Current conversation')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Server default'), findsNothing);
    online = true;
    gateway.reconnects.add(null);
    // Transcript parsing uses an isolate. Let the real event loop service it.
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Digest'), findsOneWidget);
    expect(find.text('New chat'), findsNothing);
    final unreadHeading = find.text('Unread messages');
    expect(unreadHeading, findsOneWidget);
    expect(find.bySemanticsLabel('Finance, 1 unread'), findsOneWidget);
    expect(find.bySemanticsLabel('Journal, 1 unread'), findsOneWidget);
    expect(find.bySemanticsLabel('All, 2 unread'), findsOneWidget);
    expect(journalTranscriptReads, 1);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(journalTranscriptReads, 1);
    final financeMessage = find.text('Daily finance');
    final journalMessage = find.text('Unseen journal');
    expect(financeMessage, findsOneWidget);
    expect(journalMessage, findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Journal, 1 unread'));
    await tester.pumpAndSettle();
    expect(financeMessage, findsNothing);
    expect(journalMessage, findsOneWidget);
    final financeFilter = find.bySemanticsLabel('Finance, 1 unread');
    await tester.tap(financeFilter);
    await tester.pumpAndSettle();
    expect(financeMessage, findsOneWidget);
    expect(journalMessage, findsNothing);
    await tester.tap(find.bySemanticsLabel('All, 2 unread'));
    await tester.pumpAndSettle();
    expect(financeMessage, findsOneWidget);
    expect(journalMessage, findsOneWidget);
    await tester.tap(find.byTooltip('Open recent profile'));
    expect(opened.removeLast(), ('personal', null));
    await NextGenPreferences.setRecentAgentChat(
      prefs,
      connection.id,
      profile: 'journal',
      sessionId: 'recent-chat',
    );
    await tester.tap(find.byTooltip('Open recent profile'));
    expect(opened.removeLast(), ('journal', 'recent-chat'));

    await tester.drag(unreadHeading, const Offset(-140, 0));
    await tester.pumpAndSettle();
    final workspaceChat = find.text('Current conversation');
    expect(workspaceChat, findsOneWidget);
    expect(find.text('Digest'), findsNothing);
    expect(find.byType(SegmentedButton), findsNothing);
    expect(workspaceOpened, [('journal', 'recent-chat')]);
    expect(find.text('Default'), findsOneWidget);
    expect(find.text('Server default'), findsNothing);
    expect(
      tester
          .getRect(find.byKey(const ValueKey('ng-workspace-profile-switcher')))
          .top,
      greaterThan(tester.getRect(workspaceChat).bottom),
    );
    expect(unreadHeading, findsNothing);
    await tester.tap(find.text('Journal'));
    expect(workspaceOpened.last, ('journal', 'unseen-session'));
    expect(find.byTooltip('Conversations'), findsNothing);
    expect(find.byTooltip('Scheduled results'), findsNothing);
    final switcherJournal = find.text('Journal');
    final reorder = await tester.startGesture(
      tester.getCenter(switcherJournal),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await reorder.moveBy(const Offset(-115, 0));
    await tester.pumpAndSettle();
    await reorder.up();
    await tester.pumpAndSettle();
    final order = prefs.getStringList(
      'nextgen.workspace_profiles.${connection.id}',
    )!;
    expect(
      order.indexOf('journal'),
      lessThan(order.indexOf('finance-advisor')),
    );
    await tester.drag(workspaceChat, const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(unreadHeading, findsOneWidget);
    await tester.drag(unreadHeading, const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(find.text('Personal'), findsOneWidget);
    await tester.tap(find.text('DevSan'));
    expect(opened, [('devsan', null)]);
    await tester.drag(find.text('Learning'), const Offset(0, -140));
    await tester.pumpAndSettle();
    expect(unreadHeading, findsOneWidget);
    await tester.tap(find.text('Unseen journal'));
    expect(opened, [('devsan', null), ('journal', 'unseen-session')]);
    await tester.drag(find.text('Unseen journal'), const Offset(-270, 0));
    await tester.pumpAndSettle();
    expect(find.text('Unseen journal'), findsNothing);
    expect(find.bySemanticsLabel('Journal, 0 unread'), findsOneWidget);
    expect(opened, [('devsan', null), ('journal', 'unseen-session')]);
    await tester.tap(find.text('Daily finance'));
    await tester.pumpAndSettle();
    expect(opened.last, ('finance-advisor', 'matching-finance-delivery'));
    expect(find.text('Already read', findRichText: true), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
