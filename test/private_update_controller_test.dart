import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/private_update_controller.dart';
import 'package:hermes_android/nextgen/ui/private_update_tile.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _gateway = Uri.parse('https://100.64.0.1');
const _apkName = 'ares-5.0.43-5043-arm64.apk';
final _bytes = utf8.encode('test APK contents');

List<int> _manifest({String? tag}) => utf8.encode(
  jsonEncode({
    'version': '5.0.43',
    'versionCode': 50432,
    if (tag != null) 'tag': tag,
    'file': _apkName,
    'sha256': sha256.convert(_bytes).toString(),
    'size': _bytes.length,
  }),
);

void main() {
  testWidgets('leaving and reopening Settings observes the same download', (
    t,
  ) async {
    final cache = Directory.systemTemp.createTempSync('ares-update-test');
    addTearDown(() => cache.deleteSync(recursive: true));
    final (download, started) = (await t.runAsync(
      () async => (StreamController<List<int>>(), Completer<void>()),
    ))!;
    addTearDown(() {
      if (!download.isClosed) unawaited(download.close());
    });
    final paths = <String>[];
    var installerCalls = 0;
    final updater = PrivateUpdateController(
      installedBuild: () async => 50422,
      cacheDirectory: () async => cache,
      launchInstaller: () async =>
          ++installerCalls == 1 ? 'permission' : 'opened',
      createClient: () => MockClient.streaming((request, _) async {
        paths.add(request.url.pathSegments.last);
        if (request.url.pathSegments.last == 'manifest.json') {
          return http.StreamedResponse(Stream.value(_manifest()), 200);
        }
        started.complete();
        return http.StreamedResponse(
          download.stream,
          200,
          contentLength: _bytes.length,
        );
      }),
    );
    addTearDown(updater.dispose);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

    Widget screen(bool settings) => MaterialApp(
      home: Scaffold(
        body: settings
            ? PrivateUpdateTile(gateway: _gateway, controller: updater)
            : const Text('Chat'),
      ),
    );
    await t.pumpWidget(screen(true));
    late Future<void> update;
    await t.runAsync(() async {
      update = updater.check(
        _gateway,
        (_, _) async => true,
        source: AresUpdateSource.tailnet,
      );
      await started.future.timeout(const Duration(seconds: 4));
    });

    await t.pumpWidget(screen(false));
    await t.pumpWidget(screen(true));
    final tile = t.widget<ListTile>(find.byType(ListTile));
    expect(tile.onTap, isNull);
    expect(find.textContaining('Downloading Ares'), findsOneWidget);
    await updater.check(
      _gateway,
      (_, _) async => throw StateError('Second prompt'),
      source: AresUpdateSource.github,
    );
    expect(paths, ['manifest.json', _apkName]);

    await t.pumpWidget(screen(false));
    await t.runAsync(() async {
      download.add(_bytes);
      await download.close();
      await update.timeout(const Duration(seconds: 4));
    });
    expect(installerCalls, 1);
    expect(
      File('${cache.path}/private-updates/update.apk').readAsBytesSync(),
      _bytes,
    );
    await t.pumpWidget(screen(true));
    await t.tap(find.text('Install update'));
    await t.pump();
    expect(installerCalls, 2);
    expect(paths, ['manifest.json', _apkName]);
    await t.pumpWidget(const SizedBox.shrink());
  });

  test(
    'a corrupt download clears the partial file and can be retried',
    () async {
      final cache = Directory.systemTemp.createTempSync('ares-update-corrupt');
      addTearDown(() => cache.deleteSync(recursive: true));
      var downloads = 0;
      final updater = PrivateUpdateController(
        installedBuild: () async => 50422,
        cacheDirectory: () async => cache,
        launchInstaller: () async => 'opened',
        createClient: () => MockClient((request) async {
          if (request.url.pathSegments.last == 'manifest.json') {
            return http.Response.bytes(_manifest(), 200);
          }
          final contents = ++downloads == 1
              ? List<int>.filled(_bytes.length, 0)
              : _bytes;
          return http.Response.bytes(contents, 200);
        }),
      );
      addTearDown(updater.dispose);
      await updater.check(
        _gateway,
        (_, _) async => true,
        source: AresUpdateSource.tailnet,
      );
      expect(updater.ready, isFalse);
      expect(updater.busy, isFalse);
      expect(
        File('${cache.path}/private-updates/update.part').existsSync(),
        isFalse,
      );
      await updater.check(
        _gateway,
        (_, _) async => true,
        source: AresUpdateSource.tailnet,
      );
      expect(updater.ready, isTrue);
      expect(downloads, 2);
    },
  );

  testWidgets('each update button checks its own feed', (t) async {
    final requests = <Uri>[];
    final updater = PrivateUpdateController(
      installedBuild: () async => 50432,
      createClient: () => MockClient((request) async {
        requests.add(request.url);
        return http.Response.bytes(_manifest(), 200);
      }),
    );
    addTearDown(updater.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrivateUpdateTile(gateway: _gateway, controller: updater),
        ),
      ),
    );
    Future<void> tapSource(String label) async {
      await t.runAsync(() async {
        final completed = Completer<void>();
        void onUpdate() {
          if (!updater.busy) completed.complete();
        }

        updater.addListener(onUpdate);
        try {
          await t.tap(find.text(label));
          await completed.future.timeout(const Duration(seconds: 4));
        } finally {
          updater.removeListener(onUpdate);
        }
      });
      await t.pumpAndSettle();
    }

    await tapSource('GitHub');
    await tapSource('Tailnet');
    expect(requests.map((uri) => uri.toString()), [
      'https://github.com/xSanYay/ares/releases/latest/download/ares-update.json',
      'http://100.64.0.1:9120/ares-updates/manifest.json',
    ]);
  });

  test('GitHub verifies the download from the manifest’s release tag', () async {
    final cache = Directory.systemTemp.createTempSync('ares-update-github');
    addTearDown(() => cache.deleteSync(recursive: true));
    final requests = <Uri>[];
    final updater = PrivateUpdateController(
      installedBuild: () async => 50422,
      cacheDirectory: () async => cache,
      launchInstaller: () async => 'opened',
      createClient: () => MockClient.streaming((request, _) async {
        requests.add(request.url);
        if (request.url.pathSegments.last == 'ares-update.json') {
          return http.StreamedResponse(
            Stream.value(_manifest(tag: 'ares-arm64-v5.0.43+5043')),
            200,
          );
        }
        if (request.url.host == 'github.com') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            isRedirect: true,
            headers: {
              'location':
                  'https://release-assets.githubusercontent.com/$_apkName',
            },
          );
        }
        return http.StreamedResponse(Stream.value(_bytes), 200);
      }),
    );
    addTearDown(updater.dispose);
    await updater.check(
      Uri.parse('https://example.invalid'),
      (_, _) async => true,
      source: AresUpdateSource.github,
    );
    expect(updater.ready, isTrue);
    expect(requests.map((uri) => uri.toString()), [
      'https://github.com/xSanYay/ares/releases/latest/download/ares-update.json',
      'https://github.com/xSanYay/ares/releases/download/ares-arm64-v5.0.43+5043/$_apkName',
      'https://release-assets.githubusercontent.com/$_apkName',
    ]);
    expect(
      File('${cache.path}/private-updates/update.apk').readAsBytesSync(),
      _bytes,
    );
  });
}
