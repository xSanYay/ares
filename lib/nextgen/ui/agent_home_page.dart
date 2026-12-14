import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/session.dart';
import '../../core/widgets/hermes_profile_picker.dart';
import '../data/agent_avatar_store.dart';
import '../data/agent_inbox.dart';
import '../data/nextgen_gateway.dart';
import '../data/seen_chats.dart';
import '../nextgen_l10n.dart';
import '../nextgen_preferences.dart';
import '../theme/nextgen_theme.dart';
import 'agent_digest.dart';
import 'agent_profile_grid.dart';
import 'agent_workspace.dart';
import 'brand.dart';
import 'nextgen_scope.dart';

typedef OpenHermesAgent =
    Future<void> Function(
      HermesProfileChoices choices,
      String? profile,
      String? sessionId,
    );

AgentAvatarStore _avatarsFor(NextGenGateway gateway) => AgentAvatarStore(
  gatewayIdentity: '${gateway.connection.id}:${gateway.url.canonical}',
);

Future<HermesProfileChoices?> _readProfiles(NextGenGateway gateway) async {
  final owner = gateway.workspace;
  final route = owner.route();
  final names = await gateway.api.listProfiles();
  final choices = HermesProfileChoices(
    owner: owner,
    route: route,
    names: Map.unmodifiable({for (final name in names) name: name}),
  );
  return choices.isCurrent ? choices : null;
}

enum _AgentHomePane { profiles, digest, chats }

class NgAgentHomePage extends StatefulWidget {
  const NgAgentHomePage({
    super.key,
    required this.onOpenAgent,
    this.onOpenWorkspaceChat,
    this.onCloseWorkspace,
    this.workspaceOpen = false,
    this.workspaceChat,
    this.onOpenSettings,
  });

  final OpenHermesAgent onOpenAgent;
  final OpenHermesAgent? onOpenWorkspaceChat;
  final VoidCallback? onCloseWorkspace;
  final bool workspaceOpen;
  final Widget? workspaceChat;
  final VoidCallback? onOpenSettings;

  @override
  State<NgAgentHomePage> createState() => _NgAgentHomePageState();
}

