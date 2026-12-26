import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/agent_avatar_store.dart';
import '../data/agent_inbox.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'agent_profile_grid.dart';
import 'nextgen_scope.dart';

/// Keeps the active chat full width and puts profile switching in an end drawer.
class AgentWorkspace extends StatefulWidget {
  const AgentWorkspace({
    super.key,
    required this.scaffoldKey,
    required this.profile,
    required this.profiles,
    required this.avatars,
    required this.scheduled,
    required this.unread,
    required this.chat,
    required this.onSelectProfile,
    required this.onReadResult,
  });

  final GlobalKey<ScaffoldState> scaffoldKey;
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
    void openProfiles() => widget.scaffoldKey.currentState?.openEndDrawer();

    return AgentWorkspaceScope(
      results: widget.scheduled,
      unread: {for (final item in widget.unread) item.inboxId},
      onRead: widget.onReadResult,
      onOpenProfiles: profiles.isEmpty ? null : openProfiles,
      child: Scaffold(
        key: widget.scaffoldKey,
        backgroundColor: c.background,
        endDrawer: profiles.isEmpty
            ? null
            : Drawer(
                width: 84,
                elevation: 0,
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                semanticLabel: ngL.ng_profiles,
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: math.min(
                            constraints.maxHeight * 0.84,
                            16.0 + profiles.length * 90,
                          ),
                          minWidth: constraints.maxWidth,
                        ),
                        child: Material(
                          color: c.surface,
                          clipBehavior: Clip.antiAlias,
                          shape: RoundedRectangleBorder(
                            side: BorderSide(color: c.stroke),
                            borderRadius:
                                const BorderRadiusDirectional.horizontal(
                                  start: Radius.circular(20),
                                ),
                          ),
                          child: ReorderableListView.builder(
                            key: const ValueKey(
                              'ng-workspace-profile-switcher',
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            buildDefaultDragHandles: false,
                            itemCount: profiles.length,
                            onReorderItem: (from, to) {
                              if (from == to) return;
                              profiles.insert(to, profiles.removeAt(from));
                              setState(
                                () => unawaited(
                                  scope.prefs.setStringList(orderKey, [
                                    ...profiles,
                                    ...stored.where(
                                      (name) => !available.contains(name),
                                    ),
                                  ]),
                                ),
                              );
                            },
                            itemBuilder: (context, index) {
                              final profile = profiles[index];
                              final selected =
                                  profile == (widget.profile ?? 'default');
                              return ReorderableDelayedDragStartListener(
                                key: ValueKey(('workspace-profile', profile)),
                                index: index,
                                child: Semantics(
                                  selected: selected,
                                  button: true,
                                  child: InkWell(
                                    onTap: () {
                                      widget.scaffoldKey.currentState
                                          ?.closeEndDrawer();
                                      if (!selected) {
                                        widget.onSelectProfile(profile);
                                      }
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 8,
                                      ),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.all(
                                                  2,
                                                ),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: selected
                                                        ? c.accent
                                                        : Colors.transparent,
                                                    width: 2,
                                                  ),
                                                ),
                                                child: AgentProfileAvatar(
                                                  store: widget.avatars,
                                                  profile: profile,
                                                  size: 44,
                                                ),
                                              ),
                                              if (unreadProfiles.contains(
                                                profile,
                                              ))
                                                PositionedDirectional(
                                                  top: 2,
                                                  end: 2,
                                                  child: Badge(
                                                    backgroundColor: c.accent,
                                                    smallSize: 8,
                                                  ),
                                                ),
                                              if (selected)
                                                PositionedDirectional(
                                                  bottom: 0,
                                                  end: 0,
                                                  child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      color: c.accent,
                                                      shape: BoxShape.circle,
                                                    ),
                                                    child: const Padding(
                                                      padding: EdgeInsets.all(
                                                        2,
                                                      ),
                                                      child: Icon(
                                                        Icons.check,
                                                        size: 11,
                                                        color: Colors.black,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            humanizeAgentProfile(profile),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: NgType.caption.copyWith(
                                              color: selected
                                                  ? c.text
                                                  : c.text2,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        body:
            widget.chat ??
            Stack(
              children: [
                const Center(child: Text('Choose a profile')),
                if (profiles.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: IconButton(
                      tooltip: ngL.switch_profile,
                      onPressed: openProfiles,
                      icon: const Icon(Icons.manage_accounts_outlined),
                    ),
                  ),
              ],
            ),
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
    this.onOpenProfiles,
    required super.child,
  });

  final List<AgentInboxItem> results;
  final Set<String> unread;
  final ValueChanged<AgentInboxItem> onRead;
  final VoidCallback? onOpenProfiles;

  static AgentWorkspaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AgentWorkspaceScope>();

  @override
  bool updateShouldNotify(AgentWorkspaceScope oldWidget) =>
      results != oldWidget.results ||
      unread != oldWidget.unread ||
      onOpenProfiles != oldWidget.onOpenProfiles;
}
