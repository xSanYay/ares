import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/services/connection_manager.dart'
    show SessionNotFoundException;
import '../../core/services/ws_client.dart'
    show JsonRpcError, StreamEvent, WsClient;
import 'nextgen_gateway.dart';

enum NgAgentActivityStatus { starting, working, waiting, idle }

typedef NgAgentActivity = ({
  String runtimeId,
  String sessionId,
  String title,
  String? step,
  NgAgentActivityStatus status,
  DateTime since,
  bool observedStart,
  bool approval,
});

/// Reads live session state on a profile's existing authenticated connection.
/// Session-list timestamps only describe recent activity and aren't turn state.
class NgAgentActivityWatch extends ChangeNotifier {
  NgAgentActivityWatch(this.gateway) {
    gateway.addListener(_gatewayChanged);
    _reconnects = gateway.reconnected.listen((_) {
      _unsupported = false;
      unawaited(refresh());
    });
    _events = gateway.events.listen((event) {
      final id = event.sessionId;
      if (id == null) return;
      switch (event.type) {
        case 'message.start':
          _starts[id] = DateTime.now();
          _steps.remove(id);
          _scheduleRefresh();
        case 'status.update':
          final step = event.data['text'];
          if (step is String && step.trim().isNotEmpty) {
            _steps[id] = step.trim();
            if (_rows.containsKey(id) && _visible) notifyListeners();
          }
        case 'message.complete' || 'turn.end':
          _starts.remove(id);
          _steps.remove(id);
          _scheduleRefresh();
      }
    });
  }

  final NextGenGateway gateway;
  late final StreamSubscription<void> _reconnects;
  late final StreamSubscription<StreamEvent> _events;
  final _starts = <String, DateTime>{};
  final _steps = <String, String>{};
  final _profileMembership = <(String, String), bool>{};
  Map<String, NgAgentActivity> _rows = {};
  Timer? _poll;
  Timer? _refreshTimer;
  bool _visible = false;
  bool _reading = false;
  bool _unsupported = false;
  bool _disposed = false;

