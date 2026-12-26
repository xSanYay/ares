// Root of the NextGen interface. Picks the gateway in use (or shows the
// connect screen when there is none), keeps its live connection running and
// hosts NextGen's own navigator so every screen sees [NgScope].
import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../core/services/android_share_intent_service.dart';
import '../core/services/connection_mutation_barrier.dart';
import '../core/services/dashboard_api_client.dart';
import '../core/services/model_picker_visibility.dart'
    show ModelPickerInventoryCache;
import '../core/services/offline_chat_store.dart';
import 'ui/widgets.dart' show ngToast;
import '../core/services/android_launch_intent_service.dart';
import '../core/services/client_direct_voice.dart';
import '../core/services/connection_manager.dart';
import '../core/services/gateway_fleet.dart';
import '../core/services/hermes_sign_in.dart';
import '../core/widgets/hermes_profile_picker.dart';
import '../core/workspace/profile_presentation_store.dart';
import 'data/agent_inbox.dart';
import 'data/chat_controller.dart';
import '../core/utils/session_sources.dart';
import 'data/nextgen_gateway.dart';
import 'nextgen_preferences.dart';
import 'theme/nextgen_theme.dart';
import 'ui/connect_screen.dart';
import 'ui/main_page.dart';
import 'ui/nextgen_scope.dart';
import 'nextgen_l10n.dart';

class NextGenHome extends StatefulWidget {
  const NextGenHome({
    super.key,
    required this.connManager,
    this.testGatewayFactory,
    this.shareIntents,
    this.launchIntents,
    this.initialConnectionId,
  });
  final AndroidShareIntentService? shareIntents;
  final AndroidLaunchIntentService? launchIntents;
  final ConnectionManager connManager;
  final String? initialConnectionId;
  @visibleForTesting
  final NextGenGateway Function(SavedConnection)? testGatewayFactory;

  @override
  State<NextGenHome> createState() => _NextGenHomeState();
}

class _NextGenHomeState extends State<NextGenHome> {
  var _navigator = GlobalKey<NavigatorState>();
  List<SavedConnection>? _connections;
  final Map<String, ({SavedConnection baseline, String? profile})>
  _profileOverrides = {};
  NextGenGateway? _gateway;
  NgDigestCache _digestCache = NgDigestCache();
  final _parkedProfiles = <String?, NextGenGateway>{};
  String? _loadError;
  final _digestTurns = <NgChatController, NextGenGateway>{};

  bool _coldStart = true;
  NgAgentEntry? _agentEntry;

  NgMainPage _mainPage() {
    final cold = _coldStart;
    _coldStart = false;
    final entry = _agentEntry;
    _agentEntry = null;
    return NgMainPage(
      coldStart: cold,
      agentHomepage: true,
      agentEntry: entry,
      shareIntents: widget.shareIntents,
      launchIntents: widget.launchIntents,
    );
  }

  ConnectionManager get _manager => widget.connManager;

  @override
  void initState() {
    super.initState();
    widget.shareIntents?.pendingAssistant.addListener(_onAssistant);
    widget.launchIntents?.pendingWidgetTarget.addListener(_onWidgetTarget);
    nextGenOpenRequest.addListener(_onOpenRequest);
    nextGenConnectionRequest.addListener(_onConnectionRequest);
    unawaited(_reload(select: widget.initialConnectionId));
  }

  void _onWidgetTarget() {
    final pending = widget.launchIntents?.pendingWidgetTarget;
    final target = pending?.value;
    final connections = _connections;
    if (target == null || connections == null || !mounted) return;
    pending!.value = null;
    final saved = connections
        .where((row) => row.id == target.connection)
        .firstOrNull;
    if (saved == null ||
        !saved.singleLogin ||
        ConnectionMutationBarrier.isPending(saved.id))
      return;
    final connection = saved.copyWith(
      gatewayProfile: target.profile,
      clearGatewayProfile: target.profile == null,
    );
    if (connection.gatewayProfile == saved.gatewayProfile) {
      _profileOverrides.remove(saved.id);
    } else {
      _profileOverrides[saved.id] = (baseline: saved, profile: target.profile);
    }
    final current = _gateway;
    if (current != null &&
        _sameAccess(current.connection, connection) &&
        current.connection.id == connection.id &&
        _navigator.currentState != null) {
      _navigator.currentState!.popUntil((route) => route.isFirst);
      nextGenWidgetChat.value = (
        connectionId: connection.id,
        profile: target.profile,
        sessionId: target.session,
      );
      return;
    }
    _agentEntry = (
      sessionId: target.session,
      workspace: true,
      fresh: false,
      startedFreshFromDigest: false,
      initialText: null,
    );
    _use(
      connection,
      force:
          current != null &&
          current.connection.id == connection.id &&
          _sameAccess(current.connection, connection),
      retainProfile: true,
    );
  }

