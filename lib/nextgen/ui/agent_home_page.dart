import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/widgets/hermes_profile_picker.dart';
import '../data/agent_avatar_store.dart';
import '../data/agent_inbox.dart';
import '../data/nextgen_gateway.dart';
import '../data/seen_chats.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'agent_messages_panel.dart';
import 'agent_profile_grid.dart';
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

class NgAgentHomePage extends StatefulWidget {
  const NgAgentHomePage({
    super.key,
    required this.onOpenAgent,
    this.onOpenSettings,
  });

  final OpenHermesAgent onOpenAgent;
  final VoidCallback? onOpenSettings;

  @override
  State<NgAgentHomePage> createState() => _NgAgentHomePageState();
}

class _NgAgentHomePageState extends State<NgAgentHomePage>
    with WidgetsBindingObserver {
  late NextGenGateway _gateway;
  late AgentAvatarStore _avatars;
  late NgSeenStore _seen;
  bool _initialized = false;
  bool _loading = true;
  Object? _profileError;
  Object? _inboxError;
  HermesProfileChoices? _choices;
  List<AgentInboxItem> _messages = const [];
  int _refreshGeneration = 0;
  Timer? _poll;
  bool _refreshing = false;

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
        setState(() {
          _messages = snapshot.messages
              .where((message) => message.isUnread)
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
      if (_canApply(generation)) setState(() => _loading = false);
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
    unawaited(widget.onOpenAgent(choices, profile, sessionId));
  }

  Future<void> _openMessage(AgentInboxItem item) async {
    if (item.kind != AgentInboxMessageKind.cron ||
        !item.sessionId.startsWith('cron_output:')) {
      _open(item.profile, sessionId: item.sessionId);
      return;
    }
    if (_choices?.isCurrent != true || item.preview.trim().isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title),
        content: SingleChildScrollView(child: SelectableText(item.preview)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).closeButtonLabel),
          ),
        ],
      ),
    );
    if (!mounted || _choices?.isCurrent != true) return;
    await NextGenAgentInbox(_gateway, _seen).markRead(
      profile: item.profile,
      sessionId: item.sessionId,
      at: item.timestamp.millisecondsSinceEpoch / 1000.0,
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final scope = NgScope.of(context);
    final c = NgColors.of(context);
    final profiles = _choices?.names.keys.toList() ?? const <String>[];
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.background,
        centerTitle: true,
        title: const NgBrandWordmark(size: 21),
        actions: [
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
        top: false,
        child: Stack(
          children: [
            Positioned.fill(
              bottom: AgentMessagesPanel.collapsedHeight + 4,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            ngL.ng_profiles,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                        ),
                        Flexible(
                          child: PopupMenuButton<String>(
                            tooltip: ngL.ng_gateways,
                            initialValue: scope.connection.id,
                            onSelected: (id) => unawaited(
                              scope.switchOverviewGateway?.call(id) ??
                                  scope.switchTo(id),
                            ),
                            itemBuilder: (_) => [
                              for (final connection in scope.connections)
                                PopupMenuItem(
                                  value: connection.id,
                                  child: Text(connection.label),
                                ),
                            ],
                            child: _AgentMenuLabel(
                              label: scope.connection.label,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: profiles.isNotEmpty
                          ? AgentProfileGrid(
                              store: _avatars,
                              profiles: profiles,
                              active: scope.connection.gatewayProfile,
                              unreadProfiles: {
                                for (final message in _messages)
                                  ?message.profile,
                              },
                              onSelect: (profile) => _open(profile),
                            )
                          : _loading
                          ? const Center(child: CircularProgressIndicator())
                          : Wrap(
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
                  ],
                ),
              ),
            ),
            Positioned.fill(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: AgentMessagesPanel(
                  messages: _messages,
                  isLoading: _loading,
                  error: _inboxError ?? _profileError,
                  onRefresh: _refresh,
                  onTap: (item) => unawaited(_openMessage(item)),
                  avatarBuilder: (_, profile) => AgentProfileAvatar(
                    store: _avatars,
                    profile: profile ?? 'default',
                    size: 40,
                  ),
                ),
              ),
            ),
          ],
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
    final label = profile == null
        ? ngL.ng_server_default
        : humanizeAgentProfile(profile);
    final avatar = AgentProfileAvatar(
      store: _avatars,
      profile: profile ?? 'default',
      size: 28,
    );
    final trigger = _AgentMenuLabel(label: label, avatar: avatar);
    if (choices == null) {
      return InkWell(onTap: _load, child: trigger);
    }
    return PopupMenuButton<String>(
      tooltip: ngL.ng_profiles,
      initialValue: profile,
      onSelected: (name) {
        if (name != profile && choices.isCurrent) {
          unawaited(
            widget.onOpenAgent(choices, name.isEmpty ? null : name, null),
          );
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Text(ngL.ng_server_default)),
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
