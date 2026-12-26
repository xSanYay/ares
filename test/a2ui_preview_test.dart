import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/a2ui_preview.dart';
import 'package:hermes_android/core/render/a2ui_report.dart';
import 'package:hermes_android/core/widgets/markdown_code_block.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';

Map<String, dynamic> _formWire(int rowId, String title) => {
  'format': 'ares-form.v1',
  'row_id': rowId,
  'card': {'title': title},
  'messages': [
    {'version': 'v0.9', 'marker': title},
  ],
};

void main() {
  const scheduled =
      '## Mail review\n\n'
      '```a2ui\n'
      '{"title":"Inbox","sections":[{"title":"Promotions","questions":[{"label":"Cleanup","type":"choice","options":["Keep","Archive"]}]}]}\n'
      '```\n\n'
      '⚠️ File-mutation verifier: 1 file edit failed.';

  testWidgets('scheduled report renders a card and keeps its warning', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: A2uiReport(
              text: scheduled,
              style: const TextStyle(),
              onIntent: (prompt) async => sent.add(prompt),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(MarkdownCodeBlock), findsNothing);
    expect(find.text('Promotions'), findsOneWidget);
    expect(find.textContaining('File-mutation verifier'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Submit answers'));
    await tester.tap(find.text('Submit answers'));
    await tester.pumpAndSettle();
    expect(sent, ['Inbox\nCleanup: Keep']);
  });

  test('scheduled mirror keeps the typed attachment with its own row', () {
    final note = ngSystemItemFor('mirror', {
      'role': 'user',
      'content': '[Cron delivery: Mail digest]\n$scheduled',
      'a2ui_text': '## Mail review',
      'a2ui': {
        'format': 'ares-form.v1',
        'row_id': 42,
        'card': {'title': 'Inbox'},
        'messages': <Object>[],
      },
    });
    expect(note?.kind, NgSystemKind.cron);
    expect(note?.mirroredDelivery, isTrue);
    expect(note?.body, '## Mail review');
    expect(note?.a2uiCard?.rowId, 42);
  });

  test('multipart cards and cron mirrors preserve the wire order', () {
    final wire = <String, dynamic>{
      'format': 'ares-surfaces.v1',
      'row_id': 42,
      'parts': [
        'Opening',
        _formWire(42, 'Inbox'),
        'Between',
        _formWire(42, 'Follow up'),
        'Closing',
      ],
    };

    List<Object?> titles(NgA2uiCard group) => [
      for (final part in group.parts)
        if (part is NgA2uiCard) part.card['title'] else part,
    ];

    final group = NgA2uiCard.fromWire(wire)!;
    expect(group.rowId, 42);
    expect(titles(group), [
      'Opening',
      'Inbox',
      'Between',
      'Follow up',
      'Closing',
    ]);
    final forms = group.parts.whereType<NgA2uiCard>().toList();
    expect(forms.map((form) => form.rowId), [42, 42]);
    expect(forms.last.messages, [
      {'version': 'v0.9', 'marker': 'Follow up'},
    ]);

    final note = ngSystemItemFor('mirror', {
      'role': 'user',
      'content': '[Cron delivery: Mail digest]\nOpening\nBetween\nClosing',
      'a2ui_text': 'Opening\nBetween\nClosing',
      'a2ui': wire,
    });
    expect(note?.kind, NgSystemKind.cron);
    expect(note?.mirroredDelivery, isTrue);
    expect(note?.body, 'Opening\nBetween\nClosing');
    expect(titles(note!.a2uiCard!), titles(group));
  });

  test('a multipart row mismatch falls back to the complete cron text', () {
    final wire = <String, dynamic>{
      'format': 'ares-surfaces.v1',
      'row_id': 42,
      'parts': ['Opening', _formWire(42, 'Inbox'), _formWire(43, 'Other row')],
    };
    expect(NgA2uiCard.fromWire(wire), isNull);
    final note = ngSystemItemFor('mirror', {
      'role': 'user',
      'content': '[Cron delivery: Mail digest]\nOpening\nComplete fallback',
      'a2ui_text': 'Opening',
      'a2ui': wire,
    });
    expect(note?.kind, NgSystemKind.cron);
    expect(note?.a2uiCard, isNull);
    expect(note?.body, 'Opening\nComplete fallback');
  });

  testWidgets('card body renders Markdown lists and tables', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A2uiPreview(
            code: '',
            fallback: const Text('fallback'),
            card: {
              'title': 'Comparison',
              'body':
                  '## Details\n\n- **First choice**\n\n'
                  '| Option | Score |\n| --- | --- |\n| A | 9 |',
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Details', findRichText: true), findsOneWidget);
    expect(find.text('First choice', findRichText: true), findsOneWidget);
    expect(find.byType(Table), findsOneWidget);
    expect(find.textContaining('**First choice**'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('typed server card submits structured multiple selections', (
    tester,
  ) async {
    final submissions = <Map<String, Object>>[];
    final card = <String, dynamic>{
      'title': 'Review transactions',
      'questions': [
        {
          'label': 'Transactions',
          'type': 'checklist',
          'options': ['First', 'Second', 'Third'],
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A2uiPreview(
            code: '',
            card: card,
            fallback: const Text('fallback'),
            onSubmit: (answers) async => submissions.add(answers),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Review transactions', findRichText: true),
      findsOneWidget,
    );
    await tester.tap(find.text('First'));
    await tester.pump();
    await tester.tap(find.text('Third'));
    await tester.pumpAndSettle();
    expect(submissions, isEmpty);
    await tester.ensureVisible(find.text('Submit answers'));
    await tester.tap(find.text('Submit answers'));
    await tester.pumpAndSettle();
    expect(submissions, [
      {
        'Transactions': ['First', 'Third'],
      },
    ]);
    expect(find.text('Submitted'), findsOneWidget);
  });

  testWidgets('section details and selectable rows precede their own actions', (
    tester,
  ) async {
    final messages = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: A2uiPreview(
              code: jsonEncode({
                'title': 'TEST — no actions',
                'sections': [
                  {
                    'title': 'Transactions',
                    'questions': [
                      {
                        'label': 'Selected rows',
                        'type': 'checklist',
                        'options': ['T01 · Sunday · YES Bank · ₹35 · BMTC'],
                        'required': false,
                      },
                      {
                        'label': 'Spendwise',
                        'type': 'choice',
                        'options': [
                          'Add all',
                          'Add selected only',
                          'Skip Spendwise',
                        ],
                      },
                    ],
                  },
                  {
                    'title': 'Jobs',
                    'items': ['Testsigma — Backend Engineer'],
                    'questions': [
                      {
                        'label': 'Job tracker',
                        'type': 'choice',
                        'options': ['Add to tracker', 'Skip jobs'],
                      },
                    ],
                  },
                  {
                    'title': 'Investments',
                    'items': ['Vanguard — dividend received'],
                  },
                ],
              }),
              fallback: const Text('fallback'),
              onIntent: (message) async => messages.add(message),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(
      y('Transactions'),
      lessThan(y('T01 · Sunday · YES Bank · ₹35 · BMTC')),
    );
    expect(
      y('T01 · Sunday · YES Bank · ₹35 · BMTC'),
      lessThan(y('Add selected only')),
    );
    expect(y('Add selected only'), lessThan(y('Jobs')));
    expect(y('Testsigma — Backend Engineer'), lessThan(y('Add to tracker')));
    expect(y('Add to tracker'), lessThan(y('Investments')));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Add selected only'));
    await tester.tap(find.text('Skip jobs'));
    await tester.pumpAndSettle();
    expect(messages, isEmpty);
    await tester.ensureVisible(find.text('Submit answers'));
    await tester.tap(find.text('Submit answers'));
    await tester.pumpAndSettle();
    expect(messages, [
      'TEST — no actions\nSelected rows: T01 · Sunday · YES Bank · ₹35 · BMTC\nSpendwise: Add selected only\nJob tracker: Skip jobs',
    ]);
    expect(find.text('Submitted'), findsOneWidget);
  });

  testWidgets('rejects duplicate question labels across sections', (
    tester,
  ) async {
    final section = {
      'title': 'Section',
      'questions': [
        {'label': 'Decision', 'type': 'text'},
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: A2uiPreview(
          code: jsonEncode({
            'title': 'Duplicate',
            'sections': [section, section],
          }),
          fallback: const Text('fallback'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('fallback'), findsOneWidget);
  });
  testWidgets('compact card sends edited fields with the selected action', (
    tester,
  ) async {
    final messages = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A2uiPreview(
            code: jsonEncode({
              'title': 'Follow up',
              'body': 'Review the reminder',
              'fields': {'Date': 'Monday', 'Note': 'Call supplier'},
              'buttons': ['Save', 'Cancel'],
            }),
            fallback: const Text('fallback'),
            onIntent: (message) async => messages.add(message),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    await tester.enterText(find.byType(TextField).first, 'Tuesday');
    await tester.enterText(find.byType(TextField).last, 'Email supplier');
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(messages, isEmpty);
    await tester.ensureVisible(find.text('Submit answers'));
    await tester.tap(find.text('Submit answers'));
    await tester.pumpAndSettle();
    expect(messages, [
      'Follow up\nDate: Tuesday\nNote: Email supplier\nAction: Save',
    ]);
  });

  testWidgets('Hermes preview and invalid fallback', (tester) async {
    const output =
        r'''Sample reminders — Tomorrow at 9:00 AM · Follow up with the supplier

```a2ui
[{"version": "v0.9", "createSurface": {"surfaceId": "reminder-preview", "catalogId": "https://a2ui.org/specification/v0_9/catalogs/basic/catalog.json"}}, {"version": "v0.9", "updateComponents": {"surfaceId": "reminder-preview", "components": [{"id": "root", "component": "Card", "child": "body"}, {"id": "body", "component": "Column", "children": ["title", "detail"]}, {"id": "title", "component": "Text", "text": "Sample reminders", "variant": "h4"}, {"id": "detail", "component": "Text", "text": "Tomorrow at 9:00 AM · Follow up with the supplier"}]}}]
```''';
    Future<void> show(String text) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: previewCommandOutput(text, const Text('fallback')),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(output);
    expect(find.text('Sample reminders', findRichText: true), findsOneWidget);
    await show(output.replaceFirst('Column', 'Button'));
    expect(find.text(output.split('\n').first), findsOneWidget);
    await show('plain');
    expect(find.text('fallback'), findsOneWidget);
  });
}