  List<NgAgentActivity> get items {
    if (!gateway.state.isConnected || !gateway.workspace.isCurrent) return [];
    final requests = <String, bool>{};
    for (final request in gateway.openRequests.values) {
      final runtime = request.sessionId;
      if (runtime == null) continue;
      requests.update(
        runtime,
        (approval) => approval || request.method == 'approval',
        ifAbsent: () => request.method == 'approval',
      );
    }
    final rows = {..._rows};
    for (final request in requests.entries) {
      final runtime = request.key;
      final row = rows[runtime];
      final stored = row?.sessionId ?? gateway.storedIdFor(runtime);
      if (stored == null || stored.isEmpty) continue;
      rows[runtime] = (
        runtimeId: runtime,
        sessionId: stored,
        title: row?.title ?? '',
        step: null,
        status: NgAgentActivityStatus.waiting,
        since: row?.since ?? DateTime.now(),
        observedStart: row?.observedStart ?? false,
        approval: request.value,
      );
    }
    final bySession = <String, NgAgentActivity>{};
    for (final row in rows.values) {
      if (row.status == NgAgentActivityStatus.idle) continue;
      final existing = bySession[row.sessionId];
      if (existing == null ||
          row.approval ||
          (row.status == NgAgentActivityStatus.waiting &&
              existing.status != NgAgentActivityStatus.waiting)) {
        bySession[row.sessionId] = (
          runtimeId: row.runtimeId,
          sessionId: row.sessionId,
          title: row.title,
          step: row.status == NgAgentActivityStatus.working
              ? _steps[row.runtimeId]
              : null,
          status: row.status,
          since: row.since,
          observedStart: row.observedStart,
          approval: row.approval,
        );
      }
    }
    return bySession.values.toList();
  }

  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    _poll?.cancel();
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (!visible) return;
    unawaited(refresh());
    _poll = Timer.periodic(const Duration(seconds: 12), (_) => refresh());
  }

  void _gatewayChanged() {
    if (!gateway.state.isConnected) {
      _rows = {};
      _starts.clear();
      _steps.clear();
      _profileMembership.clear();
    }
    notifyListeners();
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (!_visible || _refreshTimer != null) return;
    _refreshTimer = Timer(const Duration(milliseconds: 650), () {
      _refreshTimer = null;
      unawaited(refresh());
    });
  }

  bool _ownsRead(WsClient? socket) =>
      !_disposed &&
      _visible &&
      gateway.workspace.isCurrent &&
      gateway.state.isConnected &&
      identical(gateway.socket, socket);

  // Older multiplexed gateways can return the same process-wide snapshot for
  // every profile. Verify an unbound row against the profile's history API.
  Future<bool?> _belongsToProfile(NgAgentActivity row) async {
    if (gateway.storedIdFor(row.runtimeId) == row.sessionId) return true;
    final remembered = _profileMembership[(row.runtimeId, row.sessionId)];
    if (remembered != null) return remembered;
    try {
      final session = await gateway.api.getSession(row.sessionId);
      return session['id'] == row.sessionId;
    } on SessionNotFoundException {
      return false;
    } catch (_) {
      return null;
    }
  }

  Future<void> refresh() async {
    if (_disposed ||
        !_visible ||
        _reading ||
        _unsupported ||
        !gateway.workspace.isCurrent ||
        !gateway.state.isConnected) {
      return;
    }
    final socket = gateway.socket;
    _reading = true;
    try {
      final response = await gateway.call(
        'session.active_list',
        const {},
        timeout: const Duration(seconds: 6),
      );
      if (!_ownsRead(socket)) return;
      final sessions = response['sessions'];
      if (sessions is! List) return;
      final now = DateTime.now();
      final rows = <String, NgAgentActivity>{};
      for (final value in sessions.whereType<Map>()) {
        final runtime = value['id'];
        final stored = value['session_key'];
        if (runtime is! String ||
            runtime.isEmpty ||
            stored is! String ||
            stored.isEmpty) {
          continue;
        }
        final status = switch (value['status']) {
          'starting' => NgAgentActivityStatus.starting,
          'working' => NgAgentActivityStatus.working,
          'waiting' => NgAgentActivityStatus.waiting,
          _ => NgAgentActivityStatus.idle,
        };
        if (status == NgAgentActivityStatus.idle) continue;
        final previous = _rows[runtime];
        final started = _starts[runtime];
        rows[runtime] = (
          runtimeId: runtime,
          sessionId: stored,
          title: value['title'] is String
              ? (value['title'] as String).trim()
              : '',
          step: null,
          status: status,
          since: started ?? previous?.since ?? now,
          observedStart: started != null,
          approval: false,
        );
      }
      final membership = await Future.wait(rows.values.map(_belongsToProfile));
      if (!_ownsRead(socket)) return;
      _profileMembership.clear();
      final scoped = <String, NgAgentActivity>{};
      for (final (index, row) in rows.values.indexed) {
        final belongs = membership[index];
        if (belongs != null) {
          _profileMembership[(row.runtimeId, row.sessionId)] = belongs;
        }
        if (belongs == true) scoped[row.runtimeId] = row;
      }
      _rows = scoped;
      _starts.removeWhere((id, _) => !rows.containsKey(id));
      _steps.removeWhere((id, _) => !rows.containsKey(id));
      notifyListeners();
    } on JsonRpcError catch (error) {
      if (error.code == -32601 && identical(gateway.socket, socket)) {
        _unsupported = true;
      }
    } catch (_) {
      // A temporary read failure is not a turn completion.
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    gateway.removeListener(_gatewayChanged);
    _poll?.cancel();
    _refreshTimer?.cancel();
    unawaited(_reconnects.cancel());
    unawaited(_events.cancel());
    super.dispose();
  }
}
