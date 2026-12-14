import 'dart:async';

import 'package:flutter/material.dart';

import '../data/agent_avatar_store.dart';
import '../data/agent_inbox.dart';
import '../theme/nextgen_theme.dart';
import 'agent_profile_grid.dart';
import 'nextgen_scope.dart';

/// Keeps the profile switcher below the active chat's composer.
class AgentWorkspace extends StatefulWidget {
  const AgentWorkspace({
    super.key,
    required this.profile,
    required this.profiles,
    required this.avatars,
    required this.scheduled,
    required this.unread,
    required this.chat,
    required this.onSelectProfile,
    required this.onReadResult,
  });

  final String? profile;
  final List<String> profiles;
  final AgentAvatarStore avatars;
  final List<AgentInboxItem> scheduled;
  final List<AgentInboxItem> unread;
  final Widget? chat;
  final ValueChanged<String?> onSelectProfile;
  final ValueChanged<AgentInboxItem> onReadResult;

  @override
  State<AgentWorkspace> createState() => _AgentWorkspaceState();
}

class _AgentWorkspaceState extends State<AgentWorkspace> {
  String _orderKey(NgScope scope) =>
      'nextgen.workspace_profiles.${scope.connection.id}';

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final scope = NgScope.of(context);
    final orderKey = _orderKey(scope);
    final stored = scope.prefs.getStringList(orderKey) ?? const <String>[];
    final available = widget.profiles.toSet();
    final profiles = <String>{
      ...stored.where(available.contains),
      ...available,
    }.toList();
    final unreadProfiles = {
      for (final item in widget.unread) item.profile ?? 'default',
    };
    final captions = MediaQuery.textScalerOf(context).scale(12);
    final switcher = SizedBox(
      key: const ValueKey('ng-workspace-profile-switcher'),
      height: 52 + 2 * captions * NgType.caption.height!,
      child: LayoutBuilder(
        builder: (context, box) {
          final tileWidth = ((box.maxWidth - 16) / profiles.length)
              .clamp(48.0, 72.0)
              .toDouble();
          final inset = ((box.maxWidth - tileWidth * profiles.length) / 2)
              .clamp(8.0, double.infinity)
              .toDouble();
          return Material(
            type: MaterialType.transparency,
            child: ReorderableListView.builder(
              primary: false,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: inset),
              buildDefaultDragHandles: false,
              proxyDecorator: (child, _, _) =>
                  Material(type: MaterialType.transparency, child: child),
              itemCount: profiles.length,
              onReorderItem: (from, to) {
                if (from == to) return;
                profiles.insert(to, profiles.removeAt(from));
                final missing = stored.where(
                  (name) => !available.contains(name),
                );
                setState(
                  () => unawaited(
                    scope.prefs.setStringList(orderKey, [
                      ...profiles,
                      ...missing,
                    ]),
                  ),
                );
              },
              itemBuilder: (context, index) {
                final profile = profiles[index];
                final selected = profile == widget.profile;
                final label = humanizeAgentProfile(profile);
                return ReorderableDelayedDragStartListener(
                  key: ValueKey(('workspace-profile', profile)),
                  index: index,
                  child: SizedBox(
                    width: tileWidth,
                    child: Semantics(
                      button: true,
                      selected: selected,
                      child: InkWell(
                        onTap: selected
                            ? null
                            : () => widget.onSelectProfile(profile),
                        borderRadius: BorderRadius.circular(NgRadii.md),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(2, 5, 2, 2),
                          child: Column(
                            spacing: 3,
                            children: [
                              Badge(
                                isLabelVisible: unreadProfiles.contains(
                                  profile,
                                ),
                                backgroundColor: c.accent,
                                offset: const Offset(-2, 1),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected ? c.accent : c.stroke,
                                      width: selected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: AgentProfileAvatar(
                                      store: widget.avatars,
                                      profile: profile,
                                      size: 34,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.caption.copyWith(
                                  color: selected ? c.accentText : c.text2,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
    return AgentWorkspaceScope(
      results: widget.scheduled,
      unread: {for (final item in widget.unread) item.inboxId},
      onRead: widget.onReadResult,
      child: Column(
        children: [
          Expanded(
            child: widget.chat ?? const Center(child: Text('Choose a profile')),
          ),
          if (profiles.isNotEmpty) ...[
            Divider(height: 1, thickness: 1, color: c.stroke),
            switcher,
          ],
        ],
      ),
    );
  }
}

/// Supplies scheduled deliveries for the active workspace profile.
class AgentWorkspaceScope extends InheritedWidget {
  const AgentWorkspaceScope({
    super.key,
    required this.results,
    required this.unread,
    required this.onRead,
    required super.child,
  });

  final List<AgentInboxItem> results;
  final Set<String> unread;
  final ValueChanged<AgentInboxItem> onRead;

  static AgentWorkspaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentWorkspaceScope>();

  @override
  bool updateShouldNotify(AgentWorkspaceScope oldWidget) =>
      results != oldWidget.results || unread != oldWidget.unread;
}
