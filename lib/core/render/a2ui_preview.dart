import 'dart:convert';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/v0_9/basic_catalog.dart';
import 'package:flutter/material.dart';

import '../widgets/report_markdown.dart';

part 'a2ui_layout.dart';

Widget previewCommandOutput(String output, Widget fallback) {
  const marker = '\n\n```a2ui\n';
  final start = output.indexOf(marker);
  if (start < 0 ||
      start + marker.length > output.length - 4 ||
      !output.endsWith('\n```')) {
    return fallback;
  }
  final code = output.substring(start + marker.length, output.length - 4);
  return A2uiPreview(code: code, fallback: Text(output.substring(0, start)));
}

/// Compile the supported card fields into a local, native A2UI surface.
class A2uiPreview extends StatefulWidget {
  const A2uiPreview({
    required this.code,
    required this.fallback,
    this.onIntent,
    this.onSubmit,
    this.card,
    this.messages,
    super.key,
  });
  final String code;
  final Map<String, dynamic>? card;
  final List<dynamic>? messages;
  final Future<void> Function(Map<String, Object> answers)? onSubmit;
  final Widget fallback;
  final Future<void> Function(String prompt)? onIntent;

  @override
  State<A2uiPreview> createState() => _A2uiPreviewState();
}

class _A2uiPreviewState extends State<A2uiPreview> {
  MessageProcessor<ComponentImplementation>? processor;
  SurfaceModel<ComponentImplementation>? surface;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(A2uiPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code ||
        oldWidget.card != widget.card ||
        oldWidget.messages != widget.messages) {
      processor?.dispose();
      processor = null;
      surface = null;
      answers.clear();
      submitted = false;
      load();
    }
  }

  List<_CardQuestion> questions = [];
  List<_CardQuestion> rootQuestions = [];
  List<_CardSection> sections = [];
  late String title;
  late Map<String, dynamic> spec;
  List<_Block> blocks = const [];
  final answers = <String, Object>{};
  bool sending = false;
  bool submitted = false;

  Future<void> submit() async {
    final deliver = widget.onIntent;
    if (sending || submitted || (deliver == null && widget.onSubmit == null)) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => sending = true);
    try {
      final structured = widget.onSubmit;
      if (structured != null) {
        await structured(Map.unmodifiable(answers));
      } else {
        final lines = [
          title,
          for (final question in questions)
            '${question.label}: ${answers[question.label] is List ? (answers[question.label] as List).join(', ') : answers[question.label] ?? ''}',
        ];
        await deliver!(lines.join('\n'));
      }
      if (mounted) setState(() => submitted = true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not submit answers.')),
        );
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  void load() {
    try {
      final card = widget.card ?? _readCard(jsonDecode(widget.code));
      if (card == null) return;
      final heading = card['title'];
      final body = card['body'] ?? '';
      if (!_validLabel(heading) || body is! String) return;
      final parsed = _parseQuestions(card);
      if (parsed == null) return;
      final parsedSections = _parseSections(card, parsed);
      if (parsedSections == null) return;
      final labels = {
        ...parsed,
        ...parsedSections.expand((s) => s.questions),
      }.map((q) => q.label).toSet();
      spec = card;
      blocks = _Block.parse(card['blocks'], labels);
      title = heading as String;
      sections = parsedSections;
      rootQuestions = parsed;
      questions = [
        ...parsed,
        for (final section in sections) ...section.questions,
        for (final block in blocks) ...block.allQuestions,
      ];
      for (final question in questions) {
        if (question.initial != null) {
          answers[question.label] = question.initial!;
        }
      }
      final engine = MessageProcessor<ComponentImplementation>(
        catalogs: [basicCatalog()],
      );
      processor = engine;
      engine.model.onSurfaceCreated.subscribe((created) => surface = created);
      const id = 'ares-card';
      engine.processMessages(
        widget.messages ??
            [
              {
                'version': 'v0.9',
                'createSurface': {
                  'surfaceId': id,
                  'catalogId': BasicCatalog.v0_9Id,
                },
              },
              {
                'version': 'v0.9',
                'updateComponents': {
                  'surfaceId': id,
                  'components': [
                    {
                      'id': 'root',
                      'component': 'Column',
                      'children': ['title', if (body.isNotEmpty) 'detail'],
                    },
                    {
                      'id': 'title',
                      'component': 'Text',
                      'text': title,
                      'variant': 'h4',
                    },
                    if (body.isNotEmpty)
                      {'id': 'detail', 'component': 'Text', 'text': body},
                  ],
                },
              },
            ],
      );
    } on FormatException {
      surface = null;
    }
  }

  // Keep the original gateway fixture readable alongside compact model output.
  Map<String, dynamic>? _readCard(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data case [
      {
        'version': 'v0.9',
        'createSurface': {
          'surfaceId': 'reminder-preview',
          'catalogId': BasicCatalog.v0_9Id,
        },
      },
      {
        'version': 'v0.9',
        'updateComponents': {
          'surfaceId': 'reminder-preview',
          'components': [
            {'id': 'root', 'component': 'Card', 'child': 'body'},
            {
              'id': 'body',
              'component': 'Column',
              'children': ['title', 'detail'],
            },
            {
              'id': 'title',
              'component': 'Text',
              'text': final String title,
              'variant': 'h4',
            },
            {'id': 'detail', 'component': 'Text', 'text': final String detail},
          ],
        },
      },
    ]) {
      return {'title': title, 'body': detail};
    }
    return null;
  }

  @override
  void dispose() {
    processor?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = surface;
    if (model == null) return widget.fallback;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final accent = _tone(
      spec['color'],
      dark,
      dark ? const Color(0xffb8cce3) : const Color(0xff385877),
    );
    final enabled =
        (widget.onIntent != null || widget.onSubmit != null) &&
        !sending &&
        !submitted;
    return Card(
      elevation: 5,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      shadowColor: colors.shadow,
      color: Color.alphaBlend(
        accent.withValues(alpha: dark ? .085 : .055),
        colors.surface,
      ),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: Color.alphaBlend(
            accent.withValues(alpha: .45),
            colors.surface,
          ),
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            A2uiMarkdown(
              builder: (_, text, style) =>
                  ReportMarkdown(text: text, style: style, openLinks: true),
              child: A2uiSurface(surface: model),
            ),
            if (questions.isNotEmpty || sections.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Divider(height: 1),
              ),
            for (final block in blocks) _block(block, enabled, accent),
            for (final question in rootQuestions)
              _spacedInput(question, enabled, accent),
            for (final section in sections) ...[
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(
                  section.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (section.body.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(section.body),
                ),
              for (final item in section.items)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(item),
                ),
              for (final question in section.questions)
                _spacedInput(question, enabled, accent),
            ],
            if (questions.isNotEmpty &&
                (widget.onIntent != null || widget.onSubmit != null)) ...[
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: dark ? Colors.black : Colors.white,
                  ),
                  onPressed:
                      enabled &&
                          questions.every(
                            (q) => !q.required || _hasAnswer(answers[q.label]),
                          )
                      ? submit
                      : null,
                  child: Text(
                    submitted
                        ? 'Submitted'
                        : sending
                        ? 'Submitting…'
                        : _string(spec['submitLabel'], 'Submit answers'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<String?> _pickValue(String type, Object? value) async {
    if (type == 'date') {
      final selected = await showDatePicker(
        context: context,
        initialDate: _dateValue(value) ?? DateTime.now(),
        firstDate: DateTime(1),
        lastDate: DateTime(9999, 12, 31),
      );
      return selected?.toIso8601String().split('T').first;
    }
    final selected = await showTimePicker(
      context: context,
      initialTime: _timeValue(value) ?? TimeOfDay.now(),
    );
    if (selected == null) return null;
    return '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
  }

  Widget _spacedInput(_CardQuestion question, bool enabled, Color accent) =>
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: _input(question, enabled, accent),
      );

  Widget _input(_CardQuestion question, bool enabled, Color accent) {
    final label = question.label;
    final value = answers[label];
    void answer(Object? next) => setState(() {
      if (next == null) {
        answers.remove(label);
      } else {
        answers[label] = next;
      }
    });
    void selectOption(String option, bool selected) {
      final selectedValues = {...(value as List<String>? ?? const <String>[])};
      if (selected) {
        selectedValues.add(option);
      } else {
        selectedValues.remove(option);
      }
      answer(question.options.where(selectedValues.contains).toList());
    }

    final checked = value is List ? value.toSet() : const <Object>{};
    final input = switch (question.type) {
      'checklist' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (question.options.length > 1)
            TextButton(
              onPressed: !enabled
                  ? null
                  : () => answer(
                      value is List && value.length == question.options.length
                          ? <String>[]
                          : question.options.toList(),
                    ),
              child: Text(
                value is List && value.length == question.options.length
                    ? 'Deselect all'
                    : 'Select all',
              ),
            ),
          for (final option in question.options)
            CheckboxListTile(
              title: Text(option),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: checked.contains(option),
              onChanged: enabled
                  ? (selected) => selectOption(option, selected == true)
                  : null,
            ),
        ],
      ),
      'text' || 'multiline' || 'number' => TextFormField(
        enabled: enabled,
        initialValue: value as String?,
        decoration: InputDecoration(border: const OutlineInputBorder()),
        minLines: question.type == 'multiline' ? 3 : 1,
        maxLines: question.type == 'multiline' ? null : 1,
        keyboardType: question.type == 'number'
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : question.type == 'multiline'
            ? TextInputType.multiline
            : TextInputType.text,
        onChanged: answer,
      ),
      'date' || 'time' => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
        onPressed: enabled
            ? () async {
                final selected = await _pickValue(question.type, value);
                if (mounted &&
                    enabled &&
                    !sending &&
                    !submitted &&
                    selected != null) {
                  answer(selected);
                }
              }
            : null,
        icon: Icon(
          question.type == 'date'
              ? Icons.calendar_today_outlined
              : Icons.schedule,
        ),
        label: Text(
          question.type == 'date'
              ? (_dateValue(value) == null
                    ? 'Choose date'
                    : MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(_dateValue(value)!))
              : (_timeValue(value)?.format(context) ?? 'Choose time'),
        ),
      ),
      'dropdown' => InputDecorator(
        decoration: InputDecoration(border: const OutlineInputBorder()),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: value as String?,
            isExpanded: true,
            itemHeight: null,
            items: [
              for (final option in question.options)
                DropdownMenuItem(
                  value: option,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(option),
                  ),
                ),
            ],
            onChanged: enabled ? answer : null,
          ),
        ),
      ),
      'toggle' => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value as bool? ?? false,
        onChanged: enabled ? answer : null,
      ),
      _ => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final option in question.options)
            if (question.type == 'multi')
              FilterChip(
                label: Text(option, softWrap: true),
                selected: checked.contains(option),
                onSelected: enabled
                    ? (selected) => selectOption(option, selected)
                    : null,
              )
            else
              ChoiceChip(
                label: Text(option, softWrap: true),
                selected: value == option,
                onSelected: enabled
                    ? (selected) => answer(selected ? option : null)
                    : null,
              ),
        ],
      ),
    };
    return KeyedSubtree(
      key: ValueKey((widget.code, label)),
      child: question.type == 'toggle'
          ? input
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(color: accent, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                input,
              ],
            ),
    );
  }
}