  int _assistantGeneration = 0;

  void _onAssistant() {
    final service = widget.shareIntents;
    final draft = service?.pendingAssistant.value;
    if (service == null || draft == null || _connections == null) return;
    service.pendingAssistant.value = null;
    unawaited(_routeAssistant(service, draft, ++_assistantGeneration));
  }

  Future<void> _routeAssistant(
    AndroidShareIntentService service,
    AndroidSharePayload draft,
    int generation,
  ) async {
    final current = _gateway;
    void unavailable() {
      if (mounted && generation == _assistantGeneration) {
        ngToast(
          context,
          'Personal is unavailable. Check your gateway and try again.',
        );
      }
    }

    if (current == null ||
        !current.connection.singleLogin ||
        !current.workspace.isCurrent) {
      unavailable();
      return;
    }
    final id = current.connection.id;
    final account = ConnectionMutationBarrier.capture(id);
    bool valid() =>
        mounted &&
        generation == _assistantGeneration &&
        ConnectionMutationBarrier.isCurrent(id, account);
    if (current.profile != 'personal') {
      final route = current.workspace.route();
      try {
        final names = await DashboardApiClient.profilesFromDashboard(
          current.dashboard,
        ).timeout(const Duration(seconds: 8));
        if (!valid() || !identical(current, _gateway)) return;
        if (!names.contains('personal') || !current.workspace.isCurrent) {
          unavailable();
          return;
        }
        await _switchHermesProfile(
          HermesProfileChoices(
            owner: current.workspace,
            route: route,
            names: const {'personal': 'personal'},
          ),
          'personal',
          openAgent: true,
          fresh: true,
        );
      } catch (_) {
        unavailable();
        return;
      }
    } else {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
    // The old profile can still have a mounted listener until the next frame.
    final target = _gateway;
    await WidgetsBinding.instance.endOfFrame;
    if (!valid() || !identical(target, _gateway)) return;
    if (target == null ||
        target.connection.id != id ||
        target.profile != 'personal' ||
        !target.workspace.isCurrent ||
        !_sameAccessExceptProfile(current.connection, target.connection)) {
      unavailable();
      return;
    }
    service.pendingShare.value = draft;
  }

  /// Switches to the connection something owned by it is waiting for.
  void _onConnectionRequest() {
    final id = nextGenConnectionRequest.value;
    final connections = _connections;
    if (id == null || connections == null) return;
    nextGenConnectionRequest.value = null;
    if (_gateway?.connection.id == id) {
      _navigator.currentState?.popUntil((r) => r.isFirst);
      return;
    }
    unawaited(_switchTo(id));
  }

  String? _pendingConnection(List<SavedConnection> list) {
    final request = nextGenOpenRequest.value;
    if (request == null) return null;
    final saved = list.where((c) => c.id == request.connectionId).firstOrNull;
    final scope = pendingWindowsToastTarget;
    if (saved == null ||
        (scope != null &&
            (!scope.matches(saved) ||
                !scope.matches(
                  _manager
                      .getConnections()
                      .where((c) => c.id == saved.id)
                      .firstOrNull,
                )))) {
      pendingWindowsToastTarget = null;
      nextGenOpenRequest.value = null;
      return null;
    }
    return saved.id;
  }

  /// A notification named a chat: switch to its connection first; the main
  /// page opens the chat once that connection is showing.
  void _onOpenRequest() {
    final request = nextGenOpenRequest.value;
    final connections = _connections;
    if (request == null || connections == null) return;
    if (_pendingConnection(connections) == null) return;
    if (_gateway?.connection.id != request.connectionId) {
      unawaited(_switchTo(request.connectionId));
    } else {
      _navigator.currentState?.popUntil((r) => r.isFirst);
    }
  }

  @override
  void dispose() {
    widget.shareIntents?.pendingAssistant.removeListener(_onAssistant);
    widget.launchIntents?.pendingWidgetTarget.removeListener(_onWidgetTarget);
    nextGenOpenRequest.removeListener(_onOpenRequest);
    nextGenConnectionRequest.removeListener(_onConnectionRequest);
    _gateway?.dispose();
    _disposeParkedProfiles();
    super.dispose();
  }

  void _disposeParkedProfiles() {
    for (final turn in _digestTurns.keys) {
      turn.dispose();
    }
    _digestTurns.clear();
    for (final gateway in _parkedProfiles.values) {
      gateway.dispose();
    }
    _parkedProfiles.clear();
  }

  Future<void> _reload({String? select, bool force = false}) async {
    try {
      final list = List<SavedConnection>.of(
        await _manager.loadConnectionsWithSecrets(),
      );
      if (!mounted) return;
      for (final connection in list) {
        await NextGenPreferences.migrateLegacyLastSession(
          _manager.prefs,
          connection.id,
          profile: connection.gatewayProfile,
        );
      }
      if (!mounted) return;
      // A notification or explicit reconnect is an authority choice. Resolve
      // it from the freshly loaded saved row without a runtime profile overlay.
      final pending = _pendingConnection(list);
      final explicit = select ?? pending;
      for (final entry in _profileOverrides.entries.toList()) {
        final saved = list.where((c) => c.id == entry.key).firstOrNull;
        if (saved == null || !_matchesProfileOverride(saved, entry.value)) {
          _profileOverrides.remove(entry.key);
        }
      }
      if (force && explicit == null) _profileOverrides.clear();
      if (explicit != null) _profileOverrides.remove(explicit);
      // A chat-navigation profile switch is runtime-only. Keep it through
      // routine implicit reloads while the saved gateway's access configuration still
      // matches, without rewriting its secure credentials or URL.
      final primary = GatewayFleet.primaryId(_manager, list);
      final wanted =
          explicit ??
          _gateway?.connection.id ??
          primary ??
          NextGenPreferences.currentConnectionId(_manager.prefs);
      var pick =
          list.where((c) => c.id == wanted).firstOrNull ??
          list.where((c) => c.singleLogin).firstOrNull ??
          list.firstOrNull;
      if (explicit == null && !force && pick != null) {
        final override = _profileOverrides[pick.id];
        if (override != null && _matchesProfileOverride(pick, override)) {
          pick = pick.copyWith(
            gatewayProfile: override.profile,
            clearGatewayProfile: override.profile == null,
          );
        } else if (override != null) {
          _profileOverrides.remove(pick.id);
        }
      }
      // Launching on the primary is routing, not a last-used choice. Keep that
      // true across later reloads of the same automatically chosen gateway.
      final automatic =
          explicit == null &&
          pick != null &&
          pick.id == primary &&
          (_gateway == null || _startedOnPrimary);
      setState(() {
        _connections = list;
        _loadError = null;
      });
      _use(pick, force: force, remember: !automatic);
      if (widget.shareIntents?.pendingAssistant.value != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onAssistant();
        });
      }
      _onWidgetTarget();
      // A connection request that arrived before the list loaded.
      if (nextGenConnectionRequest.value != null) _onConnectionRequest();
    } catch (e) {
      if (mounted) setState(() => _loadError = '$e');
    }
  }

  bool _startedOnPrimary = false;

  void _use(
    SavedConnection? connection, {
    bool force = false,
    bool remember = true,
    bool retainProfile = false,
  }) {
    final current = _gateway;
    if (connection == null) {
      current?.dispose();
      _disposeParkedProfiles();
      _startedOnPrimary = false;
      _digestCache = NgDigestCache();
      setState(() => _gateway = null);
      unawaited(
        NextGenPreferences.setCurrentConnectionId(_manager.prefs, null),
      );
      return;
    }
    _startedOnPrimary = !remember;
    if (remember) {
      unawaited(
        NextGenPreferences.setCurrentConnectionId(
          _manager.prefs,
          connection.id,
        ),
      );
    }
    if (!force &&
        current != null &&
        current.connection.id == connection.id &&
        _sameAccess(current.connection, connection)) {
      return;
    }
    final parkCurrent =
        retainProfile &&
        !force &&
        current != null &&
        current.connection.id == connection.id &&
        _sameAccessExceptProfile(current.connection, connection);
    NextGenGateway? reused;
    if (parkCurrent) {
      reused = _parkedProfiles.remove(connection.gatewayProfile);
      current.setProfileVisible(false);
      _parkedProfiles[current.profile] = current;
    } else {
      _disposeParkedProfiles();
      _digestCache = NgDigestCache();
    }
    final next =
        reused ??
        ((widget.testGatewayFactory?.call(connection) ??
              NextGenGateway(connection))
          ..start());
    next.setProfileVisible(true);
    setState(() {
      _gateway = next;
      // A different gateway starts from a fresh navigator and chat.
      _navigator = GlobalKey<NavigatorState>();
    });
    if (!parkCurrent) current?.dispose();
  }

  static bool _sameAccess(SavedConnection a, SavedConnection b) =>
      a.host == b.host &&
      a.port == b.port &&
      a.useHttps == b.useHttps &&
      a.gatewayPrefix == b.gatewayPrefix &&
      a.dashboardPrefix == b.dashboardPrefix &&
      a.dashboardPortOverride == b.dashboardPortOverride &&
      a.dashboardProxied == b.dashboardProxied &&
      a.singleLogin == b.singleLogin &&
      a.apiKey == b.apiKey &&
      a.clientCertificate == b.clientCertificate &&
      a.desktopGatewayUrl == b.desktopGatewayUrl &&
      a.dashboardUsername == b.dashboardUsername &&
      a.dashboardPassword == b.dashboardPassword &&
      a.deploymentToken == b.deploymentToken &&
      mapEquals(a.customHeaders, b.customHeaders) &&
      a.gatewayProfile == b.gatewayProfile &&
      a.signInMethod == b.signInMethod;

  static bool _sameAccessExceptProfile(SavedConnection a, SavedConnection b) =>
      _sameAccess(
        a.copyWith(clearGatewayProfile: true),
        b.copyWith(clearGatewayProfile: true),
      );

  static bool _matchesProfileOverride(
    SavedConnection saved,
    ({SavedConnection baseline, String? profile}) override,
  ) =>
      saved.gatewayProfile == override.baseline.gatewayProfile &&
      _sameAccessExceptProfile(saved, override.baseline);

  Future<void> _switchTo(String id) async {
    var target = _connections?.where((c) => c.id == id).firstOrNull;
    if (target == null) return;
    final override = _profileOverrides[id];
    if (override != null) {
      if (_matchesProfileOverride(target, override)) {
        target = target.copyWith(
          gatewayProfile: override.profile,
          clearGatewayProfile: override.profile == null,
        );
      } else {
        _profileOverrides.remove(id);
      }
    }
    _navigator.currentState?.popUntil((r) => r.isFirst);
    _use(target);
  }

  Future<String?> _sendFromDigest(String profile, String text) async {
    final current = _gateway;
    if (current == null || !current.workspace.isCurrent) return null;
    final gateway = current.profile == profile
        ? current
        : _parkedGateway(current, profile);
    final sessions = await gateway.api.getSessionsPage(limit: 30, offset: 0);
    if (!mounted ||
        !gateway.workspace.isCurrent ||
        !identical(_gateway, current)) {
      return null;
    }
    final chats = sessions.sessions.where(
      (session) =>
          !session.archived &&
          !session.isLocalDraft &&
          session.source != 'cron_output' &&
          !isCronSession(session) &&
          !isInternalListingSession(session),
    );
    final last = NextGenPreferences.lastSession(
      _manager.prefs,
      current.connection.id,
      profile: profile,
    );
    final destination =
        chats.where((session) => session.id == last).firstOrNull ??
        chats.firstOrNull;
    var submitting = false;
    NgChatController createTurn(String? sessionId) {
      late final NgChatController turn;
      void release() {
        if (_digestTurns.remove(turn) != null) turn.dispose();
      }

      turn = NgChatController(
        gateway,
        sessionId: sessionId,
        onTurnFinished: () {
          if (!submitting) return;
          final id = turn.storedId;
          if (id != null && !turn.lastTurnFailed && !turn.lastTurnInterrupted) {
            unawaited(_markDigestReplyUnread(gateway, id));
          }
          scheduleMicrotask(release);
        },
      );
      // Prepare and submit separately so a replay of an earlier turn cannot
      // complete this Digest send.
      _digestTurns[turn] = gateway;
      return turn;
    }

    final busy = _digestTurns.entries.any(
      (entry) =>
          identical(entry.value, gateway) &&
          entry.key.storedId == destination?.id,
    );
    var turn = createTurn(busy ? null : destination?.id);
    void release() {
      if (_digestTurns.remove(turn) != null) turn.dispose();
    }

    try {
      if (turn.storedId != null) {
        await turn.open();
        if (!_digestTurns.containsKey(turn)) return null;
        if (turn.running) {
          release();
          turn = createTurn(null);
        }
      }
      submitting = true;
      final sent = await turn.send(text);
      if (!sent) release();
      final id = turn.storedId;
      if (sent && id != null) {
        await NextGenPreferences.setLastSession(
          _manager.prefs,
          current.connection.id,
          id,
          profile: profile,
        );
      }
      return sent ? id : null;
    } catch (_) {
      release();
      rethrow;
    }
  }

  NextGenGateway _parkedGateway(NextGenGateway current, String profile) =>
      _parkedProfiles.putIfAbsent(profile, () {
        final connection = current.connection.copyWith(gatewayProfile: profile);
        return (widget.testGatewayFactory?.call(connection) ??
              NextGenGateway(connection))
          ..setProfileVisible(false);
      });

  Future<List<NextGenGateway>> _activityProfiles(NextGenGateway current) async {
    if (!current.connection.singleLogin || !identical(_gateway, current)) {
      return const [];
    }
    final profiles = await current.api.listProfiles();
    if (!mounted ||
        !identical(_gateway, current) ||
        !current.workspace.isCurrent) {
      return const [];
    }
    return [
      for (final profile in profiles.toSet())
        if (profile != (current.profile ?? 'default'))
          (_parkedProfiles[profile == 'default' ? null : profile] ??
                _parkedGateway(current, profile))
            ..start(),
    ];
  }

  Future<void> _markDigestReplyUnread(NextGenGateway gateway, String id) async {
    if (!gateway.workspace.isCurrent) return;
    try {
      await gateway.api.setSessionUnread(id, unread: true);
    } catch (_) {
      // The server may already have recorded the unread reply.
    }
  }

  Future<void> _switchHermesProfile(
    HermesProfileChoices choices,
    String? profile, {
    String? sessionId,
    bool openAgent = false,
    bool workspace = false,
    bool fresh = false,
    bool startedFreshFromDigest = false,
    String? initialText,
  }) async {
    final current = _gateway;
    if (current == null ||
        !current.connection.singleLogin ||
        !choices.isCurrent ||
        (profile != null && !choices.names.containsKey(profile)) ||
        (!openAgent && profile == current.connection.gatewayProfile)) {
      return;
    }
    final route = current.workspace.route();
    if (!identical(choices.route.issuer, route.issuer) ||
        choices.route.connectionId != route.connectionId ||
        choices.route.profile != route.profile) {
      return;
    }

    final connection = current.connection.copyWith(
      gatewayProfile: profile,
      clearGatewayProfile: profile == null,
    );
    final saved = _connections
        ?.where((row) => row.id == current.connection.id)
        .firstOrNull;
    final previous = _profileOverrides[current.connection.id];
    final baseline =
        previous != null &&
            saved != null &&
            _matchesProfileOverride(saved, previous)
        ? previous.baseline
        : saved ?? current.connection;
    if (profile == baseline.gatewayProfile) {
      _profileOverrides.remove(connection.id);
    } else {
      _profileOverrides[connection.id] = (baseline: baseline, profile: profile);
    }
    if (openAgent) {
      _agentEntry = (
        sessionId: sessionId,
        workspace: workspace,
        fresh: fresh,
        startedFreshFromDigest: startedFreshFromDigest,
        initialText: initialText,
      );
    }
    _navigator.currentState?.popUntil((r) => r.isFirst);
    _use(
      connection,
      force: openAgent && profile == current.connection.gatewayProfile,
      retainProfile: true,
    );
  }

  Future<void> _switchOverviewGateway(String id) async {
    if (_gateway?.connection.id == id) return;
    if (_connections?.any((connection) => connection.id == id) != true) return;
    _coldStart = true;
    await _switchTo(id);
  }

  Future<void> _connectFlow({SavedConnection? existing}) async {
    final nav = _navigator.currentState;
    if (nav == null) return;
    await nav.push(
      MaterialPageRoute<void>(
        builder: (context) => NgConnectScreen(
          connManager: _manager,
          existing: existing,
          firstRun: false,
          onCancel: () => Navigator.of(context).pop(),
          onConnected: (saved) async {
            Navigator.of(context).popUntil((r) => r.isFirst);
            // An account on this URL may have changed during the new sign-in.
            await OfflineChatStore.forget(saved.id);
            await ModelPickerInventoryCache.forget(_manager.prefs, saved.id);
            await _reload(select: saved.id, force: true);
          },
        ),
      ),
    );
  }

  Future<void> _signOut(SavedConnection connection) async {
    // Client-direct voice keys held in memory go first: nothing fetched for
    // this account may outlive the sign-out.
    VoiceClientRuntime.closeAll();
    final gateway = _gateway;
    if (gateway != null && gateway.connection.id == connection.id) {
      try {
        final headers = await gateway.dashboard.authHeaders();
        await HermesSignIn().signOut(
          gateway.url,
          authHeaders: headers,
          certificate: connection.clientCertificate,
          customHeaders: connection.customHeaders,
        );
      } catch (_) {
        // Forgetting locally still signs this phone out.
      }
    }
    await _manager.deleteConnection(connection.id);
    await NgDigestCache.forget(connection);
    _navigator.currentState?.popUntil((r) => r.isFirst);
    await _reload(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final connections = _connections;
    if (_loadError != null) {
      return Scaffold(
        backgroundColor: c.background,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              ngL.ng_couldn_t_read_your_saved_gateways(_loadError ?? ''),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    if (connections == null) {
      return Scaffold(
        backgroundColor: c.background,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final gateway = _gateway;
    if (gateway == null) {
      return NgConnectScreen(
        connManager: _manager,
        firstRun: true,
        onConnected: (saved) => _reload(select: saved.id),
        onUseClassic: () =>
            NextGenPreferences.setEnabled(_manager.prefs, false),
      );
    }
    return NgScope(
      connManager: _manager,
      gateway: gateway,
      digestCache: _digestCache,
      connections: connections,
      switchTo: _switchTo,
      switchProfile: _switchHermesProfile,
      sendFromDigest: _sendFromDigest,
      activityProfiles: _activityProfiles,
      openAgent:
          (
            choices,
            profile,
            sessionId, {
            required workspace,
            required fresh,
            startedFreshFromDigest = false,
            initialText,
          }) => _switchHermesProfile(
            choices,
            profile,
            sessionId: sessionId,
            openAgent: true,
            workspace: workspace,
            fresh: fresh,
            startedFreshFromDigest: startedFreshFromDigest,
            initialText: initialText,
          ),
      switchOverviewGateway: _switchOverviewGateway,
      addGateway: () => _connectFlow(),
      signOut: _signOut,
      reload: _reload,
      signInAgain: () => _connectFlow(existing: gateway.connection),
      child: ProfileTheme(
        connection: gateway.connection,
        nextGen: true,
        child: NavigatorPopHandler(
          onPopWithResult: (_) => _navigator.currentState?.maybePop(),
          child: Navigator(
            key: _navigator,
            onGenerateInitialRoutes: (_, _) {
              final page = _mainPage();
              return [MaterialPageRoute<void>(builder: (_) => page)];
            },
          ),
        ),
      ),
    );
  }
}
