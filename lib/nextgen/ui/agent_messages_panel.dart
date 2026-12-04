import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/agent_inbox.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'agent_profile_grid.dart';

/// Draggable message inbox panel that can be placed inside a Stack.
///
/// The selected [AgentInboxItem] is passed through unchanged to [onTap], so
/// callers retain its precise session and optional message identity.
class AgentMessagesPanel extends StatelessWidget {
  const AgentMessagesPanel({
    super.key,
    required this.messages,
    required this.onRefresh,
    required this.onTap,
    this.isLoading = false,
    this.error,
    this.avatarBuilder,
  });

  final List<AgentInboxItem> messages;
  final Future<void> Function() onRefresh;
  final ValueChanged<AgentInboxItem> onTap;
  final bool isLoading;
  final Object? error;
  final Widget Function(BuildContext context, String? profile)? avatarBuilder;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.18,
      minChildSize: 0.10,
      maxChildSize: 0.85,
      builder: (context, scrollController) => Material(
        color: c.sheet,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(NgRadii.xl),
        ),
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: onRefresh,
                child: ListView.builder(
                  controller: scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: messages.isEmpty
                      ? 2
                      : messages.length + 1 + (error == null ? 0 : 1),
                  itemBuilder: (context, index) {
                    if (index == 0) return _header(context);
                    if (messages.isEmpty) {
                      return _emptyContent(context);
                    }
                    if (error != null && index == 1) {
                      return _errorBanner(context);
                    }
                    final itemIndex = index - 1 - (error == null ? 0 : 1);
                    if (itemIndex < 0 || itemIndex >= messages.length) {
                      return const SizedBox.shrink();
                    }
                    return _messageRow(context, messages[itemIndex]);
                  },
                ),
              ),
            ),
            if (isLoading && messages.isNotEmpty)
              const LinearProgressIndicator(minHeight: 2),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final c = NgColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: c.text3.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(NgRadii.full),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Messages',
            textAlign: TextAlign.center,
            style: NgType.heading.copyWith(color: c.text),
          ),
          if (messages.isEmpty && isLoading && error == null) ...[
            const SizedBox(height: 20),
            const Center(child: CircularProgressIndicator()),
          ],
        ],
      ),
    );
  }

  Widget _emptyContent(BuildContext context) {
    if (isLoading && error == null) return const SizedBox(height: 1);
    if (error != null) {
      return _EmptyState(
        icon: Icons.mark_email_unread_outlined,
        title: ngL.failed_to_load_messages,
        actionLabel: ngL.refresh,
        onAction: onRefresh,
      );
    }
    return _EmptyState(icon: Icons.inbox_outlined, title: ngL.no_new_messages);
  }

  Widget _errorBanner(BuildContext context) {
    final c = NgColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: c.dangerSoft,
        borderRadius: BorderRadius.circular(NgRadii.md),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  ngL.failed_to_load_messages,
                  style: NgType.caption.copyWith(color: c.danger),
                ),
              ),
              TextButton(onPressed: onRefresh, child: Text(ngL.refresh)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _messageRow(BuildContext context, AgentInboxItem item) {
    final c = NgColors.of(context);
    final time = DateFormat('MMM d · h:mm a').format(item.timestamp.toLocal());
    final profile = item.profile;
    final agent = profile == null
        ? ngL.ng_server_default
        : humanizeAgentProfile(profile);
    final avatar =
        avatarBuilder?.call(context, item.profile) ??
        _ProfileAvatar(profile: item.profile);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onTap(item),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            agent,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: NgType.label.copyWith(color: c.text),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          time,
                          maxLines: 1,
                          style: NgType.caption.copyWith(color: c.text3),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: NgType.caption.copyWith(color: c.text3),
                    ),
                    Text(
                      item.preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: NgType.bodySmall.copyWith(color: c.text2),
                    ),
                  ],
                ),
              ),
              if (item.isUnread) ...[
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.accent,
                    ),
                    child: const SizedBox(width: 8, height: 8),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({required this.profile});

  final String? profile;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    final label = profile?.trim();
    return CircleAvatar(
      radius: 22,
      backgroundColor: c.accentSoft,
      child: label == null || label.isEmpty
          ? Icon(Icons.person_outline, color: c.accentText, size: 20)
          : Text(
              label.characters.first.toUpperCase(),
              style: NgType.label.copyWith(color: c.accentText),
            ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? actionLabel;
  final Future<void> Function()? onAction;

  @override
  Widget build(BuildContext context) {
    final c = NgColors.of(context);
    return SizedBox(
      height: 230,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 34, color: c.text3),
            const SizedBox(height: 10),
            Text(title, style: NgType.bodySmall.copyWith(color: c.text2)),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 8),
              TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
