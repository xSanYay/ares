import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/streaming_scroll_physics.dart';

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
              builder: (_, height, _) => ListView(
                reverse: true,
                controller: scroll,
                physics: const StreamingScrollPhysics(preserveReading: true),
                children: [
                  SizedBox(height: height),
                  const SizedBox(key: marker, height: 80),
                  const SizedBox(height: 500),
                ],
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

    scroll.jumpTo(0);
    await tester.pump();
    growth.value += 40;
    await tester.pump();
    expect(scroll.offset, 0);
  });
}
