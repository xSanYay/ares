import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/connection_manager.dart';
import '../../core/services/dashboard_api_client.dart';
import '../../core/services/gateway_fleet.dart';
import '../../core/services/mobile_push_service.dart';
import '../nextgen_preferences.dart';
import 'agent_avatar_store.dart';
import 'agent_inbox.dart';
import 'nextgen_gateway.dart';
import 'seen_chats.dart';

class AresHomeWidget {
  static const _channel = MethodChannel('com.hermesagent.ares/home_widget');
  static final _actionRevision = Expando<int>();
  static final _updateRevision = Expando<int>();
  static const _privateBuild = bool.fromEnvironment('ARES_PRIVATE_UPDATES');
  static const modeKey = 'ares.home_widget.mode';
  static const accentKey = 'ares.home_widget.accent';

  static bool get supported =>
      _privateBuild &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> _invoke(String method, [Object? args]) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<bool> saveTheme(String mode, String accent) =>
      _invoke('saveTheme', {'mode': mode, 'accent': accent});

  static SavedConnection? _selected(
    ConnectionManager manager,
    List<SavedConnection> connections,
  ) {
    final saved = connections.where((connection) => connection.singleLogin);
    final id =
        GatewayFleet.primaryId(manager, connections) ??
        NextGenPreferences.currentConnectionId(manager.prefs);
    return saved.where((c) => c.id == id).firstOrNull ?? saved.firstOrNull;
  }

  /// Uses the existing 15-minute scheduled-result worker. The same path
  /// runs immediately when the launcher refresh button is tapped.
  static Future<void> refresh() async {
    if (!await _invoke('active')) return;
    final prefs = await SharedPreferences.getInstance();
    final manager = ConnectionManager(prefs);
    final connection = _selected(
      manager,
      await manager.loadConnectionsWithSecrets(),
    );
    if (connection == null) return;
    final gateway = NextGenGateway(connection);
    try {
      final profiles = await DashboardApiClient.profilesFromDashboard(
        gateway.dashboard,
      );
      final inbox = NextGenAgentInbox(
        gateway,
        NgSeenStore(prefs, connection.id),
      );
      final snapshot = await inbox
          .load(
            profiles: profiles.isEmpty ? null : profiles,
            sessionLimit: 16,
            cronJobLimit: 3,
            runsPerJob: 2,
          )
          .timeout(const Duration(seconds: 22));
      if (snapshot.errors.isNotEmpty && snapshot.messages.isEmpty) return;
      await prefs.reload();
      final rows = await _updateRows(
        gateway,
        inbox.unreadItems(snapshot.messages, recheckLocalReads: true),
      );
      final current = _selected(
        manager,
        await manager.loadConnectionsWithSecrets(),
      );
      if (current == null ||
          MobilePushService.binding(current) !=
              MobilePushService.binding(connection)) {
        return;
      }
      await _save('saveUpdates', manager, gateway, rows);
    } finally {
      gateway.dispose();
    }
  }

  static Future<void> showUpdates(
    ConnectionManager manager,
    NextGenGateway gateway,
    List<AgentInboxItem> items,
  ) async {
    if (!supported || !gateway.workspace.isCurrent) return;
    final selected = _selected(manager, manager.getConnections());
    if (selected?.id != gateway.connection.id || !await _invoke('active'))
      return;
    final revision = (_updateRevision[gateway] ?? 0) + 1;
    _updateRevision[gateway] = revision;
    final rows = await _updateRows(gateway, items);
    if (_updateRevision[gateway] == revision) {
      await _save('saveUpdates', manager, gateway, rows);
    }
  }

  static Future<List<Map<String, Object>>> _updateRows(
    NextGenGateway gateway,
    Iterable<AgentInboxItem> items,
  ) async {
    final cutoff = DateTime.now().subtract(const Duration(days: 1));
    final candidates = <AgentInboxItem>[
      for (final item in items)
        if (item.timestamp.isAfter(cutoff) &&
            (item.deliveryChatId != null ||
                (!item.personalFollowup && item.hasStoredSession)))
          item,
    ]..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final chats = <(String?, String)>{};
    final unique = candidates.where(
      (item) =>
          chats.add((item.profile, item.deliveryChatId ?? item.sessionId)),
    );
    final avatars = AgentAvatarStore(
      gatewayIdentity: '${gateway.connection.id}:${gateway.url.canonical}',
    );
    final thumbnails = <String?, Future<String>>{};
    try {
      return await Future.wait(
        candidates
            .take(6)
            .map(
              (item) async => {
                'profile': item.profile ?? '',
                'session': item.deliveryChatId ?? item.sessionId,
                'text': widgetSummary(item.preview),
                'at': item.timestamp.millisecondsSinceEpoch,
                'avatar': await thumbnails.putIfAbsent(
                  item.profile,
                  () => _avatar(avatars, item.profile),
                ),
              },
            ),
      );
    } finally {
      avatars.dispose();
    }
  }

  static Future<void> showActions(
    ConnectionManager manager,
    NextGenGateway gateway,
  ) async {
    if (!supported || !gateway.workspace.isCurrent) return;
    final revision = (_actionRevision[gateway] ?? 0) + 1;
    _actionRevision[gateway] = revision;
    if (!await _invoke('active') || revision != _actionRevision[gateway])
      return;
    final requests = gateway.openRequests.values.take(6).toList();
    final rows = <Map<String, Object>>[];
    final avatars = AgentAvatarStore(
      gatewayIdentity: '${gateway.connection.id}:${gateway.url.canonical}',
    );
    try {
      final avatar = requests.isEmpty
          ? ''
          : await _avatar(avatars, gateway.profile);
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final request in requests) {
        final runtime = request.sessionId;
        if (runtime == null) continue;
        final id = gateway.storedIdFor(runtime) ?? runtime;
        rows.add({
          'session': id,
          'profile': gateway.profile ?? '',
          'text': request.method.contains('approval')
              ? 'Approval pending'
              : request.method.contains('clarify')
              ? 'Question waiting for you'
              : 'Input needed',
          'at': now,
          'avatar': avatar,
        });
      }
      if (revision == _actionRevision[gateway] &&
          (rows.isNotEmpty || gateway.state.isConnected)) {
        await _save('saveActions', manager, gateway, rows);
      }
    } finally {
      avatars.dispose();
    }
  }

  static Future<void> _save(
    String method,
    ConnectionManager manager,
    NextGenGateway gateway,
    List<Map<String, Object>> rows,
  ) async {
    final id = gateway.connection.id;
    final metadata = manager.mobilePushConsentMetadata(id);
    if (metadata == null || !gateway.workspace.isCurrent) return;
    await _invoke(method, {
      'connection': id,
      'profile': gateway.profile ?? '',
      'metadata': jsonEncode(metadata),
      'rows': jsonEncode(rows),
    });
  }

  static Future<String> _avatar(AgentAvatarStore store, String? profile) async {
    try {
      final bytes = await store.read(profile ?? 'default');
      if (bytes == null) return '';
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 64,
        targetHeight: 64,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          return data == null ? '' : base64Encode(data.buffer.asUint8List());
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return '';
    }
  }
}

@visibleForTesting
String widgetSummary(String text) => text
    .replaceAllMapped(RegExp(r'!?\[([^\]]+)\]\([^)]*\)'), (match) => match[1]!)
    .replaceAll(RegExp(r'(^|\n)\s*(#{1,6}\s+|[-*>]\s+)'), ' ')
    .replaceAll(RegExp(r'\*\*|__|`|~~'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