DateTime? _dateValue(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    return null;
  }
  final date = DateTime.tryParse(value);
  return date != null &&
          date.year > 0 &&
          date.toIso8601String().startsWith('${value}T')
      ? date
      : null;
}

TimeOfDay? _timeValue(Object? value) {
  if (value is! String) return null;
  final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(value);
  if (match == null) return null;
  return TimeOfDay(hour: int.parse(match[1]!), minute: int.parse(match[2]!));
}

bool _hasAnswer(Object? value) => switch (value) {
  String text => text.trim().isNotEmpty,
  List selections => selections.isNotEmpty,
  _ => value != null,
};

bool _validLabel(Object? value) => value is String && value.trim().isNotEmpty;

class _CardQuestion {
  const _CardQuestion(
    this.label,
    this.type,
    this.options,
    this.initial,
    this.required,
  );
  final String label;
  final String type;
  final List<String> options;
  final Object? initial;
  final bool required;
}

class _CardSection {
  const _CardSection(this.title, this.body, this.items, this.questions);

  final String title;
  final String body;
  final List<String> items;
  final List<_CardQuestion> questions;
}

List<_CardSection>? _parseSections(
  Map<String, dynamic> card,
  List<_CardQuestion> rootQuestions,
) {
  final specs = card['sections'] ?? const [];
  if (specs is! List) return null;
  final seen = {for (final question in rootQuestions) question.label};
  final result = <_CardSection>[];
  for (final spec in specs) {
    if (spec is! Map<String, dynamic>) return null;
    final title = spec['title'];
    final body = spec['body'] ?? '';
    final items = spec['items'] ?? const [];
    if (!_validLabel(title) ||
        body is! String ||
        items is! List ||
        items.any((item) => item is! String || item.trim().isEmpty)) {
      return null;
    }
    final questions = _parseQuestions({'questions': spec['questions']});
    if (questions == null ||
        questions.any((question) => !seen.add(question.label))) {
      return null;
    }
    result.add(
      _CardSection(title as String, body, items.cast<String>(), questions),
    );
  }
  return result;
}

