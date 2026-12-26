import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/core/services/screenshot_analysis_worker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('screenshots require TLS outside loopback', () {
    expect(
      allowsScreenshotUpload(Uri.parse('https://gateway.example')),
      isTrue,
    );
    expect(allowsScreenshotUpload(Uri.parse('http://192.168.1.5')), isFalse);
    expect(
      allowsScreenshotUpload(Uri.parse('http://localhost.example')),
      isFalse,
    );
    expect(allowsScreenshotUpload(Uri.parse('http://[::1]')), isTrue);
  });
  const channel = MethodChannel(
    'com.hermesagent.hermes_android/screenshot_analysis',
  );
  test(
    'automatic screenshot with revoked consent never reads the image',
    () async {
      SharedPreferences.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'input' => {
            'path': '/does-not-exist.jpg',
            'mime': 'image/jpeg',
            'account': 'saved-account',
          },
          'authorized' => false,
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await runScreenshotAnalysisWorker();
      expect(calls, ['input', 'authorized', 'finish']);
    },
  );

  for (final (accept, canonical, personal, browser, count) in [
    (true, false, true, false, 1),
    (false, false, true, false, 1),
    (true, true, true, false, 1),
    (true, true, false, false, 1),
    (true, true, true, true, 1),
    (true, true, true, false, 2),
  ]) {
    test(
      'submit exactly once only if the screenshot is attached (accepted: $accept, canonical: $canonical, personal: $personal, browser: $browser, images: $count)',
      () async {
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        HermesSignInVault.resetForTesting(MemorySignInSecretStore());
        addTearDown(() => HermesSignInVault.resetForTesting());
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final manager = ConnectionManager(
          await SharedPreferences.getInstance(),
        );
        final origin = 'http://127.0.0.1:${server.port}';
        await manager.saveSingleLoginConnection(
          url: GatewayUrl.parse(origin),
          signInMethod: browser ? 'browser' : 'token',
          deploymentToken: browser ? null : 'test-token',
        );
        if (browser) {
          FlutterSecureStorage.setMockInitialValues({
            'native_tokens.v1': jsonEncode({
              origin: const NativeSession(
                accessToken: 'saved-browser-token',
                refreshToken: 'saved-refresh-token',
              ).toJson(),
            }),
          });
          HermesSignInVault.useReadOnlyWindowStore(origin);
          expect(HermesSignInVault.instance.sessionFor(origin), isNull);
        }
        final file = await File(
          '${Directory.systemTemp.path}/ares-test-${server.port}',
        ).writeAsBytes([1, 2, 3]);
        addTearDown(file.delete);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        String? status;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'input') {
            return {
              'images': [
                for (var index = 0; index < count; index++)
                  {'path': file.path, 'mime': 'image/jpeg'},
              ],
            };
          }
          if (call.method == 'finish') status = call.arguments as String;
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final calls = <String>[];
        server.listen((request) async {
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            if (browser &&
                request.headers.value(HttpHeaders.authorizationHeader) !=
                    'Bearer saved-browser-token') {
              request.response.statusCode = 401;
            } else if (request.uri.path == '/api/auth/ws-ticket' && browser) {
              request.response.write(jsonEncode({'ticket': 'test-ticket'}));
            } else if (request.uri.path == '/api/profiles') {
              request.response.write(
                jsonEncode({
                  'profiles': [
                    if (personal) {'name': 'personal'},
                    {'name': 'work'},
                  ],
                }),
              );
            } else {
              request.response.statusCode = 404;
            }
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(
            request,
            protocolSelector: (protocols) => protocols.first,
          );
          void event(String type) => socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'method': 'event',
              'params': {
                'type': type,
                'session_id': 'live',
                'payload': {
                  if (type == 'gateway.ready') 'session_authority': canonical,
                },
              },
            }),
          );
          event('gateway.ready');
          socket.listen((raw) {
            final rpc = jsonDecode(raw as String);
            final method = rpc['method'];
            calls.add(method);
            if ([
              'session.create',
              'image.attach_bytes',
              'prompt.submit',
            ].contains(method)) {
              expect(rpc['params']['profile'], 'personal');
            }
            if (method == 'image.attach_bytes') {
              expect(rpc['params']['content_base64'], 'AQID');
            }
            if (method == 'command.dispatch') {
              expect(rpc['params']['name'], 'screenshot-review');
              expect(rpc['params']['profile'], 'personal');
            }
            if (method == 'prompt.submit') {
              expect(
                rpc['params']['text'],
                contains(
                  canonical
                      ? 'Loaded screenshot-review'
                      : 'one a2ui fenced JSON object',
                ),
              );
              expect(
                rpc['params']['attachments'],
                canonical
                    ? [
                        for (var index = 1; index <= count; index++)
                          {'path': 'image-$index.jpg', 'mime': 'image/jpeg'},
                      ]
                    : null,
              );
            }
            final result = switch (method) {
              'session.create' => {
                'session_id': 'live',
                'stored_session_id': 'saved',
              },
              'command.dispatch' when canonical => {
                'type': 'skill',
                'message': 'Loaded screenshot-review',
              },
              'image.attach_bytes' => {
                'attached': accept,
                'path':
                    'image-${calls.where((call) => call == method).length}.jpg',
                'mime': 'image/jpeg',
              },
              _ => {'accepted': true},
            };
            socket.add(
              jsonEncode({'jsonrpc': '2.0', 'id': rpc['id'], 'result': result}),
            );
            if (method == 'prompt.submit') event('turn.end');
          });
        });
        await runScreenshotAnalysisWorker().timeout(
          const Duration(seconds: 10),
        );
        if (!personal) {
          expect(calls, isEmpty);
          expect(status, contains('Personal is unavailable'));
          return;
        }
        expect(calls.where((c) => c == 'image.attach_bytes'), hasLength(count));
        expect(calls.where((c) => c == 'session.create'), hasLength(1));
        expect(
          calls.where((c) => c == 'prompt.submit'),
          hasLength(accept ? 1 : 0),
        );
        expect(status, contains(accept ? 'analyzed' : 'failed'));
      },
    );
  }
}
