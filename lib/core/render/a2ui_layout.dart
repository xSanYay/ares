part of 'a2ui_preview.dart';

String _string(Object? value, [String fallback = '']) =>
    value is String && value.trim().isNotEmpty ? value : fallback;

Color _tone(Object? value, bool dark, Color fallback) {
  final name = _string(value).toLowerCase();
  final color = switch (name) {
    'success' || 'green' => const Color(0xff21835e),
    'amber' || 'warning' => const Color(0xffa36509),
    'danger' || 'red' => const Color(0xffc64150),
    'blue' || 'info' => const Color(0xff326cbb),
    'purple' => const Color(0xff8552c7),
    'teal' => const Color(0xff087f87),
    _ =>
      RegExp(r'^#[0-9a-f]{6}$').hasMatch(name)
          ? Color(0xff000000 | int.parse(name.substring(1), radix: 16))
          : null,
  };
  if (color == null) return fallback;
  final hsl = HSLColor.fromColor(color);
  return hsl.withLightness(dark ? .76 : .34).toColor();
}

// Parse once per card revision. Layout changes and edits reuse the same
// question definitions and answer map, including fields in hidden tabs.
class _Block {
  _Block(this.data, this.children, this.questions);
  final Map<String, dynamic> data;
  final List<_Block> children;
  final List<_CardQuestion> questions;
  // Reuse static Markdown across keystrokes. Theme dependencies stay in
  // the widget tree and the cache dies with this card revision.
  late final Widget markdown = Builder(
    builder: (context) => ReportMarkdown(
      text: _string(data['body'], _string(data['text'])),
      style: Theme.of(context).textTheme.bodyMedium!,
      openLinks: true,
    ),
  );
  Iterable<_CardQuestion> get allQuestions sync* {
    yield* questions;
    for (final child in children) {
      yield* child.allQuestions;
    }
  }

  static List<_Block> parse(Object? rows, Set<String> labels) {
    if (rows == null) return const [];
    if (rows is! List) throw const FormatException('Expected blocks');
    return rows.map((row) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Expected block');
      }
      final fields = _parseQuestions({'questions': row['questions']});
      if (fields == null || fields.any((field) => !labels.add(field.label))) {
        throw const FormatException('Invalid or ambiguous field');
      }
      return _Block(row, parse(row['children'], labels), fields);
    }).toList();
  }
}

