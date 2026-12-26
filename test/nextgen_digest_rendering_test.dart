import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/a2ui_report.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Gateway extends NextGenGateway {
  _Gateway(super.connection, {required super.dashboard});

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) => Future.error(StateError('History API fixture'));
}

void main() {
  testWidgets('the same report resolves table links in Digest and chat', (
    t,
  ) async {
    const text = '''## Study results

| Method | Result |
| --- | --- |
| [Write-ahead log][wal] | **Saved** |

[wal]: https://example.test/wal
''';
    final connection = SavedConnection(
      id: 'report-format-fixture',
      label: 'Local fixture',
      host: 'fixture.invalid',
      port: 9119,
      apiKey: '',
      gatewayProfile: 'learning',
      singleLogin: true,
      dashboardProxied: true,
      desktopGatewayUrl: 'http://fixture.invalid:9119',
    );
    final requests = <Uri>[];
    final gateway = _Gateway(
      connection,
      dashboard: DashboardClient.fromConnection(
        connection,
        httpClient: MockClient((request) async {
          requests.add(request.url);
          final body = request.url.path.endsWith('/sessions/report/messages')
              ? {
                  'messages': [
                    {'role': 'assistant', 'content': text, 'id': 'result'},
                  ],
                }
              : <String, Object>{};
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    final chat = NgChatController(gateway, sessionId: 'report');
    addTearDown(chat.dispose);
    addTearDown(gateway.dispose);
    SharedPreferences.setMockInitialValues({});
    final manager = ConnectionManager(await SharedPreferences.getInstance());
    t.view.physicalSize = const Size(360, 740);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    Future<void> show(Widget child) => t.pumpWidget(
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
          child: child,
        ),
      ),
    );

    final link = find.text('Write-ahead log', findRichText: true);
    await show(
      const Scaffold(
        body: A2uiReport(text: text, style: TextStyle(fontSize: 15)),
      ),
    );
    expect(link, findsOneWidget);

    await chat.open();
    expect(
      requests.any(
        (uri) =>
            uri.path.endsWith('/sessions/report/messages') &&
            uri.queryParameters['profile'] == 'learning',
      ),
      isTrue,
    );
    await show(NgChatView(chat: chat));
    await t.pumpAndSettle();
    expect(find.byType(Table), findsOneWidget);
    expect(link, findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
