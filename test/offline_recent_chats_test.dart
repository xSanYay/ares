import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/offline_chat_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/agent_digest.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class _Storage implements CredentialStore {
  final _values = <String, String>{};
  @override
  String? readCached(String key) => _values[key];
  @override
  Future<String?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, String value) async => _values[key] = value;
  @override
  Future<void> delete(String key) async => _values.remove(key);
}

const _offline = SocketException('Private gateway unreachable');

class _Gateway extends NextGenGateway {
  _Gateway(SavedConnection connection, _Storage storage)
    : super(
        connection,
        offlineChats: OfflineChatStore(connection, storage: storage),
        dashboard: DashboardClient.fromConnection(
          connection,
          httpClient: MockClient((_) async => throw _offline),
        ),
      );
  @override
  void start() {}
  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.reconnecting);
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => throw _offline;
}

class _ConnectedGateway extends NextGenGateway {
  _ConnectedGateway(
    SavedConnection connection,
    DashboardClient dashboard,
    OfflineChatStore store,
  ) : super(connection, dashboard: dashboard, offlineChats: store);
  @override
  void start() {}
  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);
}

class _Manager extends ConnectionManager {
  _Manager(super.prefs, this.connection);
  final SavedConnection connection;
  @override
  Future<List<SavedConnection>> loadConnectionsWithSecrets() async => [
    connection,
  ];
}

SavedConnection _connection({
  String profile = 'personal',
  String key = 'fixture-key',
}) => SavedConnection(
  id: 'offline-fixture',
  label: 'Fixture',
  host: 'offline.invalid',
  port: 9119,
  apiKey: key,
  gatewayProfile: profile,
  singleLogin: true,
  dashboardProxied: true,
  desktopGatewayUrl: 'http://offline.invalid:9119',
);

Session _session(String id, String title, double lastActive) => Session(
  id: id,
  title: title,
  model: '',
  source: 'local',
  messageCount: 1,
  isActive: false,
  preview: '',
  startedAt: lastActive,
  lastActive: lastActive,
);

List<Map<String, dynamic>> _rows(String reply) => [
  {'id': 'r1', 'role': 'assistant', 'content': reply, 'timestamp': 1770000000},
];

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  test(
    'offline snapshots are separate by profile and credential binding',
    () async {
      final disk = _Storage();
      final personal = OfflineChatStore(_connection(), storage: disk);
      final work = OfflineChatStore(
        _connection(profile: 'work'),
        storage: disk,
      );
      await personal.writeRoster([_session('same', 'Personal only', 1)]);
      await work.writeRoster([_session('same', 'Work only', 1)]);
      await personal.writeHistory(
        'same',
        _rows('Private reply'),
        requestedAt: 100,
      );
      await personal.writeHistory(
        'same',
        _rows('Stale reply'),
        requestedAt: 99,
      );
      expect((await work.readRoster()).single.title, 'Work only');
      expect(await work.readHistory('same'), isNull);
      final restored = OfflineChatStore(_connection(), storage: disk);
      expect((await restored.readRoster()).single.title, 'Personal only');
      expect(
        (await restored.readHistory('same'))?.single['content'],
        'Private reply',
      );
      final other = OfflineChatStore(
        _connection(key: 'different-key'),
        storage: disk,
      );
      expect(await other.readRoster(), isEmpty);
      expect(await other.readHistory('same'), isNull);
    },
  );

  testWidgets('a connected chat list saves unopened recent conversations', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final account = _connection();
    final storage = _Storage();
    final store = OfflineChatStore(account, storage: storage);
    final calls = <String>[];
    final dashboard = DashboardClient.fromConnection(
      account,
      httpClient: MockClient((request) async {
        calls.add(request.url.path);
        final payload = switch (request.url.path) {
          '/api/sessions' => {
            'sessions': [
              {
                'id': 'unopened',
                'title': 'Recent chat',
                'source': 'desktop',
                'started_at': 1700000000,
                'last_active': 1700000000,
              },
              {'id': 'automated', 'title': 'Cron run', 'source': 'cron'},
            ],
            'total': 2,
          },
          '/api/sessions/unopened/messages' => {
            'messages': _rows('Prefetched reply'),
          },
          '/api/profiles' => {
            'profiles': [
              {'name': 'personal'},
            ],
          },
          '/api/cron/jobs' => {'jobs': []},
          _ => <String, dynamic>{},
        };
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NextGenHome(
          connManager: _Manager(prefs, account),
          testGatewayFactory: (connection) =>
              _ConnectedGateway(connection, dashboard, store),
        ),
      ),
    );
    await _frames(tester);
    expect((await store.readRoster()).map((s) => s.id), ['unopened']);
    expect(
      (await store.readHistory('unopened'))?.single['content'],
      'Prefetched reply',
    );
    expect(calls, isNot(contains('/api/sessions/automated/messages')));
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester);
  });

  testWidgets(
    'the Chats panel opens with a short swipe offline and preserves drafts',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.systemGestureInsets = const FakeViewPadding(
        left: 18,
        right: 18,
      );
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final account = _connection();
      final storage = _Storage();
      final offline = OfflineChatStore(account, storage: storage);
      await offline.writeRoster([
        _session('a', 'Recent A', 30),
        _session('b', 'Recent B', 20),
      ]);
      await offline.writeHistory(
        'a',
        _rows('Saved answer A'),
        requestedAt: 120,
      );
      await offline.writeHistory(
        'b',
        _rows('Saved answer B'),
        requestedAt: 120,
      );
      final launch = AndroidLaunchIntentService();
      addTearDown(launch.dispose);
      Future<void> start(String chatId) async {
        launch.pendingWidgetTarget.value = (
          connection: account.id,
          profile: account.gatewayProfile,
          session: chatId,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: NextGenHome(
              connManager: _Manager(prefs, account),
              launchIntents: launch,
              testGatewayFactory: (connection) => _Gateway(connection, storage),
            ),
          ),
        );
        await _frames(tester);
      }

      await start('a');
      expect(find.text('Saved answer A', findRichText: true), findsOneWidget);
      expect(find.text('Offline. Showing saved messages.'), findsOneWidget);
      expect(find.byTooltip('Recent chats'), findsNothing);
      await tester.dragFrom(const Offset(22, 280), const Offset(46, 0));
      await _frames(tester);
      expect(find.byKey(const Key('ng-session-search')), findsOneWidget);
      expect(find.text('All chats'), findsNothing);
      await tester.tap(find.text('Recent B'));
      await _frames(tester);
      expect(find.text('Saved answer B', findRichText: true), findsOneWidget);
      final composer = find.byKey(const ValueKey('ng-composer-field'));
      await tester.enterText(composer, 'My draft while offline');
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.byTooltip('Back to Digest'));
      await _frames(tester);
      expect(find.byType(AgentDigest).hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
      await start('b');
      expect(find.byType(NgChatView), findsOneWidget);
      expect(find.text('My draft while offline'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    },
  );
}
