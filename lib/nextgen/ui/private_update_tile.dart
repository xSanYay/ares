import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

const privateApkUpdates = bool.fromEnvironment('ARES_PRIVATE_UPDATES');
const _githubUpdates = bool.fromEnvironment('ARES_GITHUB_UPDATES');

class PrivateUpdateTile extends StatefulWidget {
  const PrivateUpdateTile({super.key, required this.gateway});

  final Uri gateway;

  @override
  State<PrivateUpdateTile> createState() => _PrivateUpdateTileState();
}

class _PrivateUpdateTileState extends State<PrivateUpdateTile> {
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

  bool _busy = false;
  String _status = _githubUpdates
      ? 'Check GitHub Releases for a new version.'
      : 'Check the private Ares folder on Tailscale.';

  static bool _tailnetIp(InternetAddress address) {
    final bytes = address.rawAddress;
    return bytes.length == 4 &&
        bytes[0] == 100 &&
        bytes[1] >= 64 &&
        bytes[1] <= 127;
  }

  Future<Uri> _feed() async {
    final host = widget.gateway.host;
    final literal = InternetAddress.tryParse(host);
    final ip =
        literal ??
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

  Future<HttpClientResponse> _get(HttpClient client, Uri uri) async {
    for (var redirects = 0; redirects <= 4; redirects++) {
      if (_githubUpdates &&
          (uri.scheme != 'https' ||
              uri.port != 443 ||
              uri.userInfo.isNotEmpty ||
              !_githubDownloadHosts.contains(uri.host))) {
        throw const HttpException('Untrusted update download URL.');
      }
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode == HttpStatus.ok) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!_githubUpdates || !response.isRedirect || location == null) break;
      await response.drain<void>().timeout(const Duration(seconds: 10));
      uri = uri.resolve(location);
    }
    throw const HttpException('Update feed unavailable.');
  }

  Future<String> _sha256(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Checking for updates…';
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'DIRECT';
    File? partial;
    try {
      final feed = _githubUpdates ? _githubReleases : await _feed();
      final response = await _get(
        client,
        feed.resolve(
          _githubUpdates ? 'latest/download/ares-update.json' : 'manifest.json',
        ),
      );
      final manifestBytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 10))) {
        if (manifestBytes.length + chunk.length > 4096) {
          throw const FormatException('Invalid update manifest.');
        }
        manifestBytes.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(manifestBytes));
      if (data is! Map<String, dynamic>) throw const FormatException();
      final version = data['version'];
      final code = data['versionCode'];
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
      final installed = int.parse(
        (await PackageInfo.fromPlatform()).buildNumber,
      );
      if (!mounted) return;
      if (code <= installed) {
        setState(() => _status = 'Ares is up to date.');
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Update to Ares $version?'),
          content: Text(
            'Download ${(size / (1024 * 1024)).ceil()} MB '
            '${_githubUpdates ? 'from GitHub' : 'over Tailscale'}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Update'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (confirmed != true) {
        setState(() => _status = 'Ares $version is available.');
        return;
      }
      final cache = await getTemporaryDirectory();
      final folder = await Directory(
        '${cache.path}/private-updates',
      ).create(recursive: true);
      final apk = File('${folder.path}/update.apk');
      partial = File('${folder.path}/update.part');
      if (!mounted) return;
      if (!await apk.exists() ||
          await apk.length() != size ||
          await _sha256(apk) != digest) {
        if (!mounted) return;
        setState(() => _status = 'Downloading Ares $version…');
        final download = await _get(
          client,
          feed.resolve(
            _githubUpdates
                ? 'download/ares-v$version+${code ~/ 10}/$name'
                : name,
          ),
        );
        if (download.contentLength >= 0 && download.contentLength != size) {
          throw const FormatException('Wrong APK size.');
        }
        final sink = partial.openWrite();
        var received = 0;
        try {
          await for (final chunk in download.timeout(
            const Duration(seconds: 30),
          )) {
            received += chunk.length;
            if (received > size) throw const FormatException('Wrong APK size.');
            sink.add(chunk);
            await sink.flush();
          }
        } finally {
          await sink.close();
        }
        if (received != size || await _sha256(partial) != digest) {
          throw const FormatException('APK checksum mismatch.');
        }
        await partial.rename(apk.path);
      }
      if (!mounted) return;
      final result = await _channel.invokeMethod<String>(
        'openPrivateApkInstaller',
      );
      if (!mounted) return;
      setState(
        () => _status = switch (result) {
          'opened' => 'Confirm the update in Android’s installer.',
          'permission' =>
            'Allow Ares to install updates, then tap Check for updates again.',
          _ =>
            'Android rejected the update package or its signing certificate.',
        },
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = _githubUpdates
              ? 'Couldn’t check or download the update from GitHub.'
              : 'Couldn’t check or download the update. Check Tailscale and try again.',
        );
      }
    } finally {
      client.close(force: true);
      if (partial != null) {
        try {
          await partial.delete();
        } on FileSystemException {
          // The partial file may never have been created.
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: _busy
        ? const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.system_update_outlined),
    title: const Text('Check for updates'),
    subtitle: Text(_status),
    enabled: !_busy,
    onTap: _busy ? null : _check,
  );
}
