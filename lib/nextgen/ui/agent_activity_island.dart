import 'dart:async';

import 'package:flutter/material.dart';

import '../data/agent_activity.dart';
import '../data/agent_inbox.dart';
import '../data/nextgen_gateway.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import '../theme/profile_color.dart';
import 'agent_profile_grid.dart';
import 'agent_workspace.dart';
import 'scheduled_updates_sheet.dart';

class NgAgentActivityIsland extends StatefulWidget {
  const NgAgentActivityIsland({
    super.key,
    required this.gateway,
    required this.detailsHeight,
    required this.onOpen,
    this.loadProfiles,
    this.currentSessionId,
    this.currentRuntimeId,
  });

  final NextGenGateway gateway;
  final Future<List<NextGenGateway>> Function(NextGenGateway)? loadProfiles;
  final String? currentSessionId;
  final String? currentRuntimeId;
  final double detailsHeight;
  final void Function(NextGenGateway, NgAgentActivity) onOpen;

  @override
  State<NgAgentActivityIsland> createState() => _NgAgentActivityIslandState();
}

class _NgAgentActivityIslandState extends State<NgAgentActivityIsland>
    with WidgetsBindingObserver {
  final _watches = <NextGenGateway, NgAgentActivityWatch>{};
  late final StreamSubscription<void> _reconnect;
  bool _loadingProfiles = false;
  bool _profilesLoaded = false;
  bool _foreground = true;
  bool _expanded = false;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    _watch(widget.gateway);
    _reconnect = widget.gateway.reconnected.listen((_) {
      if (!_profilesLoaded) unawaited(_loadProfiles());
    });
    unawaited(_loadProfiles());
  }

  void _watch(NextGenGateway gateway) => _watches.putIfAbsent(gateway, () {
    return NgAgentActivityWatch(gateway)
      ..addListener(_changed)
      ..setVisible(_foreground);
  });

  Future<void> _loadProfiles() async {
    final load = widget.loadProfiles;
    if (load == null || !_foreground || _loadingProfiles) return;
    _loadingProfiles = true;
    try {
      final gateways = await load(widget.gateway);
      if (!mounted) return;
      for (final gateway in gateways) {
        _watch(gateway);
      }
      _profilesLoaded = true;
    } catch (_) {
      // Reconnect retries discovery. The current profile remains usable.
    } finally {
      _loadingProfiles = false;
    }
  }

  void _changed() {
    if (mounted && _foreground) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    for (final watch in _watches.values) {
      watch.setVisible(_foreground);
    }
    if (_foreground && !_profilesLoaded) unawaited(_loadProfiles());
    _updateClock();
    _changed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_reconnect.cancel());
    _clock?.cancel();
    for (final watch in _watches.values) {
      watch.dispose();
    }
    super.dispose();
  }

  void _updateClock() {
    _clock?.cancel();
    if (_expanded && _foreground) {
      _clock = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _updateClock();
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final watch in _watches.values)
        for (final item in watch.items)
          if (!identical(watch.gateway, widget.gateway) ||
              (item.sessionId != widget.currentSessionId &&
                  item.runtimeId != widget.currentRuntimeId))
            (watch.gateway, item),
    ];
    final workspace = AgentWorkspaceScope.maybeOf(context);
    final results = profileScheduledUpdates(
      workspace?.results ?? const <AgentInboxItem>[],
      widget.gateway.profile,
    );
    final updates = results
        .where((item) => workspace?.unread.contains(item.inboxId) == true)
        .toList();
    void openScheduled([AgentInboxItem? selected]) {
      final scope = workspace;
      if (scope == null) return;
      final read = <String>{...scope.unread};
      unawaited(
        showNgScheduledUpdates(
          context,
          results: results,
          selected: selected,
          onRead: (item) {
            if (mounted && read.remove(item.inboxId)) scope.onRead(item);
          },
        ),
      );
    }

    if (rows.isEmpty && updates.isEmpty) {
      _expanded = false;
      _clock?.cancel();
      return const SizedBox.shrink();
    }
    final colors = NgColors.of(context);
    final waiting = rows
        .where((row) => row.$2.status == NgAgentActivityStatus.waiting)
        .length;
    final working = rows.length - waiting;
    final expanded = _expanded && widget.detailsHeight > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Material(
            key: const ValueKey('agent-activity-island'),
            color: colors.surface2,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(expanded ? 18 : 24),
              side: BorderSide(color: colors.strokeStrong),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  expanded: expanded,
                  child: InkWell(
                    onTap: widget.detailsHeight > 0 ? _toggle : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(13, 8, 10, 8),
                      child: Row(
                        mainAxisSize: expanded
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        children: [
                          Flexible(
                            child: expanded
                                ? Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: Text(
                                      'Agent activity',
                                      style: NgType.bodySmall.copyWith(
                                        color: colors.text,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  )
                                : Wrap(
                                    spacing: 12,
                                    runSpacing: 4,
                                    children: [
                                      if (waiting > 0)
                                        _ActivityCount(
                                          '$waiting ${ngL.ng_needs_you_2.toLowerCase()}',
                                          colors.warning,
                                        ),
                                      if (working > 0)
                                        _ActivityCount(
                                          '$working working',
                                          colors.success,
                                        ),
                                      if (updates.isNotEmpty)
                                        _ActivityCount(
                                          '${updates.length} new ${updates.length == 1 ? 'update' : 'updates'}',
                                          colors.textMuted,
                                        ),
                                    ],
                                  ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            expanded ? Icons.expand_more : Icons.expand_less,
                            size: 18,
                            color: colors.text2,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (expanded) ...[
                  Divider(height: 1, color: colors.stroke),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: widget.detailsHeight,
                    ),
                    child: ListView(
                      primary: false,
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      shrinkWrap: true,
                      children: [
                        for (final status in const [
                          NgAgentActivityStatus.waiting,
                          NgAgentActivityStatus.working,
                          NgAgentActivityStatus.starting,
                        ])
                          for (final (gateway, item) in rows)
                            if (item.status == status)
                              _ActivityRow(
                                key: ValueKey((
                                  gateway.profile,
                                  item.sessionId,
                                )),
                                profile: gateway.profile ?? 'default',
                                activity: item,
                                open: () => widget.onOpen(gateway, item),
                              ),
                        if (updates.isNotEmpty) ...[
                          ListTile(
                            dense: true,
                            title: const Text('Scheduled updates'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: openScheduled,
                          ),
                          for (final item in updates.take(3))
                            ListTile(
                              key: ValueKey((
                                'scheduled-activity',
                                item.inboxId,
                              )),
                              dense: true,
                              leading: const Icon(Icons.schedule_outlined),
                              title: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => openScheduled(item),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityCount extends StatelessWidget {
  const _ActivityCount(this.label, this.color);

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 8, color: color),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          label,
          style: NgType.caption.copyWith(color: NgColors.of(context).text),
        ),
      ),
    ],
  );
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    super.key,
    required this.profile,
    required this.activity,
    required this.open,
  });

  final String profile;
  final NgAgentActivity activity;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final waiting = activity.status == NgAgentActivityStatus.waiting;
    final caption = switch (activity.status) {
      NgAgentActivityStatus.waiting =>
        activity.approval ? 'Waiting for approval' : ngL.waiting_for_your_input,
      NgAgentActivityStatus.starting => ngL.ng_subagent_starting,
      _ => ngL.ng_working,
    };
    final age = DateTime.now().difference(activity.since);
    final seconds = age.isNegative ? 0 : age.inSeconds;
    final elapsed = seconds < 60
        ? ngL.ng_release_elapsed_seconds(seconds)
        : ngL.ng_release_elapsed_minutes_seconds(seconds ~/ 60, seconds % 60);
    final task = activity.step ?? activity.title;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 8),
      minLeadingWidth: 0,
      horizontalTitleGap: 8,
      leading: Icon(
        Icons.circle,
        color: agentProfileColor(context, profile),
        size: 9,
      ),
      title: Text(
        humanizeAgentProfile(profile),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (task.isNotEmpty)
            Text(
              task,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NgType.caption.copyWith(color: c.text2),
            ),
          if (task.isEmpty ||
              waiting ||
              activity.status == NgAgentActivityStatus.starting)
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NgType.caption.copyWith(
                color: waiting ? c.warning : c.text2,
              ),
            ),
        ],
      ),
      onTap: open,
      trailing: waiting
          ? TextButton(onPressed: open, child: Text(ngL.ng_aux_review))
          : seconds == 0
          ? null
          : Text(
              activity.observedStart ? elapsed : '$elapsed+',
              style: NgType.caption.copyWith(color: c.text2),
            ),
    );
  }
}
