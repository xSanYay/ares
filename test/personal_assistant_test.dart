import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/android_launch_intent_service.dart';
import 'package:hermes_android/nextgen/data/home_widget.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/parallel_workspace_fixture.dart';

class _Account extends ConnectionManager {
  _Account(super.prefs, this.connection);
  final SavedConnection connection;
  @override
  Future<List<SavedConnection>> loadConnectionsWithSecrets() async => [
    connection,
  ];
}

class _Fixture extends ParallelFixture {
  _Fixture(String? profile, this.available, this.requestsMade, this.gate)
    : super(profile: profile, dashboard: true, emptyRoster: true);

  final bool available;
  final List<String> requestsMade;
  final Completer<void>? gate;

  @override
  MockClient client() => MockClient((request) async {
    requestsMade.add('${request.method} ${request.url.path}');
    if (request.url.path == '/api/profiles') await gate?.future;
    final body = switch (request.url.path) {
      '/api/profiles' => {
        'profiles': [
          {'name': 'work'},
          if (available) {'name': 'personal'},
        ],
      },
      '/api/sessions' => {'sessions': [], 'total': 0},
      '/api/cron/jobs' => {'jobs': []},
      _ => {},
    };
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
  });
}

Future<void> pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(AndroidShareIntentService.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('widget rows keep text without Markdown syntax or line breaks', () {
    expect(
      widgetSummary(
        '## Follow up\n- **Send** the [form](https://example.org).',
      ),
      'Follow up Send the form.',
    );
  });

  for (final scenario in ['cold', 'switch profile', 'same profile']) {
    final cold = scenario == 'cold';
    testWidgets('widget opens the exact Personal chat ($scenario)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final launch = AndroidLaunchIntentService();
      addTearDown(launch.dispose);
      final requests = <String>[];
      final account = _Account(
        prefs,
        _Fixture(
          scenario == 'same profile' ? 'personal' : 'work',
          true,
          requests,
          null,
        ).connection,
      );
      final target = (
        connection: account.connection.id,
        profile: 'personal',
        session: 'stored-chat',
      );
      if (cold) launch.pendingWidgetTarget.value = target;
      await tester.pumpWidget(
        MaterialApp(
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NextGenHome(
            connManager: account,
            launchIntents: launch,
            testGatewayFactory: (conn) => ParallelFixtureGateway(
              _Fixture(conn.gatewayProfile, true, requests, null),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      if (!cold) {
        launch.pendingWidgetTarget.value = target;
        await pumpFrames(tester);
      }
      final view = tester.widget<NgChatView>(find.byType(NgChatView));
      expect(view.chat.gateway.profile, 'personal');
      expect(view.chat.storedId, 'stored-chat');
      expect(launch.pendingWidgetTarget.value, isNull);
      expect(requests.where((request) => request.contains('send')), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpFrames(tester);
    });
  }

  test(
    'assistant cold start never becomes an ordinary last-account share',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'personalAssistant': true,
          'text': 'Save details',
          'files': [
            {
              'name': 'Screen.png',
              'path': '/cache/screen.png',
              'byteLength': 14,
              'mediaType': 'image/png',
            },
          ],
        },
      );
      final service = AndroidShareIntentService();
      addTearDown(service.dispose);
      await service.initialize();
      expect(service.takePendingShare(), isNull);
      expect(service.pendingAssistant.value?.files.single.isImage, isTrue);
      expect(service.pendingAssistant.value?.text, 'Save details');
    },
  );

  test(
    'without-screen assistant handoff stays separate on a warm launch',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      final service = AndroidShareIntentService();
      addTearDown(service.dispose);
      await service.initialize();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('sharePayload', {
            'personalAssistant': true,
            'files': [],
          }),
        ),
        (_) {},
      );
      expect(service.takePendingShare(), isNull);
      expect(service.pendingAssistant.value?.personalAssistant, isTrue);
      expect(service.pendingAssistant.value?.files, isEmpty);
    },
  );

  for (final scenario in ['cold', 'warm', 'missing', 'disposed']) {
    testWidgets('Personal draft routing: $scenario', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final requests = <String>[];
      final gate = scenario == 'disposed' ? Completer<void>() : null;
      final service = AndroidShareIntentService();
      addTearDown(service.dispose);
      const draft = AndroidSharePayload(
        text: 'Review the screen',
        personalAssistant: true,
      );
      final initial = scenario == 'warm' ? 'personal' : 'work';
      final account = _Account(
        prefs,
        _Fixture(initial, true, requests, gate).connection,
      );
      if (scenario == 'cold') service.pendingAssistant.value = draft;
      await tester.pumpWidget(
        MaterialApp(
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NextGenHome(
            connManager: account,
            shareIntents: service,
            testGatewayFactory: (conn) => ParallelFixtureGateway(
              _Fixture(
                conn.gatewayProfile,
                scenario != 'missing',
                requests,
                gate,
              ),
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      if (scenario != 'cold') {
        service.pendingAssistant.value = draft;
        await pumpFrames(tester);
      }
      if (gate != null) {
        await tester.pumpWidget(const SizedBox.shrink());
        gate.complete();
        await pumpFrames(tester);
      } else if (scenario == 'missing') {
        expect(find.textContaining('Personal is unavailable'), findsOneWidget);
        expect(find.text('Review the screen'), findsNothing);
      } else {
        final view = tester.widget<NgChatView>(find.byType(NgChatView));
        expect(view.chat.gateway.profile, 'personal');
        expect(view.initialSharedPayload, same(draft));
        expect(find.textContaining('Review the screen'), findsOneWidget);
        expect(view.chat.running, isFalse);
      }
      expect(service.pendingAssistant.value, isNull);
      expect(service.pendingShare.value, isNull);
      expect(requests.where((request) => request.contains('send')), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpFrames(tester);
    });
  }
}
