import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/streaming_transcript_list.dart';

void main() {
  testWidgets('streaming growth stays below the reading position', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final growth = ValueNotifier<double>(300);
    addTearDown(growth.dispose);
    const marker = ValueKey('reading position');

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            height: 300,
            child: ValueListenableBuilder<double>(
              valueListenable: growth,
              builder: (_, height, _) => StreamingTranscriptList(
                controller: scroll,
                padding: EdgeInsets.zero,
                preserveReading: () =>
                    !scroll.position.isScrollingNotifier.value,
                firstReadingIndex: 1,
                itemCount: 4,
                findChildIndexCallback: (key) => switch (key) {
                  ValueKey(value: 'status') => 0,
                  ValueKey(value: 'streaming') => 1,
                  final key when key == marker => 2,
                  _ => null,
                },
                itemBuilder: (_, index) => switch (index) {
                  0 => const SizedBox(key: ValueKey('status'), height: 24),
                  1 => SizedBox(
                    key: const ValueKey('streaming'),
                    height: height,
                  ),
                  2 => const SizedBox(key: marker, height: 80),
                  _ => const SizedBox(height: 500),
                },
              ),
            ),
          ),
        ),
      ),
    );

    scroll.jumpTo(190);
    await tester.pump();
    final position = tester.getTopLeft(find.byKey(marker));
    growth.value += 60;
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(marker)), position);

    growth.value = 200;
    await tester.pump();
    scroll.jumpTo(0);
    await tester.pump();
    final previousBottom = tester.getTopLeft(find.byKey(marker));
    growth.value += 40;
    await tester.pump();
    expect(scroll.offset, closeTo(40, 0.01));
    expect(tester.getTopLeft(find.byKey(marker)), previousBottom);

    // New chunks must not add a programmatic scroll while a finger is down.
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(marker)),
    );
    await gesture.moveBy(const Offset(0, 55));
    await tester.pump();
    final draggedOffset = scroll.offset;
    growth.value += 30;
    await tester.pump();
    expect(scroll.offset, draggedOffset);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
