import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

enum AresUpdateSource { tailnet, github }

typedef ConfirmAresUpdate = Future<bool> Function(String version, int bytes);

/// Owns the update from confirmation through verification and installation.
/// Settings can come and go while the same updater holds the HTTP client and
/// the lock on the APK cache.
class PrivateUpdateController extends ChangeNotifier {
  PrivateUpdateController({
    http.Client Function()? createClient,
    Future<int> Function()? installedBuild,
    Future<Directory> Function()? cacheDirectory,
    Future<String?> Function()? launchInstaller,
  }) : _createClient = createClient ?? _directClient,
       _installedBuild = installedBuild ?? _appBuild,
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory,
       _launchInstaller = launchInstaller ?? _androidInstaller;

  static final instance = PrivateUpdateController();
  static const _limit = 160 * 1024 * 1024;
  static const _channel = MethodChannel(
    'com.hermesagent.hermes_android/launch',
  );
  static final _githubReleases = Uri.https(
    'github.com',
    '/xSanYay/ares/releases/',
  );
  static const _githubDownloadHosts = {
    'github.com',
    'release-assets.githubusercontent.com',
    'objects.githubusercontent.com',
  };

  final http.Client Function() _createClient;
  final Future<int> Function() _installedBuild;
  final Future<Directory> Function() _cacheDirectory;
  final Future<String?> Function() _launchInstaller;

  bool _busy = false;
  bool get busy => _busy;
  bool _ready = false;
  bool get ready => _ready;
  double? _progress;
  double? get progress => _progress;
  String? _status;
  String? get status => _status;

  static http.Client _directClient() => IOClient(
    HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'DIRECT',
  );

  static Future<int> _appBuild() async =>
      int.parse((await PackageInfo.fromPlatform()).buildNumber);

  static Future<String?> _androidInstaller() =>
      _channel.invokeMethod<String>('openPrivateApkInstaller');

  void _show(String status, {double? progress}) {
    _status = status;
    _progress = progress;
    notifyListeners();
  }

  static bool _tailnetIp(InternetAddress address) {
    final bytes = address.rawAddress;
    return bytes.length == 4 &&
        bytes[0] == 100 &&
        bytes[1] >= 64 &&
        bytes[1] <= 127;
  }

  Future<Uri> _feed(Uri gateway) async {
    final host = gateway.host;
    final ip =
        InternetAddress.tryParse(host) ??
        (host.endsWith('.ts.net')
            ? (await InternetAddress.lookup(
                    host,
                    type: InternetAddressType.IPv4,
                  ).timeout(const Duration(seconds: 8)))
                  .where(_tailnetIp)
                  .firstOrNull
            : null);
    if (ip == null || !_tailnetIp(ip)) {
      throw const FormatException('The gateway has no Tailscale IPv4 address.');
    }
    return Uri(
      scheme: 'http',
      host: ip.address,
      port: 9120,
      path: '/ares-updates/',
    );
  }