class _NgAgentHomePageState extends State<NgAgentHomePage>
    with WidgetsBindingObserver {
  late _AgentHomePane _pane = widget.workspaceOpen
      ? _AgentHomePane.chats
      : _AgentHomePane.digest;
  double _swipeDistance = 0;
  late NextGenGateway _gateway;
  late AgentAvatarStore _avatars;
  late NgSeenStore _seen;
  bool _initialized = false;
  bool _loading = true;
  Object? _profileError;
  Object? _inboxError;
  HermesProfileChoices? _choices;
  List<AgentInboxItem> _messages = const [];
  List<AgentInboxItem> _cronHistory = const [];
  final _sessionsByProfile = <String?, List<Session>>{};
  int _refreshGeneration = 0;
  int _openGeneration = 0;
  Timer? _poll;
  StreamSubscription<void>? _reconnect;
  bool _refreshing = false;
  bool _refreshAfterReconnect = false;

  @override
  void didUpdateWidget(NgAgentHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspaceOpen &&
        !widget.workspaceOpen &&
        _pane == _AgentHomePane.chats) {
      _pane = _AgentHomePane.digest;
      unawaited(_refresh());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final scope = NgScope.of(context);
    _gateway = scope.gateway;
    _seen = NgSeenStore(scope.prefs, scope.connection.id);
    _avatars = _avatarsFor(_gateway);
    WidgetsBinding.instance.addObserver(this);
    _reconnect = _gateway.reconnected.listen((_) {
      if (_refreshing) {
        _refreshAfterReconnect = true;
      } else {
        unawaited(_refresh());
      }
    });
    _startPolling();
    unawaited(_refresh());
  }

  void _startPolling() {
    _poll ??= Timer.periodic(const Duration(seconds: 45), (_) {
      unawaited(_refresh());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startPolling();
      unawaited(_refresh());
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    unawaited(_reconnect?.cancel());
    _avatars.dispose();
    super.dispose();
  }

  bool _canApply(int generation) =>
      mounted &&
      generation == _refreshGeneration &&
      _gateway.workspace.isCurrent;

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    final generation = ++_refreshGeneration;
    setState(() {
      _loading = true;
      _profileError = null;
      _inboxError = null;
    });
    try {
      final choices = await _readProfiles(_gateway);
      if (!_canApply(generation) || choices == null) return;
      setState(() => _choices = choices);
      try {
        final profiles = choices.names.isEmpty
            ? [_gateway.profile]
            : choices.names.keys.toList();
        final snapshot = await NextGenAgentInbox(
          _gateway,
          _seen,
        ).load(profiles: profiles);
        if (!_canApply(generation)) return;
        final dismissed = NextGenAgentInbox(_gateway, _seen).dismissedItems;
        setState(() {
          _sessionsByProfile.addAll(snapshot.sessionsByProfile);
          _messages = snapshot.messages
              .where(
                (message) =>
                    message.isUnread && !dismissed.contains(message.inboxId),
              )
              .toList();
          _cronHistory = snapshot.messages
              .where((message) => message.kind == AgentInboxMessageKind.cron)
              .toList();
          _inboxError = snapshot.errors.isEmpty ? null : snapshot.errors;
        });
      } catch (error) {
        if (_canApply(generation)) setState(() => _inboxError = error);
      }
    } catch (error) {
      if (_canApply(generation)) setState(() => _profileError = error);
    } finally {
      _refreshing = false;
      if (_canApply(generation)) {
        setState(() => _loading = false);
        if (_refreshAfterReconnect) {
          _refreshAfterReconnect = false;
          unawaited(_refresh());
        } else if (_pane == _AgentHomePane.chats &&
            !widget.workspaceOpen &&
            _gateway.profile == null &&
            _profileError == null &&
            _choices?.isCurrent == true) {
          _enterWorkspace();
        }
      }
    }
  }

  void _open(String? profile, {String? sessionId, bool workspace = false}) {
    final owner = _gateway.workspace;
    final choices =
        _choices ??
        HermesProfileChoices(
          owner: owner,
          route: owner.route(),
          names: const {},
        );
    if (!choices.isCurrent) return;
    final open = workspace ? widget.onOpenWorkspaceChat : widget.onOpenAgent;
    if (open != null) unawaited(open(choices, profile, sessionId));
  }

  Future<void> _openMessage(AgentInboxItem item) async {
    final generation = ++_openGeneration;
    if (item.kind != AgentInboxMessageKind.cron) {
      _open(item.profile, sessionId: item.sessionId);
      return;
    }
    if (_choices?.isCurrent != true) return;
    final inbox = NextGenAgentInbox(_gateway, _seen);
    final delivery = await inbox.findDeliveryChat(item);
    if (!mounted ||
        generation != _openGeneration ||
        _choices?.isCurrent != true) {
      return;
    }
    _markDigestItemRead(item);
    final session = delivery ?? (item.hasStoredSession ? item.sessionId : null);
    if (session != null) {
      _open(item.profile, sessionId: session);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => AgentScheduledResult(item: item)),
    );
  }

  void _markDigestItemRead(AgentInboxItem item) {
    setState(
      () => _messages = _messages
          .where((message) => message.inboxId != item.inboxId)
          .toList(),
    );
    unawaited(NextGenAgentInbox(_gateway, _seen).markItemRead(item));
  }

  void _openRecentChat() {
    final choices = _choices;
    if (choices == null || !choices.isCurrent) return;
    final scope = NgScope.of(context);
    final recent = NextGenPreferences.recentAgentChat(
      scope.prefs,
      scope.connection.id,
    );
    if (recent != null &&
        (recent.profile == null || choices.names.containsKey(recent.profile))) {
      _open(recent.profile, sessionId: recent.sessionId);
      return;
    }
    final personal = choices.names.keys
        .where((name) => name.toLowerCase() == 'personal')
        .firstOrNull;
    _open(personal ?? _gateway.profile);
  }

  void _showPane(_AgentHomePane pane) {
    if (_pane == pane) return;
    _openGeneration++;
    final leavingWorkspace = _pane == _AgentHomePane.chats;
    setState(() => _pane = pane);
    if (pane == _AgentHomePane.chats) {
      _enterWorkspace();
    } else if (leavingWorkspace) {
      widget.onCloseWorkspace?.call();
      unawaited(_refresh());
    }
  }

  void _enterWorkspace() {
    final current = _gateway.profile;
    final choices = _choices;
    if (current == null) {
      if (choices == null || !choices.isCurrent) return;
      final scope = NgScope.of(context);
      final recent = NextGenPreferences.recentAgentChat(
        scope.prefs,
        scope.connection.id,
      );
      if (recent != null &&
          recent.profile != null &&
          choices.names.containsKey(recent.profile)) {
        _open(recent.profile, sessionId: recent.sessionId, workspace: true);
        return;
      }
      if (!choices.names.containsKey('default')) {
        _openWorkspaceProfile(choices.names.keys.firstOrNull);
        return;
      }
    }
    _openWorkspaceProfile(current);
  }

  void _openWorkspaceProfile(String? profile) {
    final scope = NgScope.of(context);
    final last = NextGenPreferences.lastSession(
      scope.prefs,
      scope.connection.id,
      profile: profile,
    );
    final sessions =
        _sessionsByProfile[profile] ??
        (profile == null ? _sessionsByProfile['default'] : null);
    final session = sessions == null || sessions.any((s) => s.id == last)
        ? last
        : sessions.firstOrNull?.id;
    _open(profile, sessionId: session, workspace: true);
  }

  void _finishHorizontalSwipe() {
    if (_swipeDistance.abs() < 56) return;
    final next = _pane.index + (_swipeDistance < 0 ? 1 : -1);
    if (next >= 0 && next < _AgentHomePane.values.length) {
      _showPane(_AgentHomePane.values[next]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = NgScope.of(context);
    final c = NgColors.of(context);
    final profiles = _choices?.names.keys.toList() ?? const <String>[];
    final activeProfile =
        _gateway.profile ?? (profiles.contains('default') ? 'default' : null);
    final showingProfiles = _pane == _AgentHomePane.profiles;
    final showingWorkspace = _pane == _AgentHomePane.chats;
    final workspaceHasChat = showingWorkspace && widget.workspaceChat != null;
    return Scaffold(
      backgroundColor: c.background,
      appBar: showingWorkspace
          ? workspaceHasChat
                ? null
                : AppBar(
                    backgroundColor: c.background,
                    leading: BackButton(
                      onPressed: () => _showPane(_AgentHomePane.digest),
                    ),
                  )
          : AppBar(
              backgroundColor: c.background,
              centerTitle: true,
              title: const NgBrandWordmark(size: 21),
              actions: [
                IconButton(
                  tooltip: 'Open recent profile',
                  onPressed: _choices == null ? null : _openRecentChat,
                  icon: const Icon(Icons.history),
                ),
                if (widget.onOpenSettings != null)
                  IconButton(
                    tooltip: ngL.ng_settings,
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                IconButton(
                  tooltip: ngL.refresh,
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
      body: SafeArea(
        top: workspaceHasChat,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _swipeDistance = 0,
          onHorizontalDragUpdate: (details) =>
              _swipeDistance += details.delta.dx,
          onHorizontalDragEnd: (_) => _finishHorizontalSwipe(),
          onVerticalDragStart: showingProfiles
              ? (_) => _swipeDistance = 0
              : null,
          onVerticalDragUpdate: showingProfiles
              ? (details) => _swipeDistance += details.delta.dy
              : null,
          onVerticalDragEnd: showingProfiles
              ? (_) {
                  if (_swipeDistance <= -56) _showPane(_AgentHomePane.digest);
                }
              : null,
          child: Column(
            children: [
              if (!showingWorkspace)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SegmentedButton<_AgentHomePane>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: _AgentHomePane.profiles,
                        label: Text(ngL.ng_profiles),
                      ),
                      const ButtonSegment(
                        value: _AgentHomePane.digest,
                        label: Text('Digest'),
                      ),
                      ButtonSegment(
                        value: _AgentHomePane.chats,
                        label: Text(ngL.ng_chats),
                      ),
                    ],
                    selected: {_pane},
                    onSelectionChanged: (selection) =>
                        _showPane(selection.single),
                  ),
                ),

              Expanded(
                child: IndexedStack(
                  index: _pane.index,
                  sizing: StackFit.expand,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: profiles.isNotEmpty
                          ? AgentProfileGrid(
                              store: _avatars,
                              profiles: profiles,
                              active: activeProfile,
                              unreadProfiles: {
                                for (final message in _messages)
                                  ?message.profile,
                              },
                              onSelect: (profile) => _open(profile),
                            )
                          : _loading
                          ? const Center(child: CircularProgressIndicator())
                          : Center(
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                children: [
                                  TextButton(
                                    onPressed: () =>
                                        _open(scope.connection.gatewayProfile),
                                    child: Text(ngL.ng_brand_open_chat),
                                  ),
                                  if (_profileError != null)
                                    TextButton(
                                      onPressed: _refresh,
                                      child: Text(ngL.ng_retry),
                                    ),
                                ],
                              ),
                            ),
                    ),
                    AgentDigest(
                      key: ValueKey(scope.connection.id),
                      messages: _messages,
                      profiles: profiles,
                      isLoading: _loading,
                      error: _inboxError ?? _profileError,
                      onRefresh: _refresh,
                      onTap: (item) => unawaited(_openMessage(item)),
                      onMarkRead: _markDigestItemRead,
                      avatarBuilder: (_, profile) => AgentProfileAvatar(
                        store: _avatars,
                        profile: profile ?? 'default',
                        size: 40,
                      ),
                    ),
                    AgentWorkspace(
                      profile: activeProfile,
                      profiles: {...profiles, ?_gateway.profile}.toList(),
                      avatars: _avatars,
                      scheduled: _cronHistory
                          .where(
                            (item) =>
                                item.profile == activeProfile ||
                                (item.profile == null &&
                                    activeProfile == 'default'),
                          )
                          .toList(),
                      unread: _messages,
                      chat: showingWorkspace ? widget.workspaceChat : null,
                      onSelectProfile: _openWorkspaceProfile,
                      onReadResult: _markDigestItemRead,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NgAgentChatHeader extends StatefulWidget {
  const NgAgentChatHeader({super.key, required this.onOpenAgent});

  final OpenHermesAgent onOpenAgent;

  @override
  State<NgAgentChatHeader> createState() => _NgAgentChatHeaderState();
}

class _NgAgentChatHeaderState extends State<NgAgentChatHeader> {
  late NextGenGateway _gateway;
  late AgentAvatarStore _avatars;
  bool _initialized = false;
  HermesProfileChoices? _choices;
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _gateway = NgScope.of(context).gateway;
    _avatars = _avatarsFor(_gateway);
    unawaited(_load());
  }

  @override
  void dispose() {
    _avatars.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final choices = await _readProfiles(_gateway);
      if (mounted) setState(() => _choices = choices);
    } catch (_) {
      // A failed roster read leaves the current agent label accessible.
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _gateway.profile;
    final choices = _choices;
    final label = humanizeAgentProfile(profile ?? 'default');
    final avatar = AgentProfileAvatar(
      store: _avatars,
      profile: profile ?? 'default',
      size: 28,
    );
    final trigger = _AgentMenuLabel(label: label, avatar: avatar);
    if (choices == null || choices.names.isEmpty) {
      return InkWell(onTap: _load, child: trigger);
    }
    return PopupMenuButton<String>(
      tooltip: ngL.ng_profiles,
      initialValue: profile ?? 'default',
      onSelected: (name) {
        if (name != (profile ?? 'default') && choices.isCurrent) {
          unawaited(widget.onOpenAgent(choices, name, null));
        }
      },
      itemBuilder: (_) => [
        for (final name in choices.names.keys)
          PopupMenuItem(
            value: name,
            child: Row(
              children: [
                AgentProfileAvatar(store: _avatars, profile: name, size: 28),
                const SizedBox(width: 10),
                Flexible(child: Text(humanizeAgentProfile(name))),
              ],
            ),
          ),
      ],
      child: trigger,
    );
  }
}

class _AgentMenuLabel extends StatelessWidget {
  const _AgentMenuLabel({required this.label, this.avatar});

  final String label;
  final Widget? avatar;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: c.sheet,
        border: Border.all(color: c.stroke),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatar case final image?) ...[image, const SizedBox(width: 6)],
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.arrow_drop_down, size: 16),
        ],
      ),
    );
  }
}
