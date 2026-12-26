import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'connection_manager.dart';
import 'connection_mutation_barrier.dart';
import 'mobile_push_service.dart';

/// Read-only Android copies of the last chat list and transcript pages.
/// The gateway owns the real history. These copies never supply a resume,
/// request response, or message submission to the gateway.
class OfflineChatStore {
  OfflineChatStore(this.connection, {CredentialStore? storage})
    : _storage = storage ?? _secure,
      enabled =
          storage != null ||
          (!kIsWeb && defaultTargetPlatform == TargetPlatform.android),
      _epoch = ConnectionMutationBarrier.capture(connection.id);

  static final _secure = FlutterSecureCredentialStore();
  static final _writes = <String, Future<void>>{};
  static const recentCount = 8;
  static const _maxRoster = 60;
  static const _maxHistoryBytes = 96 * 1024;
  static const _maxAccountBytes = 768 * 1024;
  static const _maxTranscripts = 32;

  final SavedConnection connection;
  final CredentialStore _storage;
  final bool enabled;
  final Object? _epoch;
  late final _account = MobilePushService.binding(
    connection.copyWith(clearGatewayProfile: true),
  );
  String get _profile => connection.gatewayProfile ?? '';
  String get _key => _storageKey(connection.id);
  bool get _current =>
      ConnectionMutationBarrier.isCurrent(connection.id, _epoch);

  static String _storageKey(String id) => 'ares.offline_chats.v1.$id';

  // Serialize updates across profile switches and parked chat controllers.
  static Future<void> _enqueue(String key, Future<void> Function() operation) {
    final next = (_writes[key] ?? Future<void>.value()).then((_) async {
      try {
        await operation();
      } catch (_) {
        // Storage failure must never block a live chat.
      }
    });
    _writes[key] = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_writes[key], next)) _writes.remove(key);
      }),
    );
    return next;
  }

  static Future<void> forget(String connectionId) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return Future.value();
    }
    final key = _storageKey(connectionId);
    return _enqueue(key, () => _secure.delete(key));
  }

  Future<Map<String, dynamic>> _read() async {
    try {
      final raw = await _storage.read(_key);
      final value = raw == null ? null : jsonDecode(raw);
      if (value is Map<String, dynamic> && value['account'] == _account) {
        return value;
      }
    } catch (_) {
      // An unavailable keystore just means there is no offline copy.
    }
    return {
      'account': _account,
      'rosters': <String, dynamic>{},
      'history': <String, dynamic>{},
    };
  }

  Future<List<Session>> readRoster() async {
    if (!enabled || !_current) return const [];
    try {
      final data = await _read();
      if (!_current) return const [];
      final rows = (data['rosters'] as Map)[_profile];
      return rows is List
          ? rows
                .whereType<Map<String, dynamic>>()
                .map(Session.fromJson)
                .toList()
          : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> writeRoster(List<Session> sessions) => _change((data) {
    (data['rosters'] as Map)[_profile] = [
      for (final session in sessions.take(_maxRoster))
        {
          'id': session.id,
          'title': session.title,
          'model': session.model,
          'source': session.source,
          'message_count': session.messageCount,
          'is_active': false,
          'started_at': session.startedAt,
          'last_active': session.lastActive,
          'pinned': session.pinned,
          'unread': session.unread,
          'last_read_at': session.lastReadAt,
          '_lineage_root_id': session.lineageRootId,
        },
    ];
  });

  String _historyKey(String id) => jsonEncode([_profile, id]);

  Future<List<Map<String, dynamic>>?> readHistory(String id) async {
    if (!enabled || !_current) return null;
    try {
      final data = await _read();
      if (!_current) return null;
      final rows = (data['history'] as Map)[_historyKey(id)]?['rows'];
      return rows is List
          ? rows.whereType<Map<String, dynamic>>().toList()
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<Set<String>> freshHistories(List<Session> sessions) async {
    if (!enabled || !_current) return const {};
    final data = await _read();
    if (!_current) return const {};
    final history = data['history'] as Map?;
    return {
      for (final s in sessions)
        if (((history?[_historyKey(s.id)] as Map?)?['at'] as int? ?? 0) >=
            (s.lastActive * 1000).ceil())
          s.id,
    };
  }

  Future<void> writeHistory(
    String id,
    List<Map<String, dynamic>> rows, {
    required int requestedAt,
  }) async {
    if (!enabled || !_current) return;
    // Keep recent text, without image bytes, tool outputs, or replay metadata.
    var bytes = 0;
    final copy = <Map<String, dynamic>>[];
    for (final row in rows.reversed) {
      final role = row['role'];
      final text = row['display_content'] ?? row['content'];
      if ((role != 'user' && role != 'assistant') ||
          text is! String ||
          text.trim().isEmpty ||
          row['tool_calls'] is List && (row['tool_calls'] as List).isNotEmpty ||
          row['display_kind'] == 'hidden') {
        continue;
      }
      final entry = <String, dynamic>{
        'role': role,
        'id': row['id']?.toString(),
        'timestamp': row['timestamp'] ?? row['created_at'],
        'content': text,
      };
      final size = utf8.encode(jsonEncode(entry)).length;
      if (size > _maxHistoryBytes && copy.isEmpty) return;
      if (bytes + size > _maxHistoryBytes) break;
      bytes += size;
      copy.add(entry);
    }
    if (copy.isEmpty && rows.isNotEmpty) return;
    await _change((data) {
      final history = data['history'] as Map;
      final key = _historyKey(id);
      final previous = history[key]?['at'] as int? ?? 0;
      if (previous > requestedAt) return;
      history.remove(key);
      history[key] = {'at': requestedAt, 'rows': copy.reversed.toList()};
    });
  }

  Future<void> _change(void Function(Map<String, dynamic>) edit) {
    if (!enabled || !_current) return Future.value();
    return _enqueue(_key, () async {
      if (!_current) return;
      final data = await _read();
      if (!_current) return;
      edit(data);
      final history = data['history'] as Map;
      while (history.length > _maxTranscripts) {
        history.remove(history.keys.first);
      }
      var serialized = jsonEncode(data);
      while (utf8.encode(serialized).length > _maxAccountBytes &&
          history.isNotEmpty) {
        history.remove(history.keys.first);
        serialized = jsonEncode(data);
      }
      if (_current) await _storage.write(_key, serialized);
    });
  }
}
