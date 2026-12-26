import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:intl/intl.dart';
import 'package:markdown/markdown.dart' as md;

import '../../core/render/a2ui_report.dart';
import '../data/agent_inbox.dart';
import '../data/chat_controller.dart';
import '../nextgen_l10n.dart';
import '../nextgen_preferences.dart';
import '../theme/nextgen_theme.dart';
import 'agent_profile_grid.dart';
import 'composer_layout.dart';
import 'sessions_sidebar.dart' show NgOfflineBanner;

class AgentDigest extends StatefulWidget {
  const AgentDigest({
    super.key,
    required this.messages,
    required this.profiles,
    required this.onMarkRead,
    required this.onMarkAllRead,
    required this.onRefresh,
    required this.onOpenCard,
    required this.onFilter,
    required this.onNewChat,
    required this.isLoading,
    required this.opening,
    required this.triage,
    required this.avatarBuilder,
    this.filter,
    this.error,
    this.offline = false,
  });

  final List<AgentInboxItem> messages;
  final List<String> profiles;
  final String? filter;
  final ValueChanged<String?> onFilter;
  final ValueChanged<String> onNewChat;
  final ValueChanged<AgentInboxItem> onMarkRead;
  final VoidCallback onMarkAllRead;
  final Future<void> Function() onRefresh;
  final ValueChanged<List<AgentInboxItem>> onOpenCard;
  final bool isLoading;
  final bool opening;
  final Object? error;
  final bool offline;
  final Widget triage;
  final Widget Function(BuildContext, String) avatarBuilder;

  @override
  State<AgentDigest> createState() => _AgentDigestState();
}

class _AgentDigestState extends State<AgentDigest> {
  bool _grouped = false;
  String? _expandedUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    final groups = <String, List<AgentInboxItem>>{};
    final items = widget.messages.where((item) => item.isUnread).toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final visible = items
        .where(
          (item) =>
              widget.filter == null ||
              (item.profile ?? 'default') == widget.filter,
        )
        .toList();
    if (_grouped) {
      for (final item in visible) {
        (groups[item.profile ?? 'default'] ??= []).add(item);
      }
    }

