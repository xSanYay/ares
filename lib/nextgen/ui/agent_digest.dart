import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;

import '../data/agent_inbox.dart';
import '../nextgen_l10n.dart';
import '../theme/nextgen_theme.dart';
import 'agent_profile_grid.dart';

/// The home dashboard for unread replies and scheduled results.
class AgentDigest extends StatefulWidget {
  const AgentDigest({
    super.key,
    required this.messages,
    required this.profiles,
    required this.onMarkRead,
    required this.onRefresh,
    required this.onTap,
    required this.isLoading,
    this.error,
    this.avatarBuilder,
  });

  final List<AgentInboxItem> messages;
  final List<String> profiles;
  final ValueChanged<AgentInboxItem> onMarkRead;
  final Future<void> Function() onRefresh;
  final ValueChanged<AgentInboxItem> onTap;
  final bool isLoading;
  final Object? error;
  final Widget Function(BuildContext context, String? profile)? avatarBuilder;

  @override
  State<AgentDigest> createState() => _AgentDigestState();
}

class _AgentDigestState extends State<AgentDigest> {
  String? _profileFilter;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    final unread = widget.messages.where((item) => item.isUnread).toList();
    final counts = <String, int>{
      for (final profile in widget.profiles) profile: 0,
    };
    for (final item in unread) {
      final profile = item.profile ?? 'default';
      if (counts.containsKey(profile)) {
        counts.update(profile, (count) => count + 1);
      }
    }
    final filter = _profileFilter;
    final rows = filter != null && counts.containsKey(filter)
        ? unread.where((item) => (item.profile ?? 'default') == filter).toList()
        : unread;
    return Material(
      color: colors.background,
      child: RefreshIndicator(
        color: colors.accentText,
        backgroundColor: colors.surface,
        onRefresh: widget.onRefresh,
        child: CustomScrollView(
          key: const PageStorageKey('agent-digest'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (widget.isLoading && widget.messages.isEmpty)
              SliverToBoxAdapter(
                child: LinearProgressIndicator(
                  color: colors.accentText,
                  backgroundColor: colors.surface,
                ),
              ),
            if (widget.error != null)
              SliverToBoxAdapter(child: _errorBanner(context)),
            SliverToBoxAdapter(
              child: _profileCounts(colors, counts, unread.length),
            ),
            if (!widget.isLoading || rows.isNotEmpty)
              ..._section(context, rows),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
        ),
      ),
    );
  }

  List<Widget> _section(BuildContext context, List<AgentInboxItem> items) {
    final colors = NgColors.of(context);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Semantics(
            header: true,
            child: Text(
              'Unread messages',
              style: NgType.heading.copyWith(color: colors.text),
            ),
          ),
        ),
      ),
      if (items.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: ListTile(
              tileColor: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: colors.strokeStrong),
              ),
              leading: Icon(Icons.inbox_outlined, color: colors.accentText),
              title: Text(
                ngL.no_new_messages,
                style: NgType.bodySmall.copyWith(color: colors.text3),
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Dismissible(
                  key: ValueKey(item.inboxId),
                  direction: Directionality.of(context) == TextDirection.ltr
                      ? DismissDirection.endToStart
                      : DismissDirection.startToEnd,
                  onDismissed: (_) => widget.onMarkRead(item),
                  background: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(NgRadii.lg),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 18),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Icon(Icons.done, color: colors.accentText),
                      ),
                    ),
                  ),
                  child: Semantics(
                    onDismiss: () => widget.onMarkRead(item),
                    child: Material(
                      color: colors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(NgRadii.lg),
                        side: BorderSide(color: colors.strokeStrong),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _messageRow(context, item),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
    ];
  }

  Widget _profileCounts(
    NgColors colors,
    Map<String, int> counts,
    int unreadCount,
  ) {
    final filter = _profileFilter;
    final allSelected = filter == null || !counts.containsKey(filter);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colors.strokeStrong),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _filterButton(
                colors,
                label: ngL.ng_all,
                count: unreadCount,
                selected: allSelected,
                onTap: () => setState(() => _profileFilter = null),
              ),
              for (final entry in counts.entries)
                _filterButton(
                  colors,
                  label: _profileLabel(entry.key),
                  count: entry.value,
                  selected: filter == entry.key,
                  onTap: () => setState(() {
                    _profileFilter = filter == entry.key ? null : entry.key;
                  }),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterButton(
    NgColors colors, {
    required String label,
    required int count,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      label: '$label, $count unread',
      onTap: onTap,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? colors.accentSoft : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected ? colors.accent : colors.strokeStrong,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Text.rich(
                TextSpan(
                  text: label,
                  style: NgType.label.copyWith(
                    color: selected ? colors.accentText : colors.text,
                  ),
                  children: [
                    TextSpan(
                      text: '  $count',
                      style: TextStyle(
                        color: count > 0 ? colors.accentText : colors.text3,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _profileLabel(String? profile) =>
      humanizeAgentProfile(profile ?? 'default');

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
              TextButton(onPressed: widget.onRefresh, child: Text(ngL.refresh)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _messageRow(BuildContext context, AgentInboxItem item) {
    final colors = NgColors.of(context);
    final time = DateFormat('MMM d · h:mm a').format(item.timestamp.toLocal());
    final agent = _profileLabel(item.profile);
    final avatar =
        widget.avatarBuilder?.call(context, item.profile) ??
        _ProfileAvatar(profile: item.profile);
    final cron = item.kind == AgentInboxMessageKind.cron;
    final preview = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored)
        .parseLines(item.preview.split('\n'))
        .map((node) => node.textContent)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return InkWell(
      onTap: () => widget.onTap(item),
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
                          cron ? '$agent · Scheduled' : agent,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NgType.label.copyWith(
                            color: colors.accentText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        time,
                        maxLines: 1,
                        style: NgType.caption.copyWith(color: colors.text3),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NgType.caption.copyWith(color: colors.text3),
                  ),
                  Text(
                    preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: NgType.bodySmall.copyWith(color: colors.text),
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
                    color: colors.accentText,
                  ),
                  child: const SizedBox(width: 8, height: 8),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A script-only result with no verified destination conversation.
class AgentScheduledResult extends StatelessWidget {
  const AgentScheduledResult({super.key, required this.item});

  final AgentInboxItem item;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    final profile = item.profile;
    return Scaffold(
      appBar: AppBar(title: Text(item.title)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${humanizeAgentProfile(profile ?? 'default')}'
              ' · ${DateFormat.MMMd().add_jm().format(item.timestamp.toLocal())}',
              style: NgType.caption.copyWith(color: colors.text2),
            ),
            const SizedBox(height: 12),
            if (item.previewOnly)
              Text(
                'Run preview',
                style: NgType.caption.copyWith(color: colors.text2),
              ),
            SelectionArea(
              child: MarkdownBody(
                data: item.body ?? item.preview,
                fitContent: false,
                sizedImageBuilder: (image) => Text(image.alt ?? ''),
                styleSheet: MarkdownStyleSheet.fromTheme(
                  Theme.of(context),
                ).copyWith(p: NgType.body.copyWith(color: colors.text)),
              ),
            ),
          ],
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
