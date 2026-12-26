import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../nextgen/nextgen_preferences.dart';
import '../../nextgen/data/home_widget.dart';
import '../utils/scheduled_reply.dart';
import 'connection_manager.dart';
import 'dashboard_api_client.dart';
import 'gateway_fleet.dart';
import 'mobile_push_service.dart';
import 'notification_prefs.dart';

const _channel = MethodChannel(
  'com.hermesagent.hermes_android/cron_notifications',
);
const _listLimit = 100;
const _requestTimeout = Duration(seconds: 5);

/// Runs in Android's headless engine, independently of the chat socket.
Future<void> runCronNotificationWorker() async {
  try {
    await AresHomeWidget.refresh().timeout(const Duration(seconds: 28));
  } catch (_) {
    // The last result stays visible until the next refresh.
  }
  var retry = false;
  try {
    retry = !await _checkScheduledResults();
  } catch (_) {
    retry = true;
  }
  await _channel.invokeMethod<void>('finish', retry);
}

SavedConnection? _selectedConnection(
  ConnectionManager manager,
  SharedPreferences prefs,
  List<SavedConnection> saved,
) {
  final selected =
      GatewayFleet.primaryId(manager, saved) ??
      NextGenPreferences.currentConnectionId(prefs);
  return saved.where((c) => c.id == selected).firstOrNull ??
      saved.where((c) => c.singleLogin).firstOrNull;
}

Future<bool> _checkScheduledResults() async {
  await NotificationPrefsStore.load();
  if (!notificationKindEnabled(HermesNotificationKind.backgroundDone) ||
      await _channel.invokeMethod<bool>('canNotify') != true) {
    return true;
  }
  final prefs = await SharedPreferences.getInstance();
  final manager = ConnectionManager(prefs);
  final saved = await manager.loadConnectionsWithSecrets();
  final connection = _selectedConnection(manager, prefs, saved);
  if (connection == null) return true;
  final metadata = manager.mobilePushConsentMetadata(connection.id);
  if (metadata == null) return true;

  final binding = MobilePushService.binding(connection);
  final key = 'ares.cron_notification.results.$binding';
  final dashboard = DashboardClient.fromConnection(connection);
  try {
    List<String> profiles;
    try {
      profiles = await DashboardApiClient.profilesFromDashboard(dashboard);
    } on DashboardRequestException catch (error) {
      if (error.statusCode != 404) rethrow;
      profiles = const [];
    }
    final earliest =
        DateTime.now()
            .subtract(const Duration(days: 1))
            .millisecondsSinceEpoch /
        1000;
    final stored = _seenResults(prefs.getString(key), earliest);
    final checked = Map<String, double>.of(stored);
    final deadline = DateTime.now().add(const Duration(seconds: 50));
    var count = 0;
    var complete = true;
    for (final profile in <String?>{
      if (profiles.isEmpty) connection.gatewayProfile else ...profiles,
    }) {
      final legacyKey = 'ares.cron_notification.v1.$binding.${profile ?? ""}';
      final cutoff = prefs.getDouble(legacyKey) ?? earliest;
      try {
        final result = await _scanProfile(
          dashboard,
          profile,
          cutoff > earliest ? cutoff : earliest,
          checked,
          deadline,
        );
        count += result.count;
        complete = complete && result.complete;
      } catch (_) {
        complete = false;
      }
      if (DateTime.now().isAfter(deadline)) {
        complete = false;
        break;
      }
    }

    if (checked.length == stored.length) return complete;
    // Account choice and preferences can change while the job is in flight.
    await prefs.reload();
    final current = await manager.loadConnectionsWithSecrets();
    final selected = _selectedConnection(manager, prefs, current);
    await NotificationPrefsStore.load();
    if (!notificationKindEnabled(HermesNotificationKind.backgroundDone) ||
        selected == null ||
        MobilePushService.binding(selected) != binding) {
      return true;
    }
    if (count > 0) {
      final posted = await _channel.invokeMethod<bool>('notify', {
        'count': count,
        'account': connection.id,
        'metadata': jsonEncode(metadata),
      });
      if (posted != true) return false;
    }
    // One write acknowledges the whole displayed batch. Store no reply text.
    return await prefs.setString(key, jsonEncode(checked)) && complete;
  } finally {
    dashboard.close();
  }
}

Map<String, double> _seenResults(String? value, double earliest) {
  if (value == null) return {};
  try {
    final data = jsonDecode(value) as Map<String, dynamic>;
    return {
      for (final entry in data.entries)
        if (entry.value is num && entry.value > earliest)
          entry.key: (entry.value as num).toDouble(),
    };
  } on FormatException {
    return {};
  } on TypeError {
    return {};
  }
}

Future<({int count, bool complete})> _scanProfile(
  DashboardClient dashboard,
  String? profile,
  double cutoff,
  Map<String, double> checked,
  DateTime deadline,
) async {
  final response = await dashboard.apiRequest(
    'GET',
    'sessions',
    queryParameters: {
      'source': 'cron',
      'order': 'recent',
      'limit': '$_listLimit',
      'archived': 'include',
      'profile': ?profile,
    },
    timeout: _requestTimeout,
  );
  if (response.statusCode != 200) throw StateError('Cron listing failed');
  final data = jsonDecode(response.body) as Map<String, dynamic>;
  if ((data['storage'] as Map?)?.isNotEmpty == true) {
    throw StateError('Cron history unavailable');
  }
  final candidates = <String, ({String id, double endedAt})>{};
  for (final row in (data['sessions'] as List).cast<Map<String, dynamic>>()) {
    final id = row['id'];
    final ended = row['ended_at'];
    if (row['source'] != 'cron' ||
        row['end_reason'] != 'cron_complete' ||
        id is! String ||
        id.isEmpty ||
        ended is! num ||
        !ended.isFinite ||
        ended <= cutoff) {
      continue;
    }
    // Use the canonical profile stamped by the dashboard even for an implicit
    // default profile, and keep distinct runs with equal completion times.
    final identity = jsonEncode([row['profile'] ?? profile, id, ended]);
    if (!checked.containsKey(identity)) {
      candidates[identity] = (id: id, endedAt: ended.toDouble());
    }
  }
  var count = 0;
  var complete = true;
  final pending = candidates.entries.toList();
  for (var offset = 0; offset < pending.length; offset += 8) {
    if (DateTime.now().isAfter(deadline)) {
      return (count: count, complete: false);
    }
    final batch = pending.skip(offset).take(8);
    await Future.wait(
      batch.map((entry) async {
        try {
          final response = await dashboard.apiRequest(
            'GET',
            'sessions/${Uri.encodeComponent(entry.value.id)}/messages',
            queryParameters: {
              'order': 'latest',
              'limit': '8',
              'inline_images': 'false',
              'profile': ?profile,
            },
            timeout: _requestTimeout,
          );
          if (response.statusCode != 200) {
            throw StateError('Cron reply unavailable');
          }
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (cronResultHasReply((body['messages'] as List).cast<Map>())) {
            count++;
          }
          checked[entry.key] = entry.value.endedAt;
        } catch (_) {
          // Leave this run eligible for a later retry even if others were read.
          complete = false;
        }
      }),
    );
  }
  return (count: count, complete: complete);
}

/// Detects the gateway's usual autonomous silence markers in the final reply.
bool cronResultHasReply(List<Map> messages) {
  final assistant = messages.reversed.firstWhere(
    (row) => row['role'] == 'assistant',
    orElse: () => const {},
  );
  final content = assistant['content'];
  if (content is! String) return false;
  return scheduledReplyIsVisible(content);
}
