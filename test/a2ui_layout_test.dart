import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/a2ui_preview.dart';

Finder _text(String value) => find.text(value, findRichText: true);

Future<void> _showCard(
  WidgetTester tester,
  Map<String, dynamic> card, {
  Future<void> Function(Map<String, Object>)? onSubmit,
  Future<void> Function(String)? onIntent,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: A2uiPreview(
                code: '',
                card: card,
                fallback: const Text('Invalid card'),
                onSubmit: onSubmit,
                onIntent: onIntent,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders nested blocks and switches tabs and expanded details', (
    tester,
  ) async {
    await _showCard(tester, {
      'title': 'Weekly report',
      'blocks': [
        {
          'type': 'row',
          'children': [
            {'type': 'metric', 'label': 'Revenue', 'value': '₹1,200'},
            {'type': 'metric', 'label': 'Orders', 'value': '18'},
          ],
        },
        {
          'type': 'card',
          'title': 'Review',
          'children': [
            {
              'type': 'column',
              'children': [
                {
                  'type': 'callout',
                  'title': 'Attention',
                  'body': 'Two invoices need review',
                },
              ],
            },
          ],
        },
        {
          'type': 'bars',
          'items': [
            {'label': 'North', 'value': 75},
            {'label': 'South', 'value': 25},
          ],
        },
        {'type': 'progress', 'value': 0.65},
        {
          'type': 'expand',
          'title': 'More details',
          'children': [
            {'type': 'metric', 'label': 'Tax', 'value': '₹40'},
          ],
        },
        {
          'type': 'tabs',
          'children': [
            {
              'title': 'This week',
              'children': [
                {'type': 'callout', 'title': 'Current', 'body': 'Current data'},
              ],
            },
            {
              'title': 'Last week',
              'children': [
                {
                  'type': 'callout',
                  'title': 'Previous',
                  'body': 'Previous data',
                },
              ],
            },
          ],
        },
      ],
    });

    expect(_text('Invalid card'), findsNothing);
    for (final label in [
      'Weekly report',
      'Revenue',
      '₹1,200',
      'Orders',
      '18',
      'Review',
      'Attention',
      'Two invoices need review',
      'North',
      'South',
      'Current data',
    ]) {
      expect(_text(label), findsOneWidget, reason: label);
    }
    expect(
      tester
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .any((indicator) => indicator.value == 0.65),
      isTrue,
    );
    expect(_text('Tax'), findsNothing);
    await _tap(tester, _text('More details'));
    expect(_text('Tax'), findsOneWidget);
    await _tap(tester, _text('More details'));
    expect(_text('Tax'), findsNothing);

    await _tap(tester, _text('Last week'));
    expect(_text('Previous data'), findsOneWidget);
    expect(_text('Current data'), findsNothing);
    await _tap(tester, _text('This week'));
    expect(_text('Current data'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'checklist updates total and submits all block answers together',
    (tester) async {
      final submissions = <Map<String, Object>>[];
      final intents = <String>[];
      await _showCard(
        tester,
        {
          'title': 'Order review',
          'blocks': [
            {
              'type': 'card',
              'title': 'Items',
              'questions': [
                {
                  'label': 'Lunch',
                  'type': 'checklist',
                  'options': ['Tea', 'Meal'],
                },
              ],
              'children': [
                {
                  'type': 'total',
                  'source': 'Lunch',
                  'amounts': {'Tea': 12, 'Meal': 38},
                  'prefix': '₹',
                },
              ],
            },
            {
              'type': 'callout',
              'title': 'Decision',
              'body': 'Confirm the order',
              'questions': [
                {
                  'label': 'Approval',
                  'type': 'choice',
                  'options': ['Approve', 'Hold'],
                },
              ],
            },
          ],
          'questions': [
            {'label': 'Notes', 'type': 'multiline', 'required': false},
          ],
        },
        onSubmit: (answers) async => submissions.add(answers),
        onIntent: (intent) async => intents.add(intent),
      );

      final submit = _text('Submit answers');
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(find.textContaining('₹0', findRichText: true), findsOneWidget);
      await _tap(tester, _text('Tea'));
      expect(find.textContaining('₹12', findRichText: true), findsOneWidget);
      await _tap(tester, _text('Meal'));
      expect(find.textContaining('₹50', findRichText: true), findsOneWidget);
      await _tap(tester, _text('Tea'));
      expect(find.textContaining('₹38', findRichText: true), findsOneWidget);
      await _tap(tester, _text('Approve'));
      await tester.enterText(find.byType(TextFormField), 'Deliver tomorrow');
      await tester.pumpAndSettle();
      expect(submissions, isEmpty);
      expect(intents, isEmpty);
      await _tap(tester, submit);
      expect(submissions, [
        {
          'Lunch': ['Meal'],
          'Approval': 'Approve',
          'Notes': 'Deliver tomorrow',
        },
      ]);
      expect(intents, isEmpty);
      expect(_text('Submitted'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('totals retain decimal precision and small fractions', (
    tester,
  ) async {
    await _showCard(tester, {
      'title': 'Decimal totals',
      'blocks': [
        {
          'type': 'total',
          'source': 'Amounts',
          'amounts': {'First': 0.1, 'Second': 0.2, 'Small': 0.0001},
          'prefix': '₹',
        },
        {
          'type': 'card',
          'title': 'Select amounts',
          'questions': [
            {
              'label': 'Amounts',
              'type': 'checklist',
              'options': ['First', 'Second', 'Small'],
            },
          ],
        },
      ],
    }, onSubmit: (answers) async {});

    await _tap(tester, _text('First'));
    await _tap(tester, _text('Second'));
    expect(_text('₹0.3'), findsOneWidget);
    await _tap(tester, _text('Small'));
    expect(_text('₹0.3001'), findsOneWidget);
    await _tap(tester, _text('First'));
    await _tap(tester, _text('Second'));
    expect(_text('₹0.0001'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nested answers are included in a single text intent', (
    tester,
  ) async {
    final intents = <String>[];
    await _showCard(tester, {
      'title': 'Review',
      'blocks': [
        {
          'type': 'column',
          'children': [
            {
              'type': 'card',
              'title': 'Decision',
              'questions': [
                {
                  'label': 'Choice',
                  'type': 'choice',
                  'options': ['Yes', 'No'],
                },
              ],
            },
          ],
        },
        {
          'type': 'callout',
          'title': 'Comment',
          'body': 'Add a note',
          'questions': [
            {'label': 'Reason', 'type': 'text'},
          ],
        },
      ],
    }, onIntent: (intent) async => intents.add(intent));
    await _tap(tester, _text('Yes'));
    await tester.enterText(find.byType(TextFormField), 'Reviewed');
    await tester.pumpAndSettle();
    expect(intents, isEmpty);
    await _tap(tester, _text('Submit answers'));
    expect(intents, hasLength(1));
    expect(
      intents.single.split('\n'),
      containsAll(['Review', 'Choice: Yes', 'Reason: Reviewed']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('long Unicode multiline questions and options remain usable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const label =
        'ಪಾವತಿ ಪರಿಶೀಲನೆ — Payment review\nSelect the transactions to include';
    const option =
        '₹1,250 — Bengaluru ಸಾರಿಗೆ — यातायात\nMonthly travel reimbursement';
    final submissions = <Map<String, Object>>[];
    await _showCard(
      tester,
      {
        'title': 'ಪಾವತಿ — Payment review',
        'blocks': [
          {
            'type': 'card',
            'title': 'Transactions',
            'questions': [
              {
                'label': label,
                'type': 'checklist',
                'options': [option, 'Other transaction'],
              },
            ],
          },
        ],
      },
      onSubmit: (answers) async => submissions.add(answers),
      textScale: 1.6,
    );
    expect(_text('Invalid card'), findsNothing);
    expect(_text(label), findsOneWidget);
    expect(_text(option), findsOneWidget);
    await _tap(tester, _text(option));
    await _tap(tester, _text('Submit answers'));
    expect(submissions, [
      {
        label: [option],
      },
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejects duplicate question labels across nested blocks', (
    tester,
  ) async {
    await _showCard(tester, {
      'title': 'Review',
      'questions': [
        {'label': 'Decision', 'type': 'text'},
      ],
      'blocks': [
        {
          'type': 'card',
          'title': 'Nested',
          'questions': [
            {'label': 'Decision', 'type': 'text'},
          ],
        },
      ],
    });
    expect(_text('Invalid card'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
