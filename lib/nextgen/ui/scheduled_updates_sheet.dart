import 'package:flutter/material.dart';

import '../../core/render/a2ui_report.dart';
import '../data/agent_inbox.dart';
import '../theme/nextgen_theme.dart';

List<AgentInboxItem> profileScheduledUpdates(
  Iterable<AgentInboxItem> items,
  String? profile,
) => ({
  for (final item in items)
    if (item.kind == AgentInboxMessageKind.cron &&
        (item.profile ?? 'default') == (profile ?? 'default'))
      item.inboxId: item,
}.values.toList()..sort((a, b) => b.timestamp.compareTo(a.timestamp)));

Future<void> showNgScheduledUpdates(
  BuildContext context, {
  required List<AgentInboxItem> results,
  required ValueChanged<AgentInboxItem> onRead,
  AgentInboxItem? selected,
}) {
  final ordered = [
    if (selected != null) selected,
    ...results.where((item) => item.inboxId != selected?.inboxId),
  ];
  if (selected != null) onRead(selected);
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final colors = NgColors.of(context);
      return FractionallySizedBox(
        heightFactor: .85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                'Scheduled updates',
                style: NgType.heading.copyWith(color: colors.text),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: ordered.length,
                itemBuilder: (context, index) {
                  final item = ordered[index];
                  return ExpansionTile(
                    key: ValueKey(item.inboxId),
                    title: Text(item.title),
                    subtitle: Text(
                      MaterialLocalizations.of(
                        context,
                      ).formatShortDate(item.timestamp.toLocal()),
                    ),
                    initiallyExpanded: item.inboxId == selected?.inboxId,
                    onExpansionChanged: (expanded) {
                      if (expanded) onRead(item);
                    },
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SelectionArea(
                        child: A2uiReport(
                          text: item.body ?? item.preview,
                          style: NgType.bodySmall.copyWith(color: colors.text),
                          openLinks: true,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}