  Future<http.StreamedResponse> _get(
    http.Client client,
    Uri uri, {
    required bool fromGitHub,
  }) async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      if (fromGitHub &&
          (uri.scheme != 'https' ||
              uri.port != 443 ||
              uri.userInfo.isNotEmpty ||
              !_githubDownloadHosts.contains(uri.host))) {
        throw const HttpException('Untrusted update download URL.');
      }
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == HttpStatus.ok) return response;
      final location = response.headers[HttpHeaders.locationHeader];
      if (!fromGitHub || !response.isRedirect || location == null) {
        break;
      }
      await response.stream.drain<void>().timeout(const Duration(seconds: 10));
      uri = uri.resolve(location);
    }
    throw const HttpException('Update feed unavailable.');
  }

  Future<String> _sha256(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  Future<void> check(
    Uri gateway,
    ConfirmAresUpdate confirm, {
    required AresUpdateSource source,
  }) async {
    if (_busy || _ready) return;
    final fromGitHub = source == AresUpdateSource.github;
    _busy = true;
    _show('Checking for updates…');
    http.Client? client;
    File? partial;
    try {
      client = _createClient();
      final feed = fromGitHub ? _githubReleases : await _feed(gateway);
      final response = await _get(
        client,
        feed.resolve(
          fromGitHub ? 'latest/download/ares-update.json' : 'manifest.json',
        ),
        fromGitHub: fromGitHub,
      );
      final manifestBytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 10),
      )) {
        if (manifestBytes.length + chunk.length > 4096) {
          throw const FormatException('Invalid update manifest.');
        }
        manifestBytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(manifestBytes));
      if (data is! Map<String, dynamic>) throw const FormatException();
      final version = data['version'];
      final code = data['versionCode'];
      final manifestTag = data['tag'];
      final name = data['file'];
      final digest = data['sha256'];
      final size = data['size'];
      if (version is! String ||
          !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
          code is! int ||
          code <= 0 ||
          code % 10 != 2 ||
          name is! String ||
          name != 'ares-$version-${code ~/ 10}-arm64.apk' ||
          digest is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ||
          size is! int ||
          size <= 0 ||
          size > _limit) {
        throw const FormatException('Invalid update manifest.');
      }
      final legacyTag = 'ares-v$version+${code ~/ 10}';
      final releaseTag = manifestTag ?? legacyTag;
      if (fromGitHub &&
          releaseTag != legacyTag &&
          releaseTag != 'ares-arm64-v$version+${code ~/ 10}') {
        throw const FormatException('Invalid GitHub release tag.');
      }
      if (code <= await _installedBuild()) {
        _show('Ares is up to date.');
        return;
      }
      if (!await confirm(version, size)) {
        _show('Ares $version is available.');
        return;
      }

      final cache = await _cacheDirectory();
      final folder = await Directory(
        '${cache.path}/private-updates',
      ).create(recursive: true);
      final apk = File('${folder.path}/update.apk');
      if (!await apk.exists() ||
          await apk.length() != size ||
          await _sha256(apk) != digest) {
        partial = File('${folder.path}/update.part');
        _show('Downloading Ares $version…', progress: 0);
        final download = await _get(
          client,
          feed.resolve(fromGitHub ? 'download/$releaseTag/$name' : name),
          fromGitHub: fromGitHub,
        );
        if (download.contentLength != null && download.contentLength != size) {
          throw const FormatException('Wrong APK size.');
        }
        final sink = partial.openWrite();
        var received = 0;
        var lastPercent = 0;
        try {
          await sink.addStream(
            download.stream.timeout(const Duration(seconds: 30)).map((chunk) {
              received += chunk.length;
              if (received > size) {
                throw const FormatException('Wrong APK size.');
              }
              final percent = received * 100 ~/ size;
              if (percent > lastPercent) {
                lastPercent = percent;
                _show(
                  'Downloading Ares $version… $percent%',
                  progress: received / size,
                );
              }
              return chunk;
            }),
          );
        } finally {
          await sink.close();
        }
        _show('Verifying the update…');
        if (received != size || await _sha256(partial) != digest) {
          throw const FormatException('APK checksum mismatch.');
        }
        await partial.rename(apk.path);
        partial = null;
      }

      _ready = true;
      _show('Ares $version is ready to install.');
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _openInstaller();
      }
    } catch (_) {
      _show(
        fromGitHub
            ? 'Couldn’t check or download the update from GitHub.'
            : 'Couldn’t check or download the update. Check Tailscale and try again.',
      );
    } finally {
      client?.close();
      if (partial != null) {
        try {
          await partial.delete();
        } on FileSystemException {
          // A failed request may never have created the partial file.
        }
      }
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> install() async {
    if (_busy || !_ready) return;
    _busy = true;
    notifyListeners();
    try {
      await _openInstaller();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _openInstaller() async {
    try {
      final result = await _launchInstaller();
      switch (result) {
        case 'opened':
          _show('Confirm the update in Android’s installer.');
        case 'permission':
          _show('Allow Ares to install updates, then tap Install update.');
        default:
          _ready = false;
          _show('Android could not open this update. Check for updates again.');
      }
    } catch (_) {
      _show('Could not open Android’s installer. Tap Install update to retry.');
    }
  }
}
