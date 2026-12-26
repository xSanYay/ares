// Profile-scoped homepage data: exact unread transcript messages and recent
// cron-run output, read through the same authenticated dashboard as NextGen.
import 'dart:convert';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../core/models/background_report.dart';
import '../../core/services/connection_manager.dart';
import '../../core/services/dashboard_api_client.dart';
import '../../core/services/mobile_push_service.dart';
import '../../core/services/session_search_client.dart';
import '../../core/utils/session_sources.dart';
import '../../core/utils/scheduled_reply.dart';
import 'history_rows.dart';
import 'nextgen_gateway.dart';
import 'seen_chats.dart';
import 'personal_followups.dart';

enum AgentInboxMessageKind { incoming, agentReply, cron }

@immutable
class AgentInboxItem {
  const AgentInboxItem({
    required this.profile,
    required this.sessionId,
    this.messageIdentity,
    required this.title,
    required this.preview,
    required this.timestamp,
    this.body,
    required this.kind,
    this.isUnread = false,
    this.previewOnly = false,
    this.deliveryChatId,
    this.personalFollowup = false,
  });

  final String? profile;
  final String sessionId;
  final String? messageIdentity;
  final String title;
  final String preview;
  final String? body;
  final DateTime timestamp;
  final AgentInboxMessageKind kind;
  final bool isUnread;
  final bool previewOnly;
  final String? deliveryChatId;
  final bool personalFollowup;

  bool get hasStoredSession => !sessionId.startsWith('cron_output:');

  String get inboxId => jsonEncode([
    profile,
    sessionId,
    messageIdentity,
    timestamp.microsecondsSinceEpoch,
  ]);
}

/// Whether a scheduled result belongs in the chat currently being rendered.
///
/// Profile-level Digest results may be surfaced in their delivered transcript
/// when that transcript contains the delivery marker, or in the cron run's
/// own session. A result must never be copied into an unrelated/new chat just
/// because it belongs to the same profile.
bool ngCronResultBelongsToChat(
  AgentInboxItem result, {
  required String? chatSessionId,
  bool hasTranscriptDelivery = false,
}) => result.personalFollowup
    ? chatSessionId != null && result.deliveryChatId == chatSessionId
    : hasTranscriptDelivery ||
          (chatSessionId != null && result.sessionId == chatSessionId);

@immutable
class NgAgentInboxSnapshot {
  const NgAgentInboxSnapshot({
    required this.profiles,
    required this.messages,
    required this.errors,
    required this.sessionsByProfile,
  });

  final List<String?> profiles;
  final List<AgentInboxItem> messages;
  final Map<String?, List<Session>> sessionsByProfile;

  /// Read errors keyed by a short source label. Other successful sections stay
  /// available when one profile endpoint or one transcript fails.
  final Map<String, String> errors;
}

typedef NgDigestEntry = ({
  Map<String, String> names,
  NgAgentInboxSnapshot snapshot,
  DateTime loadedAt,
});

/// The last usable Digest snapshot for the current gateway.
class NgDigestCache {
  NgDigestEntry? entry;

  static final _store = FlutterSecureCredentialStore();
  static bool get _persistent =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static String _key(SavedConnection connection) =>
      'ares.digest.v1.${connection.id}';

  static String _binding(SavedConnection connection) =>
      MobilePushService.binding(connection.copyWith(clearGatewayProfile: true));

