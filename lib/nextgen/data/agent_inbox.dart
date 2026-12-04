// Profile-scoped homepage data: exact unread transcript messages and recent
// cron-run output, read through the same authenticated dashboard as NextGen.
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/services/connection_manager.dart';
import '../../core/services/dashboard_api_client.dart';
import 'history_rows.dart';
import 'nextgen_gateway.dart';
import 'seen_chats.dart';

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
    required this.kind,
    this.isUnread = false,
  });

  final String? profile;
  final String sessionId;
  final String? messageIdentity;
  final String title;
  final String preview;
  final DateTime timestamp;
  final AgentInboxMessageKind kind;
  final bool isUnread;
}

@immutable
class NgAgentInboxSnapshot {
  const NgAgentInboxSnapshot({
    required this.profiles,
    required this.messages,
    required this.errors,
  });

  final List<String?> profiles;
  final List<AgentInboxItem> messages;

  /// Read errors keyed by a short source label. Other successful sections stay
  /// available when one profile endpoint or one transcript fails.
  final Map<String, String> errors;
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
  Object? content = row['display_content'] ?? row['content'] ?? row['text'];
  if (content is List) {
    content = content
        .map((part) => part is Map ? part['text'] : part)
        .whereType<String>()
        .join(' ');
  } else if (content is Map) {
    content = content['text'];
  }
  if (content is! String) return '';
  return content.replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<_TranscriptMessage> _messages(List<Map<String, dynamic>> rows) {
  final out = <_TranscriptMessage>[];
  for (final row in rows) {
    final role = row['role']?.toString().trim().toLowerCase();
    if (role != 'assistant') continue;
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
  final parsed = _messages(rows);
  if (parsed.isEmpty) return const [];
  final readAt = session.lastReadAt;
  final unread = <_TranscriptMessage>[];
  for (final message in parsed) {
    final seconds = message.timestamp.millisecondsSinceEpoch / 1000.0;
    if (readAt != null && readAt > 0 && seconds <= readAt + 1) continue;
    // Local looks are connection-scoped in older clients, so only apply the
    // local overlay for an unprofiled gateway. Profiled sessions rely on that
    // profile's shared watermark and cannot collide with another profile's id.
    if (profile == null &&
        readAt != 0 &&
        locallyReadAt != null &&
        seconds <= locallyReadAt + 1) {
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
        timestamp: message.timestamp,
        kind: AgentInboxMessageKind.agentReply,
        isUnread: true,
      ),
  ];
}

String _preview(String text) =>
    text.length <= 240 ? text : '${text.substring(0, 239).trimRight()}…';

/// Whether a dashboard `cron_output` row is newer than the profile baseline
/// or its shared/local read marker. Rows without a tangible preview are
/// scheduler metadata and do not enter the inbox.
bool ngIsUnreadCronOutput(
  Session session, {
  required double firstHomeVisitAt,
  double? locallyReadAt,
}) {
  if (session.source != 'cron_output' || session.preview.trim().isEmpty) {
    return false;
  }
  final outputAt = session.lastActive > 0
      ? session.lastActive
      : session.startedAt;
  if (outputAt <= 0) return false;
  final readAt = session.lastReadAt;
  if (readAt != null) {
    return session.unread && (readAt == 0 || outputAt > readAt + 1);
  }
  return outputAt > firstHomeVisitAt + 1 &&
      (locallyReadAt == null || outputAt > locallyReadAt + 1);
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

  static const _historyLimit = 80;
  static const _maxParallel = 4;
  static const _maxLocalReads = 300;
  static const _baselineKey = '__first_home_visit__';

  String _readLedgerKey(String? profile) =>
      'nextgen.agent_inbox_reads.${jsonEncode([gateway.connection.id, profile])}';

  Map<String, double> _readLedger(String? profile) {
    try {
      final raw = seen.prefs.getString(_readLedgerKey(profile));
      final decoded = raw == null ? null : jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.value is num)
            '${entry.key}': (entry.value as num).toDouble(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<double> _baseline(String? profile) async {
    final ledger = _readLedger(profile);
    final before = ledger[_baselineKey];
    if (before != null) return before;
    final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
    ledger[_baselineKey] = now;
    await seen.prefs.setString(_readLedgerKey(profile), jsonEncode(ledger));
    return now;
  }

  /// Records an opened inbox row in a gateway/profile-scoped local ledger.
  Future<void> markRead({
    required String? profile,
    required String sessionId,
    double? at,
    bool sync = true,
  }) async {
    final ledger = _readLedger(profile);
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
    int runsPerJob = 1,
  }) async {
    final selected = (profiles ?? [gateway.profile]).toSet().toList();
    final snapshots = <NgAgentInboxSnapshot>[];
    for (final profile in selected) {
      snapshots.add(
        await _loadProfile(
          profile,
          sessionLimit: sessionLimit,
          cronJobLimit: cronJobLimit,
          runsPerJob: runsPerJob,
        ),
      );
    }
    final mergedErrors = <String, String>{};
    final mergedItems = <String, AgentInboxItem>{};
    for (var i = 0; i < selected.length; i++) {
      final profile = selected[i];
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
    );
  }

  Future<NgAgentInboxSnapshot> _loadProfile(
    String? profile, {
    required int sessionLimit,
    required int cronJobLimit,
    required int runsPerJob,
  }) async {
    final errors = <String, String>{};
    final items = <AgentInboxItem>[];
    final cronBaseline = await _baseline(profile);
    final api = profile == gateway.profile
        ? gateway.api
        : DashboardApiClient.withDashboard(gateway.dashboard, profile: profile);

    try {
      final page = await api.getSessionsPage(
        limit: sessionLimit.clamp(1, 100),
        offset: 0,
        timeout: ApiClient.requestTimeout,
      );
      for (final session in page.sessions.where(
        (s) => s.source == 'cron_output' && s.preview.trim().isNotEmpty,
      )) {
        final outputAt = session.lastActive > 0
            ? session.lastActive
            : session.startedAt;
        final localReadAt = _readLedger(profile)[session.id];
        if (!ngIsUnreadCronOutput(
          session,
          firstHomeVisitAt: cronBaseline,
          locallyReadAt: localReadAt,
        )) {
          continue;
        }
        items.add(
          AgentInboxItem(
            profile: profile,
            sessionId: session.id,
            messageIdentity: session.id,
            title: session.title.trim().isEmpty ? 'Cron output' : session.title,
            preview: _preview(session.preview.trim()),
            timestamp: _dateFromEpoch(outputAt),
            kind: AgentInboxMessageKind.cron,
            isUnread: true,
          ),
        );
      }
      final candidates = page.sessions
          .where((s) => !s.archived && s.unread && s.source != 'cron_output')
          .toList(growable: false);
      final results = await _boundedMap(candidates, (session) async {
        try {
          final body = await api.getMessagesBytes(
            session.id,
            limit: _historyLimit,
            latest: true,
          );
          return _unreadItems(session, await ngDecodeHistory(body), profile);
        } catch (error) {
          errors['session:${session.id}'] = _errorText(error);
          return const <AgentInboxItem>[];
        }
      });
      for (final batch in results) {
        items.addAll(batch);
      }
    } catch (error) {
      errors['sessions'] = _errorText(error);
    }

    try {
      final jobs = await _cronJobs(profile);
      final selected = jobs.take(cronJobLimit.clamp(0, 30)).toList();
      final results = await _boundedMap(selected, (job) async {
        final jobId = (job['id'] ?? job['job_id'])?.toString().trim() ?? '';
        if (jobId.isEmpty) return const <AgentInboxItem>[];
        try {
          final runs = await _cronRuns(profile, jobId, runsPerJob.clamp(1, 5));
          final outputs = <AgentInboxItem>[];
          for (final run in runs) {
            final localReadAt = _readLedger(profile)[run.id];
            final synthetic =
                run.source == 'cron_output' ||
                run.id.startsWith('cron_output:');
            if (synthetic) {
              if (run.id.endsWith(':latest') || run.id.contains(':exec:')) {
                continue;
              }
              if (!ngIsUnreadCronOutput(
                run,
                firstHomeVisitAt: cronBaseline,
                locallyReadAt: localReadAt,
              )) {
                continue;
              }
              final outputAt = run.lastActive > 0
                  ? run.lastActive
                  : run.startedAt;
              outputs.add(
                AgentInboxItem(
                  profile: profile,
                  sessionId: run.id,
                  messageIdentity: run.id,
                  title: _cronTitle(job, run),
                  preview: _preview(run.preview.trim()),
                  timestamp: _dateFromEpoch(outputAt),
                  kind: AgentInboxMessageKind.cron,
                  isUnread: true,
                ),
              );
              continue;
            }
            // Only saved assistant transcript rows are projected below; live
            // runs are omitted until the dashboard reports them inactive.
            if (run.isActive) continue;
            final hasSharedReadMetadata = run.lastReadAt != null;
            if (!run.unread && hasSharedReadMetadata) {
              continue;
            }
            try {
              final body = await api.getMessagesBytes(
                run.id,
                limit: _historyLimit,
                latest: true,
              );
              final projectionSession = run.withReadState(
                unread: true,
                lastReadAt: run.unread ? run.lastReadAt : null,
              );
              final exact = ngAgentInboxItemsForSession(
                projectionSession,
                await ngDecodeHistory(body),
                profile: profile,
                locallyReadAt: localReadAt,
              ).where((item) => item.kind == AgentInboxMessageKind.agentReply);
              for (final output in exact) {
                final outputAt =
                    output.timestamp.millisecondsSinceEpoch / 1000.0;
                if (!run.unread &&
                    (outputAt <= cronBaseline + 1 ||
                        (localReadAt != null && outputAt <= localReadAt + 1))) {
                  continue;
                }
                outputs.add(
                  AgentInboxItem(
                    profile: profile,
                    sessionId: run.id,
                    messageIdentity:
                        output.messageIdentity ?? 'cron:$jobId:${run.id}',
                    title: _cronTitle(job, run),
                    preview: output.preview,
                    timestamp: output.timestamp,
                    kind: AgentInboxMessageKind.cron,
                    isUnread: true,
                  ),
                );
              }
            } catch (error) {
              errors['cron-run:${run.id}'] = _errorText(error);
            }
          }
          return outputs;
        } catch (error) {
          errors['cron:$jobId'] = _errorText(error);
          return const <AgentInboxItem>[];
        }
      });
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
    );
  }

  List<AgentInboxItem> _unreadItems(
    Session session,
    List<Map<String, dynamic>> rows,
    String? profile,
  ) {
    return ngAgentInboxItemsForSession(
      session,
      rows,
      profile: profile,
      locallyReadAt: seen.chats.chats[session.id],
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

  Future<List<Session>> _cronRuns(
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
              .map((row) => Session.fromJson(Map<String, dynamic>.from(row)))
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
    Future<T> Function(S) convert,
  ) async {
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
      for (var i = 0; i < _maxParallel && i < values.length; i++) worker(),
    ]);
    return [for (final value in result) value as T];
  }
}
