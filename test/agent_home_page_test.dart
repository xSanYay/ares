import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/agent_home_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      gatewayProfile: 'devsan',
    );
    final gateway = NextGenGateway(
      connection,
      dashboard: DashboardClient.fromConnection(
        connection,
        httpClient: MockClient((request) async {
          final profile = request.url.queryParameters['profile'];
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
              'sessions': profile == 'journal'
                  ? [
                      {
                        'id': 'unseen-session',
                        'title': 'Unseen journal',
                        'unread': true,
                        'last_read_at': 1749999900,
                        'last_active': 1750000000,
                      },
                    ]
                  : [],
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
            '/api/cron/jobs' => {'jobs': []},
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
          ),
        ),
      ),
    );
    // Transcript parsing uses an isolate. Let the real event loop service it.
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('Profiles'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);
    expect(find.text('New chat'), findsNothing);
    final drawerTitle = find.text('Messages');
    final collapsedTitle = tester.getCenter(drawerTitle);
    final profilePosition = tester.getCenter(find.text('DevSan'));
    expect(collapsedTitle.dx, closeTo(393 / 2, 1));
    expect(collapsedTitle.dy, greaterThan(802));
    expect(tester.getBottomLeft(find.text('Personal')).dy, lessThan(790));
    await tester.tap(find.text('DevSan'));
    expect(opened, [('devsan', null)]);
    await tester.drag(drawerTitle, const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(tester.getCenter(drawerTitle).dy, lessThan(collapsedTitle.dy - 250));
    expect(tester.getCenter(find.text('DevSan')), profilePosition);
    await tester.tap(find.text('Unseen journal'));
    expect(opened, [('devsan', null), ('journal', 'unseen-session')]);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