extension _Layout on _A2uiPreviewState {
  Widget _block(
    _Block node,
    bool enabled,
    Color inherited, {
    bool hideTitle = false,
  }) {
    final data = node.data;
    final theme = Theme.of(context);
    final color = _tone(
      data['color'],
      theme.brightness == Brightness.dark,
      inherited,
    );
    final type = data['type'];
    final heading = _string(data['title'], _string(data['label']));
    final body = _string(data['body'], _string(data['text']));
    final items = data['items'];
    final nested = node.children;
    final metric = type == 'metric' || type == 'total';
    Widget stack(List<Widget> content) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: content,
    );
    Widget label(String text) => Text(
      text,
      style: theme.textTheme.labelLarge?.copyWith(
        color: color,
        fontWeight: FontWeight.w700,
      ),
    );
    Widget child(_Block block) => _block(block, enabled, color);
    final content = <Widget>[
      if (!hideTitle && heading.isNotEmpty && type != 'expand') label(heading),
      if (metric)
        Text(
          type == 'total' ? _total(data) : '${data['value'] ?? ''}',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      if (body.isNotEmpty)
        Padding(padding: const EdgeInsets.only(top: 4), child: node.markdown),
      if (type == 'divider') const Divider(),
      if (type == 'progress' && data['value'] is num)
        _bar((data['value'] as num).toDouble(), color),
      if (items is List && type == 'bars') ..._bars(items, color, theme),
      if (items is List && type != 'bars')
        for (final item in items.whereType<String>())
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(item)),
      if (type == 'row' && nested.isNotEmpty)
        LayoutBuilder(
          builder: (context, size) {
            // Wrap into as many readable columns as fit the current text scale.
            final width = MediaQuery.textScalerOf(context).scale(116);
            final columns = ((size.maxWidth + 8) / (width + 8)).floor().clamp(
              1,
              nested.length,
            );
            return Wrap(
              spacing: 8,
              children: [
                for (final item in nested)
                  SizedBox(
                    width: (size.maxWidth + 8) / columns - 8,
                    child: child(item),
                  ),
              ],
            );
          },
        )
      else if (type == 'tabs' && nested.isNotEmpty)
        _BlockTabs(
          key: ObjectKey(node),
          nodes: nested,
          render: (item) => _block(item, enabled, color, hideTitle: true),
        )
      else
        for (final item in nested) child(item),
      for (final field in node.questions) _spacedInput(field, enabled, color),
    ];
    Widget result = stack(content);
    if (type == 'expand') {
      result = ExpansionTile(
        key: ObjectKey(node),
        maintainState: true,
        initiallyExpanded: data['open'] == true,
        tilePadding: EdgeInsets.zero,
        title: label(heading),
        children: [result],
      );
    } else if (metric ||
        type == 'card' ||
        type == 'callout' ||
        type == 'badge') {
      final badge = type == 'badge';
      result = Material(
        shape: RoundedRectangleBorder(
          side: BorderSide(color: color.withValues(alpha: .27)),
          borderRadius: BorderRadius.circular(badge ? 24 : 12),
        ),
        color: color.withValues(alpha: .10),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: badge ? 5 : 12,
          ),
          child: result,
        ),
      );
    }
    return Padding(padding: const EdgeInsets.only(top: 10), child: result);
  }

  String _total(Map<String, dynamic> data) {
    final selection = answers[data['source']];
    if (selection is! List) return '—';
    final amounts = data['amounts'];
    var display = selection.length.toString();
    if (amounts is Map) {
      // Align decimal places before summing to avoid binary floating-point
      // artifacts and preserve the precision supplied by the model.
      var sum = BigInt.zero;
      var scale = 0;
      final ten = BigInt.from(10);
      for (final item in selection) {
        final amount = amounts[item];
        if (amount is! num || !amount.isFinite) return '—';
        final parts = amount.toString().split('e');
        final decimal = parts.first.split('.');
        final places =
            (decimal.length == 2 ? decimal.last.length : 0) -
            (parts.length == 2 ? int.parse(parts.last) : 0);
        if (places > scale) {
          sum *= ten.pow(places - scale);
          scale = places;
        }
        sum += BigInt.parse(decimal.join()) * ten.pow(scale - places);
      }
      final digits = sum.abs().toString().padLeft(scale + 1, '0');
      final point = digits.length - scale;
      display =
          '${sum.isNegative ? '-' : ''}${digits.substring(0, point)}'
          '${scale == 0 ? '' : '.${digits.substring(point)}'}';
    }
    return '${_string(data['prefix'])}$display${_string(data['suffix'])}';
  }

  Widget _bar(double ratio, Color color) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: LinearProgressIndicator(
      value: ratio.clamp(0.0, 1.0),
      minHeight: 7,
      borderRadius: BorderRadius.circular(8),
      color: color,
      backgroundColor: color.withValues(alpha: .13),
    ),
  );

  Iterable<Widget> _bars(List items, Color color, ThemeData theme) sync* {
    final rows = items.whereType<Map>().where((e) => e['value'] is num);
    final maximum = rows.fold<num>(0, (v, e) {
      final n = (e['value'] as num).abs();
      return v > n ? v : n;
    });
    for (final row in rows) {
      final value = row['value'] as num;
      yield Row(
        children: [
          Expanded(child: Text(_string(row['label']))),
          Flexible(
            child: Text(
              _string(row['display'], '$value'),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      );
      yield _bar(
        maximum == 0 ? 0 : value.abs() / maximum,
        _tone(row['color'], theme.brightness == Brightness.dark, color),
      );
    }
  }
}

class _BlockTabs extends StatefulWidget {
  const _BlockTabs({required this.nodes, required this.render, super.key});
  final List<_Block> nodes;
  final Widget Function(_Block) render;
  @override
  State<_BlockTabs> createState() => _BlockTabsState();
}

class _BlockTabsState extends State<_BlockTabs> {
  int selected = 0;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 6,
        children: [
          for (final (index, node) in widget.nodes.indexed)
            ChoiceChip(
              label: Text(_string(node.data['title'], '${index + 1}')),
              selected: selected == index,
              onSelected: (_) => setState(() => selected = index),
            ),
        ],
      ),
      KeyedSubtree(
        key: ObjectKey(widget.nodes[selected]),
        child: widget.render(widget.nodes[selected]),
      ),
    ],
  );
}