    final profileGroups = groups.entries.toList();

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: CustomScrollView(
        key: const PageStorageKey('agent-digest'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _profiles(context, items)),
          if (widget.opening || (widget.isLoading && items.isEmpty))
            const SliverToBoxAdapter(child: LinearProgressIndicator()),
          if (widget.offline)
            const SliverToBoxAdapter(
              child: NgOfflineBanner(label: 'Offline. Showing saved updates.'),
            )
          else if (widget.error != null)
            SliverToBoxAdapter(
              child: ListTile(
                title: Text(ngL.failed_to_load_messages),
                trailing: TextButton(
                  onPressed: widget.onRefresh,
                  child: Text(ngL.ng_retry),
                ),
              ),
            ),
          SliverToBoxAdapter(child: widget.triage),
          SliverToBoxAdapter(child: _toolbar(context, items.isNotEmpty)),
          if (visible.isEmpty && !widget.isLoading)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  ngL.no_new_messages,
                  style: NgType.bodySmall.copyWith(color: colors.text2),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            sliver: SliverList.builder(
              itemCount: _grouped ? profileGroups.length : visible.length,
              itemBuilder: (context, index) {
                if (!_grouped) {
                  return _DigestCard(
                    child: _message(context, visible[index], showProfile: true),
                  );
                }
                final group = profileGroups[index];
                return _group(context, group.key, group.value);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _profiles(BuildContext context, List<AgentInboxItem> items) {
    final colors = NgColors.of(context);
    final counts = <String, int>{};
    for (final item in items) {
      counts.update(item.profile ?? 'default', (n) => n + 1, ifAbsent: () => 1);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (widget.profiles.isEmpty) return const SizedBox.shrink();
        final width =
            (constraints.maxWidth - 24) /
            (widget.profiles.length > 6 ? 6 : widget.profiles.length);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(
            children: [
              for (final profile in widget.profiles)
                SizedBox(
                  width: width.clamp(51.0, 112.0),
                  child: Semantics(
                    button: true,
                    excludeSemantics: true,
                    selected: profile == widget.filter,
                    label:
                        '${humanizeAgentProfile(profile)}, ${counts[profile] ?? 0} unread',
                    onTap: () => widget.onFilter(
                      profile == widget.filter ? null : profile,
                    ),
                    customSemanticsActions: {
                      const CustomSemanticsAction(label: 'New chat'): () =>
                          widget.onNewChat(profile),
                    },
                    child: InkWell(
                      excludeFromSemantics: true,
                      onTap: () => widget.onFilter(
                        profile == widget.filter ? null : profile,
                      ),
                      onDoubleTap: () => widget.onNewChat(profile),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Badge(
                              isLabelVisible: counts.containsKey(profile),
                              label: Text('${counts[profile] ?? 0}'),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: profile == widget.filter
                                      ? colors.accentSoft
                                      : null,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: widget.avatarBuilder(context, profile),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              humanizeAgentProfile(profile),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NgType.caption.copyWith(
                                color: colors.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, bool hasUnread) {
    final colors = NgColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: FittedBox(
              alignment: AlignmentDirectional.centerStart,
              fit: BoxFit.scaleDown,
              child: Text(
                'Today’s Digest',
                style: NgType.title.copyWith(color: colors.text),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 2,
            child: FittedBox(
              alignment: AlignmentDirectional.centerEnd,
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Individual')),
                      ButtonSegment(value: true, label: Text('Group')),
                    ],
                    selected: {_grouped},
                    showSelectedIcon: false,
                    style: ButtonStyle(
                      textStyle: const WidgetStatePropertyAll(NgType.bodySmall),
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 8),
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? colors.accentSoft
                            : colors.surface,
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.selected)
                            ? colors.accentText
                            : colors.text2,
                      ),
                      side: WidgetStatePropertyAll(
                        BorderSide(color: colors.stroke),
                      ),
                    ),
                    onSelectionChanged: (selection) => setState(() {
                      final grouped = selection.single;
                      if (_grouped != grouped) _expandedUpdate = null;
                      _grouped = grouped;
                    }),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: hasUnread ? widget.onMarkAllRead : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF176F30),
                      foregroundColor: Colors.white,
                      textStyle: NgType.bodySmall,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('Mark all as read'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _group(
    BuildContext context,
    String profile,
    List<AgentInboxItem> items,
  ) {
    return _DigestCard(
      child: Column(
        children: [
          ListTile(
            onTap: widget.opening ? null : () => widget.onOpenCard(items),
            title: Text(humanizeAgentProfile(profile)),
            trailing: const Icon(Icons.chevron_right),
          ),
          for (final item in items) ...[
            const Divider(height: 1),
            _message(context, item),
          ],
        ],
      ),
    );
  }

  Widget _message(
    BuildContext context,
    AgentInboxItem item, {
    bool showProfile = false,
  }) {
    final colors = NgColors.of(context);
    final profile = item.profile ?? 'default';
    final timestamp = _digestTime(item.timestamp);
    final id = item.inboxId;
    final expanded = _expandedUpdate == id;
    final body = item.body ?? item.preview;
    return Column(
      key: ValueKey(id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: widget.opening ? null : () => widget.onOpenCard([item]),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                if (showProfile) ...[
                  SizedBox.square(
                    dimension: 30,
                    child: FittedBox(
                      child: widget.avatarBuilder(context, profile),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (showProfile) ...[
                            Flexible(
                              child: Text(
                                humanizeAgentProfile(profile),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: NgType.caption.copyWith(
                                  color: colors.text2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              timestamp,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: NgType.caption.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: NgType.body.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                      if (!expanded) _DigestPreview(text: item.preview),
                    ],
                  ),
                ),
                if (body.trim().isNotEmpty)
                  IconButton(
                    tooltip: expanded ? 'Collapse update' : 'Expand update',
                    onPressed: () => setState(() {
                      _expandedUpdate = expanded ? null : id;
                    }),
                    icon: Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                    ),
                  ),
                IconButton(
                  tooltip: 'Mark as read',
                  onPressed: () => widget.onMarkRead(item),
                  icon: const Icon(Icons.done, size: 16),
                ),
              ],
            ),
          ),
        ),
        if (expanded) ...[
          Divider(height: 1, color: colors.strokeStrong),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: _DigestMarkdown(text: body),
          ),
        ],
      ],
    );
  }
}

typedef DigestDestination = ({
  String? id,
  String title,
  List<AgentInboxItem> items,
});

Future<DigestDestination?> showDigestChatPicker(
  BuildContext context,
  List<DigestDestination> destinations,
) => showModalBottomSheet<DigestDestination>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    top: false,
    child: FractionallySizedBox(
      heightFactor: .8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 12),
            child: Text('Choose a chat', style: NgType.heading),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: destinations.length,
              itemBuilder: (context, index) {
                final destination = destinations[index];
                final latest = destination.items.first;
                return _DigestCard(
                  child: ExpansionTile(
                    title: Text(destination.title),
                    leading: IconButton(
                      tooltip: destination.id == null
                          ? 'New chat'
                          : 'Open chat',
                      onPressed: () => Navigator.pop(context, destination),
                      icon: const Icon(Icons.arrow_forward),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_digestTime(latest.timestamp)),
                        _DigestPreview(text: latest.preview),
                      ],
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _DigestMarkdown(text: latest.body ?? latest.preview),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  ),
);

class DigestTriage extends StatelessWidget {
  const DigestTriage({
    super.key,
    required this.requests,
    required this.onReview,
    required this.onApprove,
  });

  final List<NgInputRequest> requests;
  final ValueChanged<NgInputRequest> onReview;
  final void Function(NgInputRequest, String) onApprove;

  @override
  Widget build(BuildContext context) {
    if (requests.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Actionables', style: NgType.heading),
          const SizedBox(height: 8),
          for (final request in requests)
            _DigestCard(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.pending_actions_outlined),
                    title: Text(request.title),
                    subtitle: Text(
                      request.questions.firstOrNull?.question ??
                          (request.body.isEmpty
                              ? request.command ?? ''
                              : request.body),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => onReview(request),
                  ),
                  if (request.kind == NgRequestKind.approval)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (request.choices.contains('deny'))
                            TextButton(
                              onPressed: () => onApprove(request, 'deny'),
                              child: const Text('Deny'),
                            ),
                          if (request.choices.contains('once'))
                            TextButton(
                              onPressed: () => onApprove(request, 'once'),
                              child: const Text('Approve once'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class DigestComposer extends StatefulWidget {
  const DigestComposer({
    super.key,
    required this.controller,
    required this.onSend,
    required this.enabled,
    required this.sending,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final bool enabled;
  final bool sending;

  @override
  State<DigestComposer> createState() => _DigestComposerState();
}

class _DigestComposerState extends State<DigestComposer> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    final canSend = widget.enabled && !widget.sending;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: NgComposerFrame(
        layout: NgComposerLayout.compact,
        focusNode: _focus,
        padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _focus,
                maxLines: 3,
                minLines: 1,
                textInputAction: TextInputAction.send,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: canSend ? (_) => widget.onSend() : null,
                style: NgType.body.copyWith(color: colors.text),
                decoration: const InputDecoration(
                  hintText: 'Ask Hermes…',
                  hintMaxLines: 1,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 11),
                  isDense: true,
                ),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: widget.controller,
              builder: (context, value, _) => IconButton.filled(
                tooltip: 'Send to Hermes',
                style: ngComposerSendStyle(colors),
                onPressed: canSend && value.text.trim().isNotEmpty
                    ? widget.onSend
                    : null,
                icon: widget.sending
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.text3,
                        ),
                      )
                    : const Icon(Icons.arrow_upward_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _digestTime(DateTime date) =>
    DateFormat.MMMd().add_jm().format(date.toLocal());

class _DigestPreview extends StatelessWidget {
  const _DigestPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final nodes = md.Document(
      extensionSet: md.ExtensionSet.gitHubFlavored,
      encodeHtml: false,
    ).parse(text);
    final preview = nodes
        .map(_plainText)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (preview.isEmpty) return const SizedBox.shrink();
    return Text(
      preview,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: NgType.bodySmall.copyWith(color: NgColors.of(context).text2),
    );
  }

  static String _plainText(md.Node node) {
    if (node is! md.Element) return node.textContent;
    if (node.tag == 'pre') return '';
    final text = node.children?.map(_plainText).join() ?? '';
    return switch (node.tag) {
      'br' || 'p' || 'li' || 'tr' || 'td' || 'th' => '$text ',
      'img' => node.attributes['alt'] ?? '',
      _ => text,
    };
  }
}

class _DigestMarkdown extends StatelessWidget {
  const _DigestMarkdown({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => A2uiReport(
    text: text,
    style: NgType.bodySmall.copyWith(
      fontFamily: 'Roboto',
      color: NgColors.of(context).text,
    ),
  );
}

class _DigestCard extends StatelessWidget {
  const _DigestCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = NgColors.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: colors.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(NgRadii.lg),
        side: BorderSide(color: colors.stroke),
      ),
      child: child,
    );
  }
}