List<_CardQuestion>? _parseQuestions(Map<String, dynamic> card) {
  final fields = card['fields'] ?? const <String, dynamic>{};
  final buttons = card['buttons'] ?? const [];
  final rows = card['questions'] ?? const [];
  if (fields is! Map<String, dynamic> || buttons is! List || rows is! List) {
    return null;
  }
  final specs = [
    ...rows,
    for (final entry in fields.entries)
      {
        'label': entry.key,
        'type': 'text',
        'value': entry.value,
        'required': false,
      },
    if (buttons.isNotEmpty)
      {'label': 'Action', 'type': 'choice', 'options': buttons},
  ];
  final result = <_CardQuestion>[];
  final seen = <String>{};
  for (final spec in specs) {
    if (spec is! Map<String, dynamic>) return null;
    final label = spec['label'];
    final type = spec['type'];
    if (!_validLabel(label) || !seen.add(label as String)) return null;
    final options = spec['options'] ?? const [];
    if (options is! List ||
        options.any((option) => !_validLabel(option)) ||
        options.toSet().length != options.length) {
      return null;
    }
    final choices = options.cast<String>();
    final value = spec['value'];
    final initial = switch (type) {
      'text' || 'multiline' || 'number' => value is String ? value : null,
      'date' => _dateValue(value) != null ? value : null,
      'time' => _timeValue(value) != null ? value : null,
      'toggle' => value is bool ? value : false,
      'choice' || 'dropdown' => choices.contains(value) ? value : null,
      'multi' || 'checklist' =>
        value is List ? choices.where(value.contains).toList() : <String>[],
      _ => null,
    };
    if (!const {
          'text',
          'multiline',
          'number',
          'date',
          'time',
          'toggle',
          'choice',
          'dropdown',
          'multi',
          'checklist',
        }.contains(type) ||
        (const {'choice', 'dropdown', 'multi', 'checklist'}.contains(type) &&
            choices.isEmpty)) {
      return null;
    }
    result.add(
      _CardQuestion(
        label,
        type as String,
        choices,
        initial,
        spec['required'] != false,
      ),
    );
  }
  return result;
}
