import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/home_widget.dart';
import 'package:hermes_android/nextgen/ui/home_widget_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'saves independent widget colors through Android',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const channel = MethodChannel('com.hermesagent.ares/home_widget');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: HomeWidgetSettings(prefs: prefs)),
        ),
      );
      await tester.tap(find.text('Home screen widget'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Match phone'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terracotta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Violet').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'saveTheme');
      expect(calls.single.arguments, {'mode': 'dark', 'accent': 'violet'});
      expect(prefs.getString(AresHomeWidget.modeKey), 'dark');
      expect(prefs.getString(AresHomeWidget.accentKey), 'violet');
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    skip: !const bool.fromEnvironment('ARES_PRIVATE_UPDATES'),
  );
}