  Future<NgDigestEntry?> restore(SavedConnection connection) async {
    if (!_persistent) return null;
    try {
      final raw = await _store.read(_key(connection));
      if (raw == null) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['schema'] != 2 || data['binding'] != _binding(connection))
        return null;
      final loadedAt = DateTime.fromMillisecondsSinceEpoch(data['at'] as int);
      if (DateTime.now().difference(loadedAt) > const Duration(days: 7)) {
        return null;
      }
      return (
        names: Map<String, String>.from(data['names'] as Map),
        loadedAt: loadedAt,
        snapshot: NgAgentInboxSnapshot(
          profiles: List<String?>.from(data['profiles'] as List),
          messages: [
            for (final row in data['items'] as List)
              AgentInboxItem(
                profile: row['profile'] as String?,
                sessionId: row['session'] as String,
                messageIdentity: row['id'] as String?,
                title: row['title'] as String,
                preview: row['preview'] as String,
                body: row['body'] as String?,
                timestamp: DateTime.fromMicrosecondsSinceEpoch(
                  row['time'] as int,
                ),
                kind: AgentInboxMessageKind.values.byName(
                  row['kind'] as String,
                ),
                isUnread: row['unread'] == true,
                previewOnly: row['previewOnly'] == true,
                deliveryChatId: row['deliveryChatId'] as String?,
                personalFollowup: row['personalFollowup'] == true,
              ),
          ],
          errors: const {},
          sessionsByProfile: const {},
        ),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(SavedConnection connection, NgDigestEntry value) async {
    if (!_persistent) return;
    try {
      await _store.write(
        _key(connection),
        jsonEncode({
          'schema': 2,
          'binding': _binding(connection),
          'at': value.loadedAt.millisecondsSinceEpoch,
          'names': value.names,
          'profiles': value.snapshot.profiles,
          'items': [
            for (final item in value.snapshot.messages.take(100))
              {
                'profile': item.profile,
                'session': item.sessionId,
                'id': item.messageIdentity,
                'title': item.title,
                'preview': item.preview,
                'body': item.body != null && item.body!.length <= 2000
                    ? item.body
                    : null,
                'previewOnly':
                    item.previewOnly || (item.body?.length ?? 0) > 2000,
                'time': item.timestamp.microsecondsSinceEpoch,
                'kind': item.kind.name,
                'unread': item.isUnread,
                'deliveryChatId': item.deliveryChatId,
                'personalFollowup': item.personalFollowup,
              },
          ],
        }),
      );
    } catch (_) {
      // The live snapshot still works when secure storage is unavailable.
    }
  }

  static Future<void> forget(SavedConnection connection) async {
    if (!_persistent) return;
    try {
      await _store.delete(_key(connection));
    } catch (_) {
      // The account binding still prevents use by a different connection.
    }
  }
}

@immutable
class _TranscriptMessage {
  const _TranscriptMessage({
    required this.row,
    required this.role,
    required this.timestamp,
  });

  final Map<String, dynamic> row;
  final String role;
  final DateTime timestamp;

  String? get identity =>
      (row['message_id'] ?? row['id'])?.toString().trim().isNotEmpty == true
      ? (row['message_id'] ?? row['id']).toString()
      : null;
}

typedef _InboxTranscript = ({
  (double, int) stamp,
  List<Map<String, dynamic>> rows,
  DateTime at,
});

/// Normalize the gateway's seconds, milliseconds, or ISO-8601 timestamps.
/// Invalid and non-positive values are rejected instead of guessed.
DateTime? ngAgentInboxTimestamp(Object? value) {
  if (value is num) {
    var seconds = value.toDouble();
    if (!seconds.isFinite || seconds <= 0) return null;
    if (seconds >= 100000000000) seconds /= 1000;
    try {
      return DateTime.fromMillisecondsSinceEpoch(
        (seconds * 1000).round(),
        isUtc: true,
      );
    } on RangeError {
      return null;
    }
  }
  if (value is String) {
    final parsed = DateTime.tryParse(value.trim());
    if (parsed == null || parsed.millisecondsSinceEpoch <= 0) return null;
    return parsed.toUtc();
  }
  return null;
}

String _messageText(Map<String, dynamic> row) {
  Object? content = row.containsKey('display_content')
      ? row['display_content']
      : row['content'] ?? row['text'];
  if (content is List) {
    content = content
        .map((part) => part is Map ? part['text'] : part)
        .whereType<String>()
        .join('\n');
  } else if (content is Map) {
    content = content['text'];
  }
  if (content is! String) return '';
  return content.trim();
}

List<_TranscriptMessage> _messages(List<Map<String, dynamic>> rows) {
  final out = <_TranscriptMessage>[];
  for (final row in rows) {
    final role = row['role']?.toString().trim().toLowerCase();
    if (role != 'assistant') continue;
    final metadata = row['display_metadata'];
    if (row['display_kind'] == 'hidden' ||
        (metadata is Map && metadata['model_only'] == true)) {
      continue;
    }
    final timestamp = ngAgentInboxTimestamp(
      row['timestamp'] ?? row['created_at'] ?? row['time'] ?? row['date'],
    );
    if (timestamp == null) continue;
    if (_messageText(row).isEmpty) continue;
    out.add(_TranscriptMessage(row: row, role: role!, timestamp: timestamp));
  }
  out.sort((a, b) => a.timestamp.compareTo(b.timestamp));
  return out;
}

List<_TranscriptMessage> _completedReplies(List<Map<String, dynamic>> rows) {
  final replies = <_TranscriptMessage>[];
  _TranscriptMessage? finalReply;
  for (final row in rows) {
    final role = row['role']?.toString().toLowerCase();
    if (role == 'user' && row['display_kind'] != 'hidden') {
      if (finalReply != null) replies.add(finalReply);
      finalReply = null;
    } else if (role == 'tool' ||
        (row['tool_calls'] is List && (row['tool_calls'] as List).isNotEmpty)) {
      finalReply = null;
    } else if (role == 'assistant') {
      finalReply = _messages([row]).firstOrNull ?? finalReply;
    }
  }
  if (finalReply != null) replies.add(finalReply);
  return replies;
}

/// Projects transcript rows only when the shared session state says the chat
/// is unread. A role and message timestamp are required; session activity by
/// itself cannot create an item.
List<AgentInboxItem> ngAgentInboxItemsForSession(
  Session session,
  List<Map<String, dynamic>> rows, {
  required String? profile,
  double? locallyReadAt,
}) {
  if (!session.unread) return const [];
  final parsed = _completedReplies(rows);
  if (parsed.isEmpty) return const [];
  final readAt = session.lastReadAt;
  final unread = <_TranscriptMessage>[];
  for (final message in parsed) {
    final seconds = message.timestamp.millisecondsSinceEpoch / 1000.0;
    if (readAt != null && readAt > 0 && seconds <= readAt + 1) continue;
    // The inbox supplies a cursor scoped to the profile. An explicit shared
    // mark-unread (zero watermark) overrides a prior local read.
    if (readAt != 0 && locallyReadAt != null && seconds <= locallyReadAt) {
      continue;
    }
    unread.add(message);
  }
  if (unread.isEmpty) return const [];

  // A shared positive watermark is exact enough to include every assistant
  // response after it. Without one, retain only the newest reply; the shared
  // unread bit alone cannot identify which earlier messages were read.
  final eligible = readAt != null && readAt > 0 ? unread : [unread.last];
  return [
    for (final message in eligible)
      AgentInboxItem(
        profile: profile,
        sessionId: session.id,
        messageIdentity: message.identity,
        title: session.title.trim().isEmpty ? 'Untitled' : session.title,
        preview: _preview(_messageText(message.row)),
        body: _messageText(message.row),
        timestamp: message.timestamp,
        kind: AgentInboxMessageKind.agentReply,
        isUnread: true,
      ),
  ];
}

String _preview(String text) =>
    text.length <= 240 ? text : '${text.substring(0, 239).trimRight()}…';

/// Whether a finished cron result is recent and has not been opened.
bool ngIsUnreadCronOutput(
  Session session, {
  required double recentSince,
  double? locallyReadAt,
}) {
  if (session.source != 'cron_output' || session.isActive) return false;
  if (session.preview.trim().isNotEmpty &&
      !scheduledReplyIsVisible(session.preview)) {
    return false;
  }
  final outputAt = session.lastActive > 0
      ? session.lastActive
      : session.startedAt;
  if (outputAt <= 0 || (locallyReadAt != null && outputAt <= locallyReadAt)) {
    return false;
  }
  final readAt = session.lastReadAt;
  if (readAt != null) {
    return session.unread && (readAt == 0 || outputAt > readAt + 1);
  }
  return outputAt > recentSince;
}

String _cronPreview(Session run) {
  final preview = run.preview.trim();
  if (preview.isNotEmpty) return _preview(preview);
  final title = run.title.trim();
  if (title.isNotEmpty && title != 'Untitled' && title != 'Script-only run') {
    return _preview(title);
  }
  return 'Scheduled run finished.';
}

/// Load the dashboard-visible agent inbox for one gateway profile.
///
/// Transcript reads are restricted to sessions explicitly marked unread by
/// the gateway. Activity time alone never creates an inbox item. Cron reads
/// are bounded to the newest jobs/runs and failures are reported per section.
class NextGenAgentInbox {
  NextGenAgentInbox(this.gateway, this.seen);

  final NextGenGateway gateway;
  final NgSeenStore seen;

  static const _historyLimit = 100;
  static const _cronHistoryLimit = 12;
  static final _cachedTranscripts =
      Expando<LinkedHashMap<(String?, String, int), _InboxTranscript>>();
  static const _maxParallel = 4;
  static const _maxLocalReads = 300;
  static const _maxDismissedRows = 2000;
  static const _baselineKey = '__first_home_visit__';

  /// A scheduled run can be mirrored into a regular conversation. Verify the
  /// delivery envelope and run time before treating a search hit as its chat.
  Future<List<Session>> findDeliveryChats(AgentInboxItem item) async {
    final title = item.title.replaceAll(RegExp(r'["\r\n]'), ' ').trim();
    if (title.isEmpty) return const [];
    final profile = item.profile;
    final api = profile == gateway.profile
        ? gateway.api
        : DashboardApiClient.withDashboard(gateway.dashboard, profile: profile);
    try {
      final hits = await SessionSearchClient.searchDashboard(
        gateway.dashboard,
        '"Cron delivery $title"',
        profile: profile ?? 'default',
        limit: 4,
        maySend: () => gateway.workspace.isCurrent,
        timeout: const Duration(seconds: 5),
      );
      final matches = await Future.wait(
        hits.map((hit) async {
          final session = hit.session;
          if (isCronSession(session) || session.source == 'cron_output') {
            return null;
          }
          try {
            final rows = await ngDecodeHistory(
              await api
                  .getMessagesBytes(session.id, limit: 24, latest: true)
                  .timeout(const Duration(seconds: 5)),
            );
            Duration? nearest;
            for (final row in rows) {
              final report = BackgroundReport.fromMessage(row);
              if (report == null ||
                  ngCronDeliveryFor(report)?.title != item.title) {
                continue;
              }
              final timestamp = ngAgentInboxTimestamp(row['timestamp']);
              if (timestamp == null) continue;
              final distance = timestamp.difference(item.timestamp).abs();
              if (distance <= const Duration(minutes: 30) &&
                  (nearest == null || distance < nearest)) {
                nearest = distance;
              }
            }
            return nearest == null
                ? null
                : (session: session, distance: nearest);
          } catch (_) {
            return null;
          }
        }),
      );
      final ranked = matches.nonNulls.toList()
        ..sort((a, b) => a.distance.compareTo(b.distance));
      if (ranked.isEmpty) return const [];
      return ranked
          .takeWhile((match) => match.distance == ranked.first.distance)
          .map((match) => match.session)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> _transcript(
    DashboardApiClient api,
    String? profile,
    Session session, {
    required bool cron,
  }) async {
    final limit = cron ? _cronHistoryLimit : _historyLimit;
    final cache = _cachedTranscripts[gateway] ??= LinkedHashMap();
    final key = (profile, session.id, limit);
    final stamp = (session.lastActive, session.messageCount);
    final cached = cache.remove(key);
    if (cached != null &&
        cached.stamp == stamp &&
        (cron ||
            DateTime.now().difference(cached.at) <
                const Duration(minutes: 2))) {
      cache[key] = cached;
      return cached.rows;
    }
    final bytes = await api.getMessagesBytes(
      session.id,
      limit: limit,
      latest: true,
    );
    final decoded = await ngDecodeHistory(bytes);
    final rows = cron
        ? [for (final message in _messages(decoded)) message.row]
        : decoded;
    cache[key] = (stamp: stamp, rows: rows, at: DateTime.now());
    if (cache.length > 96) cache.remove(cache.keys.first);
    return rows;
  }

  String _readLedgerKey(String? profile) =>
      'nextgen.agent_inbox_reads.${jsonEncode([gateway.connection.id, profile])}';

  String get _dismissedKey =>
      'nextgen.agent_inbox_dismissed.${gateway.connection.id}';

  Set<String> get dismissedItems =>
      (seen.prefs.getStringList(_dismissedKey) ?? const <String>[]).toSet();

  Iterable<AgentInboxItem> unreadItems(
    Iterable<AgentInboxItem> items, {
    bool recheckLocalReads = false,
  }) {
    final dismissed = dismissedItems;
    final ledgers = <String?, Map<String, double>>{};
    return items.where((item) {
      if (!item.isUnread || dismissed.contains(item.inboxId)) return false;
      if (!recheckLocalReads) return true;
      final readAt = ledgers.putIfAbsent(
        item.profile,
        () => _readLedger(item.profile),
      )[item.sessionId];
      return readAt == null ||
          item.timestamp.millisecondsSinceEpoch / 1000.0 > readAt;
    });
  }

  Future<void> markItemsRead(Iterable<AgentInboxItem> items) async {
    final dismissed = dismissedItems;
    for (final item in items) {
      dismissed.remove(item.inboxId);
      dismissed.add(item.inboxId);
    }
    final entries = dismissed.toList();
    await seen.prefs.setStringList(
      _dismissedKey,
      entries.length > _maxDismissedRows
          ? entries.sublist(entries.length - _maxDismissedRows)
          : entries,
    );
  }

  // A refresh can inspect dozens of messages. Decode a profile's read
  // ledger once, but observe changes made while network requests are pending.
  final _ledgers = <String?, (String, Map<String, double>)>{};
  Map<String, double> _readLedger(String? profile) {
    try {
      final raw = seen.prefs.getString(_readLedgerKey(profile));
      if (raw == null) return {};
      final cached = _ledgers[profile];
      if (cached != null && cached.$1 == raw) return cached.$2;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final ledger = {
        for (final entry in decoded.entries)
          if (entry.value is num)
            '${entry.key}': (entry.value as num).toDouble(),
      };
      _ledgers[profile] = (raw, ledger);
      return ledger;
    } catch (_) {
      return {};
    }
  }

  /// Records an opened inbox row in a gateway/profile-scoped local ledger.
  Future<void> markRead({
    required String? profile,
    required String sessionId,
    double? at,
    bool sync = true,
  }) async {
    final ledger = Map<String, double>.of(_readLedger(profile));
    final now = at ?? DateTime.now().millisecondsSinceEpoch / 1000.0;
    final previous = ledger[sessionId];
    if (previous == null || now > previous) ledger[sessionId] = now;
    final userReads = ledger.entries
        .where((entry) => entry.key != _baselineKey)
        .toList();
    if (userReads.length > _maxLocalReads) {
      final oldest = userReads..sort((a, b) => a.value.compareTo(b.value));
      for (final entry in oldest.take(userReads.length - _maxLocalReads)) {
        ledger.remove(entry.key);
      }
    }
    await seen.prefs.setString(_readLedgerKey(profile), jsonEncode(ledger));
    if (!sync || sessionId.startsWith('cron_output:')) return;
    final api = profile == gateway.profile
        ? gateway.api
        : DashboardApiClient.withDashboard(gateway.dashboard, profile: profile);
    try {
      await api.setSessionUnread(sessionId, unread: false);
    } catch (_) {
      // Keep the local profile cursor even if this gateway lacks shared reads.
    }
  }

  Future<NgAgentInboxSnapshot> load({
    List<String?>? profiles,
    int sessionLimit = 60,
    int cronJobLimit = 12,
    int runsPerJob = 5,
  }) async {
    final selected = (profiles ?? [gateway.profile]).toSet().toList();
    // An idle profile should not hold up every other profile. Split the
    // existing four-request budget across at most two profile readers.
    final profileReaders = selected.length > 1 ? 2 : 1;
    final snapshots = await _boundedMap(
      selected,
      (profile) => _loadProfile(
        profile,
        sessionLimit: sessionLimit,
        cronJobLimit: cronJobLimit,
        runsPerJob: runsPerJob,
        parallelism: _maxParallel ~/ profileReaders,
      ),
      parallelism: profileReaders,
    );
    final mergedErrors = <String, String>{};
    final mergedItems = <String, AgentInboxItem>{};
    final sessionsByProfile = <String?, List<Session>>{};
    for (var i = 0; i < selected.length; i++) {
      final profile = selected[i];
      sessionsByProfile.addAll(snapshots[i].sessionsByProfile);
      for (final item in snapshots[i].messages) {
        final key =
            '${profile ?? ''}\u0000${item.sessionId}\u0000${item.messageIdentity ?? item.timestamp.microsecondsSinceEpoch}';
        mergedItems[key] = item;
      }
      for (final entry in snapshots[i].errors.entries) {
        mergedErrors['${profile ?? 'default'}:${entry.key}'] = entry.value;
      }
    }
    final sorted = mergedItems.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return NgAgentInboxSnapshot(
      profiles: List.unmodifiable(selected),
      messages: List.unmodifiable(sorted),
      errors: Map.unmodifiable(mergedErrors),
      sessionsByProfile: Map.unmodifiable(sessionsByProfile),
    );
  }

  Future<NgAgentInboxSnapshot> _loadProfile(
    String? profile, {
    required int sessionLimit,
    required int cronJobLimit,
    required int runsPerJob,
    required int parallelism,
  }) async {
    final errors = <String, String>{};
    final items = <AgentInboxItem>[];
    final sessionsByProfile = <String?, List<Session>>{};
    final recentSince =
        DateTime.now()
            .subtract(const Duration(days: 7))
            .millisecondsSinceEpoch /
        1000.0;
    final api = profile == gateway.profile
        ? gateway.api
        : DashboardApiClient.withDashboard(gateway.dashboard, profile: profile);

    try {
      final page = await api.getSessionsPage(
        limit: sessionLimit.clamp(1, 100),
        offset: 0,
        timeout: ApiClient.requestTimeout,
      );
      sessionsByProfile[profile] = List.unmodifiable(
        page.sessions
            .where(
              (session) =>
                  !session.archived &&
                  !session.isLocalDraft &&
                  session.source != 'cron_output' &&
                  !isCronSession(session) &&
                  !isInternalListingSession(session),
            )
            .toList()
          ..sort((a, b) => b.lastActive.compareTo(a.lastActive)),
      );
      for (final session in page.sessions.where(
        (s) => s.source == 'cron_output',
      )) {
        final outputAt = session.lastActive > 0
            ? session.lastActive
            : session.startedAt;
        final localReadAt = _readLedger(profile)[session.id];
        if (session.isActive || outputAt <= recentSince) continue;
        if (session.preview.trim().isNotEmpty &&
            !scheduledReplyIsVisible(session.preview))
          continue;
        final unread = ngIsUnreadCronOutput(
          session,
          recentSince: recentSince,
          locallyReadAt: localReadAt,
        );
        items.add(
          AgentInboxItem(
            profile: profile,
            sessionId: session.id,
            messageIdentity: session.id,
            title: session.title.trim().isEmpty ? 'Cron output' : session.title,
            preview: _cronPreview(session),
            body: session.preview.trim().isEmpty
                ? null
                : session.preview.trim(),
            timestamp: _dateFromEpoch(outputAt),
            kind: AgentInboxMessageKind.cron,
            isUnread: unread,
            previewOnly: true,
          ),
        );
      }
      final candidates = page.sessions
          .where(
            (s) =>
                !s.archived &&
                s.unread &&
                s.source != 'cron_output' &&
                s.source != 'cron',
          )
          .toList(growable: false);
      final results = await _boundedMap(candidates, (session) async {
        try {
          final rows = await _transcript(api, profile, session, cron: false);
          return _unreadItems(session, rows, profile);
        } catch (error) {
          errors['session:${session.id}'] = _errorText(error);
          return const <AgentInboxItem>[];
        }
      }, parallelism: parallelism);
      for (final batch in results) {
        items.addAll(batch);
      }
    } catch (error) {
      errors['sessions'] = _errorText(error);
    }

    try {
      final jobs = await _cronJobs(profile);
      final followups = profile == 'personal'
          ? jobs.where(isPersonalFollowupsJob).firstOrNull
          : null;
      final selected = [
        if (followups != null) followups,
        ...jobs
            .where((job) => !identical(job, followups))
            .take(cronJobLimit.clamp(0, 30)),
      ];
      final results = await _boundedMap(selected, (job) async {
        final jobId = (job['id'] ?? job['job_id'])?.toString().trim() ?? '';
        if (jobId.isEmpty) return const <AgentInboxItem>[];
        try {
          final isFollowUp = identical(job, followups);
          final deliveryChat = isFollowUp
              ? sessionsByProfile[profile]
                    ?.where(
                      (session) =>
                          session.source == 'local' ||
                          session.source == 'desktop' ||
                          session.source == 'gateway',
                    )
                    .firstOrNull
              : null;
          final runs = await _cronRuns(
            profile,
            jobId,
            isFollowUp ? 40 : runsPerJob.clamp(1, 5),
          );
          final outputs = <AgentInboxItem>[];
          for (final (run, schedulerOwned) in runs) {
            final localReadAt = _readLedger(profile)[run.id];
            final synthetic =
                run.source == 'cron_output' ||
                run.id.startsWith('cron_output:');
            if (schedulerOwned ?? run.isActive) continue;
            final runAt = run.lastActive > 0 ? run.lastActive : run.startedAt;
            if (runAt <= recentSince ||
                (isFollowUp &&
                    DateTime.now().difference(_dateFromEpoch(runAt)) >
                        const Duration(days: 1)))
              continue;

            var content = run.preview.trim();
            var previewOnly = true;
            if (!synthetic) {
              try {
                final replies = await _transcript(
                  api,
                  profile,
                  run,
                  cron: true,
                );
                if (replies.isNotEmpty) {
                  content = _messageText(replies.last);
                  previewOnly = false;
                }
              } catch (error) {
                errors['cron-run:${run.id}'] = _errorText(error);
              }
            }
            if (content.isNotEmpty && !scheduledReplyIsVisible(content))
              continue;
            if (isFollowUp && (previewOnly || content.isEmpty)) continue;
            final unread = synthetic
                ? ngIsUnreadCronOutput(
                    run,
                    recentSince: recentSince,
                    locallyReadAt: localReadAt,
                  )
                : (localReadAt == null || runAt > localReadAt) &&
                      (run.lastReadAt == null || run.unread);
            outputs.add(
              AgentInboxItem(
                profile: profile,
                sessionId: run.id,
                messageIdentity: run.id,
                title: _cronTitle(job, run),
                preview: content.isEmpty
                    ? _cronPreview(run)
                    : _preview(content),
                body: content.isEmpty ? null : content,
                timestamp: _dateFromEpoch(runAt),
                kind: AgentInboxMessageKind.cron,
                isUnread: unread,
                previewOnly: previewOnly,
                personalFollowup: isFollowUp,
                deliveryChatId: deliveryChat?.id,
              ),
            );
          }
          return outputs;
        } catch (error) {
          errors['cron:$jobId'] = _errorText(error);
          return const <AgentInboxItem>[];
        }
      }, parallelism: parallelism);
      for (final batch in results) {
        items.addAll(batch);
      }
    } catch (error) {
      errors['cron'] = _errorText(error);
    }

    items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return NgAgentInboxSnapshot(
      profiles: [profile],
      messages: List.unmodifiable(items),
      errors: Map.unmodifiable(errors),
      sessionsByProfile: Map.unmodifiable(sessionsByProfile),
    );
  }

  List<AgentInboxItem> _unreadItems(
    Session session,
    List<Map<String, dynamic>> rows,
    String? profile,
  ) {
    final localReadAt =
        _readLedger(profile)[session.id] ??
        (profile == null ? seen.chats.chats[session.id] : null);
    return ngAgentInboxItemsForSession(
      session,
      rows,
      profile: profile,
      locallyReadAt: localReadAt,
    );
  }

  Future<List<Map<String, dynamic>>> _cronJobs(String? profile) async {
    final response = await gateway.dashboard.apiRequest(
      'GET',
      'cron/jobs',
      queryParameters: profile == null ? null : {'profile': profile},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DashboardRequestException(
        response.statusCode,
        dashboardErrorMessage(response),
      );
    }
    final decoded = jsonDecode(response.body);
    final raw = decoded is List
        ? decoded
        : decoded is Map
        ? (decoded['jobs'] ?? decoded['data'])
        : null;
    return raw is List
        ? raw.whereType<Map>().map(Map<String, dynamic>.from).toList()
        : const [];
  }

  Future<List<(Session, bool?)>> _cronRuns(
    String? profile,
    String jobId,
    int limit,
  ) async {
    final response = await gateway.dashboard.apiRequest(
      'GET',
      'cron/jobs/${Uri.encodeComponent(jobId)}/runs',
      queryParameters: {'profile': ?profile, 'limit': '$limit'},
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw DashboardRequestException(
        response.statusCode,
        dashboardErrorMessage(response),
      );
    }
    final decoded = jsonDecode(response.body);
    final raw = decoded is Map ? decoded['runs'] : null;
    return raw is List
        ? raw
              .whereType<Map>()
              .map(
                (row) => (
                  Session.fromJson(Map<String, dynamic>.from(row)),
                  row['scheduler_owned'] is bool
                      ? row['scheduler_owned'] as bool
                      : null,
                ),
              )
              .toList()
        : const [];
  }

  static String _cronTitle(Map<String, dynamic> job, Session run) {
    final title = (job['name'] ?? job['title'])?.toString().trim();
    return title?.isNotEmpty == true ? title! : run.title;
  }

  static DateTime _dateFromEpoch(double seconds) =>
      DateTime.fromMillisecondsSinceEpoch(
        (seconds * 1000).round(),
        isUtc: true,
      );

  static String _errorText(Object error) =>
      error is DashboardRequestException ? error.message : error.toString();

  Future<List<T>> _boundedMap<S, T>(
    List<S> values,
    Future<T> Function(S) convert, {
    required int parallelism,
  }) async {
    final result = List<T?>.filled(values.length, null);
    var next = 0;
    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= values.length) return;
        result[index] = await convert(values[index]);
      }
    }

    await Future.wait([
      for (var i = 0; i < parallelism && i < values.length; i++) worker(),
    ]);
    return [for (final value in result) value as T];
  }
}
