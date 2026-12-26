import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/session.dart';
import '../../core/widgets/hermes_profile_picker.dart';
import '../data/agent_avatar_store.dart';
import '../data/agent_inbox.dart';
import '../data/home_widget.dart';
import '../data/chat_controller.dart';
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
import 'panel_swipe.dart';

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

enum _AgentHomePane { digest, chats }

class NgAgentHomePage extends StatefulWidget {
  const NgAgentHomePage({
    super.key,
    this.onOpenWorkspaceChat,
    this.onOpenChats,
    this.onStartFreshChat,
    this.onNewWorkspaceChat,
    this.onCloseWorkspace,
    this.workspaceOpen = false,
    this.workspaceChat,
    this.onOpenSettings,
    this.onOpenMore,
  });

  final OpenHermesAgent? onOpenWorkspaceChat;
  final VoidCallback? onOpenChats;
  final void Function(HermesProfileChoices?, String?)? onStartFreshChat;
  final OpenHermesAgent? onNewWorkspaceChat;
  final VoidCallback? onCloseWorkspace;
  final bool workspaceOpen;
  final Widget? workspaceChat;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenMore;

  @override
  State<NgAgentHomePage> createState() => _NgAgentHomePageState();
}

class _NgAgentHomePageState extends State<NgAgentHomePage>
    with WidgetsBindingObserver {
  late _AgentHomePane _pane = widget.workspaceOpen
      ? _AgentHomePane.chats
      : _AgentHomePane.digest;
  final _workspaceScaffold = GlobalKey<ScaffoldState>();
  late NextGenGateway _gateway;
  late AgentAvatarStore _avatars;
  late NgSeenStore _seen;
  late NgDigestCache _digestCache;
  bool _hasSnapshot = false;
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
  bool _openingDigest = false;
  final _draft = TextEditingController();
  bool _sending = false;
  String? _filter;
  Timer? _poll;
  StreamSubscription<void>? _reconnect;
  bool _refreshing = false;
  bool _refreshAfterReconnect = false;

  @override
  void didUpdateWidget(NgAgentHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.workspaceOpen && widget.workspaceOpen) {
      _pane = _AgentHomePane.chats;
    } else if (oldWidget.workspaceOpen &&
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
    _digestCache = scope.digestCache ?? NgDigestCache();
    final cached = _digestCache.entry;
    if (cached != null) {
      _applyCached(cached);
    } else {
      unawaited(_restoreDigest());
    }
    WidgetsBinding.instance.addObserver(this);
    _reconnect = _gateway.reconnected.listen((_) {
      if (_refreshing) {
        _refreshAfterReconnect = true;
      } else {
        unawaited(_refresh(force: true));
      }
    });
    _startPolling();
    unawaited(_refresh());
  }

  Future<void> _restoreDigest() async {
    final cached = await _digestCache.restore(_gateway.connection);
    if (!mounted ||
        !_gateway.workspace.isCurrent ||
        _hasSnapshot ||
        cached == null) {
      return;
    }
    setState(() => _applyCached(cached));
  }

  void _applyCached(NgDigestEntry cached) {
    if (cached.names.isEmpty &&
        !cached.snapshot.profiles.contains(_gateway.profile)) {
      return;
    }
    final owner = _gateway.workspace;
    _choices ??= HermesProfileChoices(
      owner: owner,
      route: owner.route(),
      names: cached.names,
    );
    _applySnapshot(cached.snapshot, fromCache: true);
    _loading = false;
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
    _draft.dispose();
    super.dispose();
  }

  bool _canApply(int generation) =>
      mounted &&
      generation == _refreshGeneration &&
      _gateway.workspace.isCurrent;

  void _applySnapshot(NgAgentInboxSnapshot snapshot, {bool fromCache = false}) {
    _sessionsByProfile.addAll(snapshot.sessionsByProfile);
    _messages = NextGenAgentInbox(
      _gateway,
      _seen,
    ).unreadItems(snapshot.messages, recheckLocalReads: fromCache).toList();
    _cronHistory = snapshot.messages
        .where((item) => item.kind == AgentInboxMessageKind.cron)
        .toList();
    _hasSnapshot = true;
    final manager = NgScope.of(context).connManager;
    unawaited(AresHomeWidget.showUpdates(manager, _gateway, _messages));
  }

  Future<void> _refresh({bool force = false}) async {
    if (_refreshing) return;
    final cached = _digestCache.entry;
    if (!force &&
        _hasSnapshot &&
        _pane != _AgentHomePane.chats &&
        cached != null &&
        cached.snapshot.errors.isEmpty &&
        DateTime.now().difference(cached.loadedAt) <
            const Duration(seconds: 15)) {
      return;
    }
    _refreshing = true;
    final generation = ++_refreshGeneration;
    setState(() {
      _loading = !_hasSnapshot;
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
        setState(() {
          if (snapshot.errors.isEmpty || snapshot.messages.isNotEmpty) {
            _applySnapshot(snapshot);
          }
          if (snapshot.errors.isEmpty ||
              (_digestCache.entry == null &&
                  (snapshot.messages.isNotEmpty ||
                      snapshot.sessionsByProfile.isNotEmpty))) {
            final entry = (
              names: choices.names,
              snapshot: snapshot,
              loadedAt: DateTime.now(),
            );
            _digestCache.entry = entry;
            if (snapshot.errors.isEmpty) {
              unawaited(_digestCache.save(_gateway.connection, entry));
            }
          }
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
          unawaited(_refresh(force: true));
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

  void _open(String? profile, {String? sessionId}) {
    final owner = _gateway.workspace;
    final choices =
        _choices ??
        HermesProfileChoices(
          owner: owner,
          route: owner.route(),
          names: const {},
        );
    if (!choices.isCurrent) return;
    final open = widget.onOpenWorkspaceChat;
    if (open != null) unawaited(open(choices, profile, sessionId));
  }

  Future<bool> _openNew(String? profile, String? draft) async {
    final choices = _choices;
    final open = widget.onNewWorkspaceChat;
    if (choices?.isCurrent != true || open == null) return false;
    _openGeneration++;
    setState(() => _pane = _AgentHomePane.chats);
    await open(choices!, profile, draft);
    return true;
  }

  void _openWorkspaceSession(String? profile, String session) {
    setState(() => _pane = _AgentHomePane.chats);
    _open(profile, sessionId: session);
  }

  Future<void> _openDigestCard(List<AgentInboxItem> items) async {
    if (items.isEmpty || _openingDigest || _choices?.isCurrent != true) return;
    final generation = ++_openGeneration;
    bool current() =>
        mounted && generation == _openGeneration && _choices?.isCurrent == true;
    setState(() => _openingDigest = true);
    try {
      final inbox = NextGenAgentInbox(_gateway, _seen);
      final destinations = <String, DigestDestination>{};
      final unlinked = <AgentInboxItem>[];
      // Bound concurrent searches even when a profile has many scheduled runs.
      for (var index = 0; index < items.length; index += 4) {
        final batch = items.skip(index).take(4);
        final deliveries = await Future.wait(
          batch.map((item) async {
            if (item.deliveryChatId != null ||
                item.personalFollowup ||
                item.kind != AgentInboxMessageKind.cron) {
              return <Session>[];
            }
            return inbox.findDeliveryChats(item);
          }),
        );
        if (!current()) return;
        for (final (offset, item) in batch.indexed) {
          final matches = deliveries[offset];
          final sessions =
              _sessionsByProfile[item.profile] ??
              _sessionsByProfile[item.profile ?? 'default'];
          if (item.personalFollowup && item.deliveryChatId == null) {
            unlinked.add(item);
            continue;
          }
          final chatId = item.deliveryChatId;
          final targets = chatId != null
              ? [
                  (
                    id: chatId,
                    title:
                        sessions
                            ?.where((s) => s.id == chatId)
                            .firstOrNull
                            ?.title ??
                        'Personal',
                  ),
                ]
              : matches.isNotEmpty
              ? matches.map((match) => (id: match.id, title: match.title))
              : item.hasStoredSession
              ? [
                  (
                    id: item.sessionId,
                    title:
                        sessions
                            ?.where((session) => session.id == item.sessionId)
                            .firstOrNull
                            ?.title ??
                        item.title,
                  ),
                ]
              : <({String id, String title})>[];
          if (targets.isEmpty) unlinked.add(item);
          for (final target in targets) {
            destinations.update(
              target.id,
              (destination) => (
                id: target.id,
                title: destination.title,
                items: [...destination.items, item],
              ),
              ifAbsent: () => (
                id: target.id,
                title: target.title.trim().isEmpty ? item.title : target.title,
                items: [item],
              ),
            );
          }
        }
      }
      final options = [
        ...destinations.values,
        if (unlinked.isNotEmpty) (id: null, title: 'New chat', items: unlinked),
      ];
      if (!mounted || options.isEmpty) return;
      setState(() => _openingDigest = false);
      final selected = options.length == 1
          ? options.single
          : await showDigestChatPicker(context, options);
      if (selected == null || !current()) return;
      final profile =
          selected.items.first.profile ??
          _choices!.names.keys.where((name) => name == 'default').firstOrNull;
      if (selected.id case final id?) {
        _markDigestItemsRead(selected.items);
        _openWorkspaceSession(profile, id);
      } else {
        final draft = selected.items
            .map((item) => '### ${item.title}\n\n${item.body ?? item.preview}')
            .join('\n\n');
        await _openNew(profile, draft);
      }
    } finally {
      if (mounted) setState(() => _openingDigest = false);
    }
  }

  void _markDigestItemRead(AgentInboxItem item) => _markDigestItemsRead([item]);

  void _markDigestItemsRead(List<AgentInboxItem> items) {
    final ids = items.map((item) => item.inboxId).toSet();
    setState(() {
      _messages = _messages
          .where((item) => !ids.contains(item.inboxId))
          .toList();
    });
    final manager = NgScope.of(context).connManager;
    unawaited(AresHomeWidget.showUpdates(manager, _gateway, _messages));
    unawaited(NextGenAgentInbox(_gateway, _seen).markItemsRead(items));
  }

  Future<void> _sendComposer() async {
    final original = _draft.text;
    final text = original.trim();
    final scope = NgScope.of(context);
    final send = scope.sendFromDigest;
    if (_sending || text.isEmpty || send == null || _choices?.isCurrent != true)
      return;
    final profile = NextGenPreferences.askHermesProfile(
      scope.prefs,
      scope.connection.id,
    );
    final snack = ScaffoldMessenger.of(context);
    void announce(String message) {
      snack.hideCurrentSnackBar();
      snack.showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 76),
        ),
      );
    }

    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    try {
      final session = await send(profile, text);
      if (!mounted) return;
      if (session == null) {
        announce(
          'Send could not be confirmed. Check the chat before retrying.',
        );
        return;
      }
      if (_draft.text == original) _draft.clear();
      snack.hideCurrentSnackBar();
      _openWorkspaceSession(profile, session);
    } on StateError catch (error) {
      if (mounted) announce(error.message);
    } catch (_) {
      if (mounted)
        announce('Could not send to this profile. Check your connection.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _swipeIntoChat() {
    final choices = _choices;
    final profile =
        _gateway.profile ??
        _recentWorkspaceChat(choices)?.profile ??
        (choices != null && !choices.names.containsKey('default')
            ? choices.names.keys.firstOrNull
            : null);
    final start = widget.onStartFreshChat;
    if (start == null) {
      unawaited(_openNew(profile, null));
      return;
    }
    _openGeneration++;
    setState(() => _pane = _AgentHomePane.chats);
    start(choices, profile);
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

  ({String? profile, String sessionId})? _recentWorkspaceChat(
    HermesProfileChoices? choices,
  ) {
    if (choices?.isCurrent != true) return null;
    final scope = NgScope.of(context);
    final recent = NextGenPreferences.recentAgentChat(
      scope.prefs,
      scope.connection.id,
    );
    return recent != null &&
            recent.profile != null &&
            choices!.names.containsKey(recent.profile)
        ? recent
        : null;
  }

  void _enterWorkspace() {
    final current = _gateway.profile;
    final choices = _choices;
    if (current == null) {
      if (choices == null || !choices.isCurrent) return;
      final recent = _recentWorkspaceChat(choices);
      if (recent != null) {
        _open(recent.profile, sessionId: recent.sessionId);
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
    _open(profile, sessionId: session);
  }

  Widget _triage(BuildContext context) => ListenableBuilder(
    listenable: _gateway,
    builder: (context, _) => StreamBuilder<NgServerRequest>(
      stream: _gateway.serverRequests,
      builder: (context, _) => StreamBuilder<String>(
        stream: _gateway.withdrawnRequests,
        builder: (context, _) => DigestTriage(
          requests: [
            for (final request in _gateway.openRequests.values)
              if (NgInputRequest.parse(request) case final input?
                  when input.kind == NgRequestKind.approval ||
                      input.kind == NgRequestKind.clarify)
                input,
          ],
          onApprove: (input, choice) {
            final request = input.request;
            if (!_gateway.workspace.isCurrent ||
                !identical(_gateway.openRequests[request.id], request) ||
                !input.choices.contains(choice))
              return;
            if (request.raw.respond({'choice': choice})) {
              _gateway.forgetRequest(request.id);
            }
          },
          onReview: (input) {
            final runtime = input.request.sessionId;
            if (runtime == null) return;
            _openWorkspaceSession(
              _gateway.profile,
              _gateway.storedIdFor(runtime) ?? runtime,
            );
          },
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scope = NgScope.of(context);
    final c = NgColors.of(context);
    final profiles = _choices?.names.keys.toList() ?? const <String>[];
    final activeProfile =
        _gateway.profile ?? (profiles.contains('default') ? 'default' : null);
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
              centerTitle: false,
              title: const NgBrandMark(
                logoSize: 22,
                wordSize: 18,
                gap: 8,
                horizontal: true,
              ),
              actions: [
                IconButton(
                  tooltip: ngL.ng_chats,
                  onPressed: () => _showPane(_AgentHomePane.chats),
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                ),
                if (widget.onOpenSettings != null)
                  IconButton(
                    tooltip: ngL.ng_settings,
                    onPressed: widget.onOpenSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
                if (widget.onOpenMore != null)
                  IconButton(
                    tooltip: ngL.ng_more,
                    onPressed: widget.onOpenMore,
                    icon: const Icon(Icons.more_vert),
                  ),
              ],
            ),
      body: SafeArea(
        top: workspaceHasChat,
        child: NgPanelSwipe(
          onRight: workspaceHasChat ? widget.onOpenChats : null,
          onLeft: showingWorkspace
              ? () => _workspaceScaffold.currentState?.openEndDrawer()
              : _swipeIntoChat,
          child: Column(
            children: [
              Expanded(
                child: IndexedStack(
                  index: _pane.index,
                  sizing: StackFit.expand,
                  children: [
                    AgentDigest(
                      key: ValueKey(scope.connection.id),
                      messages: _messages,
                      profiles: profiles,
                      isLoading: _loading,
                      error: _inboxError ?? _profileError,
                      offline:
                          _gateway.offlineChats.enabled &&
                          (_inboxError != null || _profileError != null) &&
                          !_gateway.state.isConnected &&
                          _gateway.state.phase !=
                              NgConnectionPhase.sessionExpired,
                      onRefresh: () => _refresh(force: true),
                      opening: _openingDigest,
                      filter: _filter,
                      onFilter: (profile) => setState(() => _filter = profile),
                      onNewChat: (profile) =>
                          unawaited(_openNew(profile, null)),
                      onOpenCard: (items) => unawaited(_openDigestCard(items)),
                      onMarkAllRead: () => _markDigestItemsRead(_messages),
                      triage: _triage(context),
                      onMarkRead: _markDigestItemRead,
                      avatarBuilder: (_, profile) => AgentProfileAvatar(
                        store: _avatars,
                        profile: profile,
                        size: 38,
                      ),
                    ),
                    AgentWorkspace(
                      scaffoldKey: _workspaceScaffold,
                      profile: activeProfile,
                      profiles: {...profiles, ?_gateway.profile}.toList(),
                      avatars: _avatars,
                      scheduled: _cronHistory
                          .where(
                            (item) =>
                                (item.profile ?? 'default') ==
                                (_gateway.profile ?? 'default'),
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
              if (!showingWorkspace)
                DigestComposer(
                  controller: _draft,
                  onSend: _sendComposer,
                  sending: _sending,
                  enabled:
                      scope.sendFromDigest != null &&
                      _choices?.isCurrent == true,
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
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 6, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (avatar case final image?) ...[image, const SizedBox(width: 6)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NgType.heading.copyWith(color: c.text),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.expand_more_rounded, size: 16, color: c.text3),
        ],
      ),
    );
  }
}
