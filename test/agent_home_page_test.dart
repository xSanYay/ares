import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/agent_inbox.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/ui/agent_digest.dart';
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
  testWidgets('Digest shows compact previews and expands one update on demand', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const preview =
        '- **Interview confirmed.**\n- [Bring your portfolio](https://example.test).';
    const body =
        '$preview\n\n## Full interview schedule\n\nThe interview starts at 2 pm.';
    final confirmed = AgentInboxItem(
      profile: 'personal',
      sessionId: 'interview',
      title: 'Interview',
      preview: preview,
      body: body,
      timestamp: DateTime(2026, 1, 3),
      kind: AgentInboxMessageKind.agentReply,
      isUnread: true,
    );
    final reminder = AgentInboxItem(
      profile: 'personal',
      sessionId: 'reminder',
      title: 'Reminder',
      preview: 'Bring identification.',
      timestamp: DateTime(2026, 1, 2),
      kind: AgentInboxMessageKind.cron,
      isUnread: true,
    );
    final opened = <AgentInboxItem>[];
    final markedRead = <AgentInboxItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AgentDigest(
            messages: [confirmed, reminder],
            profiles: const ['personal'],
            onMarkRead: markedRead.add,
            onMarkAllRead: () {},
            onRefresh: () async {},
            onOpenCard: opened.addAll,
            onFilter: (_) {},
            onNewChat: (_) {},
            isLoading: false,
            opening: false,
            triage: const SizedBox.shrink(),
            avatarBuilder: (_, _) => const CircleAvatar(),
          ),
        ),
      ),
    );

    final summary = find.text('Interview confirmed. Bring your portfolio.');
    expect(tester.widget<Text>(summary).maxLines, 2);
    expect(find.byType(MarkdownBody), findsNothing);
    await tester.tap(find.byTooltip('Expand update').first);
    await tester.pumpAndSettle();
    expect(tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data, body);
    expect(opened, isEmpty);
    expect(markedRead, isEmpty);

    await tester.tap(find.byTooltip('Expand update'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MarkdownBody>(find.byType(MarkdownBody)).data,
      reminder.preview,
    );
    expect(summary, findsOneWidget);
    await tester.tap(find.byTooltip('Collapse update'));
    await tester.pumpAndSettle();
    expect(find.byType(MarkdownBody), findsNothing);

    await tester.tap(find.text('Group'));
    await tester.pumpAndSettle();
    expect(summary, findsOneWidget);
    expect(find.byType(MarkdownBody), findsNothing);
    await tester.tap(summary);
    expect(opened, [confirmed]);
    await tester.tap(find.byTooltip('Mark as read').last);
    expect(markedRead, [reminder]);
  });

  testWidgets(
    'Digest restores a saved snapshot and fences another account',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final connection = SavedConnection(
        id: 'digest-cache',
        label: 'Test gateway',
        host: 'gateway.example',
        port: 443,
        apiKey: 'first-account',
      );
      final loadedAt = DateTime.now();
      await NgDigestCache().save(connection, (
        names: {'learning': 'Learning'},
        snapshot: NgAgentInboxSnapshot(
          profiles: ['learning'],
          messages: [
            AgentInboxItem(
              profile: 'learning',
              sessionId: 'run',
              messageIdentity: 'result',
              title: 'Morning lesson',
              preview: 'A short preview',
              timestamp: loadedAt,
              kind: AgentInboxMessageKind.cron,
              isUnread: true,
            ),
          ],
          errors: {},
          sessionsByProfile: {},
        ),
        loadedAt: loadedAt,
      ));
      final restarted = NgDigestCache();
      final cached = await restarted.restore(connection);
      expect(cached?.snapshot.messages.single.title, 'Morning lesson');
      expect(cached?.snapshot.messages.single.isUnread, isTrue);
      expect(
        await restarted.restore(
          connection.copyWith(apiKey: 'different-account'),
        ),
        isNull,
      );
      await NgDigestCache.forget(connection);
      expect(await restarted.restore(connection), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );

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
                if (profile == 'journal')
                  {
                    'id': 'second-journal-session',
                    'title': 'Second journal',
                    'unread': true,
                    'last_read_at': 1749999900,
                    'last_active': 1749999990,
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
            '/api/sessions/second-journal-session/messages' => {
              'messages': [
                {
                  'id': 'reply-2',
                  'role': 'assistant',
                  'content': '**A second journal update.**',
                  'timestamp': 1749999990,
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
    final newChats = <(String?, String?)>[];
    final sent = <(String, String)>[];
    final workspaceOpened = <(String?, String?)>[];
    final digestCache = NgDigestCache();
    var workspaceOpen = false;
    var chatsOpened = 0;
    Widget app() => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: NgScope(
        connManager: manager,
        gateway: gateway,
        digestCache: digestCache,
        sendFromDigest: (profile, text) async {
          sent.add((profile, text));
          return 'sent-session-$profile';
        },
        connections: [connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: StatefulBuilder(
          builder: (context, update) => NgAgentHomePage(
            workspaceOpen: workspaceOpen,
            onOpenChats: () => chatsOpened++,
            onCloseWorkspace: () => update(() => workspaceOpen = false),
            onNewWorkspaceChat: (_, profile, draft) async {
              newChats.add((profile, draft));
              update(() => workspaceOpen = true);
            },
            onOpenWorkspaceChat: (_, profile, sessionId) async {
              workspaceOpened.add((profile, sessionId));
              update(() => workspaceOpen = true);
            },
            workspaceChat: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => update(() => workspaceOpen = false),
                    child: const Text('Back to Digest'),
                  ),
                  const Text('Current conversation'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app());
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
    final digestHeading = find.text('Today’s Digest');
    expect(digestHeading, findsOneWidget);
    expect(find.byType(SegmentedButton<bool>), findsOneWidget);
    expect(find.bySemanticsLabel('Finance, 1 unread'), findsOneWidget);
    expect(find.bySemanticsLabel('Journal, 2 unread'), findsOneWidget);
    expect(journalTranscriptReads, 1);

    online = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    expect(find.bySemanticsLabel('Journal, 2 unread'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    online = true;

    final financeMessage = find.text('Daily finance');
    final journalMessage = find.text('Unseen journal');
    expect(financeMessage, findsOneWidget);
    expect(journalMessage, findsOneWidget);
    final journalFilter = find.bySemanticsLabel('Journal, 2 unread');
    await tester.tap(journalFilter);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(financeMessage, findsNothing);
    expect(journalMessage, findsOneWidget);
    await tester.tap(journalFilter);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(financeMessage, findsOneWidget);

    await tester.tap(find.text('Group'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Journal'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a chat'), findsOneWidget);
    final second = find.widgetWithText(ExpansionTile, 'Second journal');
    expect(second, findsOneWidget);
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is MarkdownBody &&
            widget.data == '**A second journal update.**',
      ),
      findsWidgets,
    );
    await tester.tap(
      find.descendant(of: second, matching: find.byTooltip('Open chat')),
    );
    await tester.pumpAndSettle();
    expect(workspaceOpened.removeLast(), ('journal', 'second-journal-session'));
    await tester.tap(find.text('Back to Digest'));
    await tester.pumpAndSettle();

    final devsan = find.bySemanticsLabel('DevSan, 0 unread');
    await tester.tap(devsan);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(devsan);
    await tester.pumpAndSettle();
    expect(newChats.removeLast(), ('devsan', null));
    await tester.tap(find.text('Back to Digest'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Message from Digest');
    await tester.pump();
    await tester.tap(find.byTooltip('Send to Hermes'));
    await tester.pumpAndSettle();
    expect(sent, [('personal', 'Message from Digest')]);
    expect(workspaceOpened.removeLast(), ('personal', 'sent-session-personal'));
    expect(digestHeading, findsNothing);
    await tester.tap(find.text('Back to Digest'));
    await tester.pumpAndSettle();
    expect(find.text('Message from Digest'), findsNothing);
    await NextGenPreferences.setAskHermesProfile(
      prefs,
      connection.id,
      'journal',
    );
    await tester.enterText(find.byType(TextField), 'Send to Journal');
    await tester.pump();
    await tester.tap(find.byTooltip('Send to Hermes'));
    await tester.pumpAndSettle();
    expect(sent.last, ('journal', 'Send to Journal'));
    expect(workspaceOpened.removeLast(), ('journal', 'sent-session-journal'));
    await tester.tap(find.text('Back to Digest'));
    await tester.pumpAndSettle();

    await NextGenPreferences.setRecentAgentChat(
      prefs,
      connection.id,
      profile: 'journal',
      sessionId: 'recent-chat',
    );
    await tester.tap(find.byTooltip('Chats'));
    await tester.pumpAndSettle();
    final workspaceChat = find.text('Current conversation');
    expect(workspaceChat, findsOneWidget);
    expect(find.text('Digest'), findsNothing);
    expect(find.byType(SegmentedButton), findsNothing);
    expect(workspaceOpened, [('journal', 'recent-chat')]);
    expect(
      find.byKey(const ValueKey('ng-workspace-profile-switcher')),
      findsNothing,
    );
    await tester.drag(workspaceChat, const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(find.text('Default'), findsOneWidget);
    expect(find.text('Server default'), findsNothing);
    expect(digestHeading, findsNothing);
    await tester.tap(find.text('Journal'));
    await tester.pumpAndSettle();
    expect(workspaceOpened.last, ('journal', 'unseen-session'));
    expect(find.byTooltip('Conversations'), findsNothing);
    expect(find.byTooltip('Scheduled results'), findsNothing);
    await tester.drag(workspaceChat, const Offset(-140, 0));
    await tester.pumpAndSettle();
    final switcherJournal = find.byKey(
      const ValueKey(('workspace-profile', 'journal')),
    );
    final reorder = await tester.startGesture(
      tester.getCenter(switcherJournal),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await reorder.moveBy(const Offset(0, -82));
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
    final drawerContext = tester.element(find.byType(Drawer));
    Scaffold.of(drawerContext).closeEndDrawer();
    await tester.pumpAndSettle();
    await tester.drag(workspaceChat, const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(chatsOpened, 1);
    expect(digestHeading, findsNothing);
    await tester.tap(find.text('Back to Digest'));
    await tester.pumpAndSettle();
    expect(digestHeading, findsOneWidget);
    await tester.tap(find.text('Daily finance'));
    await tester.pumpAndSettle();
    expect(workspaceOpened.last, (
      'finance-advisor',
      'matching-finance-delivery',
    ));
    expect(find.text('Current conversation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
