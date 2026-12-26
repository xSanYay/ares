import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef AndroidWidgetTarget = ({
  String connection,
  String? profile,
  String session,
});

/// Bridges Android launcher actions into the Flutter navigation lifecycle.
class AndroidLaunchIntentService {
  static const channelName = 'com.hermesagent.hermes_android/launch';
  static const _quickChatAction = 'quickChat';

  final MethodChannel _channel;
  final ValueNotifier<bool> pendingQuickChat = ValueNotifier(false);
  final ValueNotifier<DateTime?> pendingVolumeVoice = ValueNotifier(null);
  final pendingWidgetTarget = ValueNotifier<AndroidWidgetTarget?>(null);
  bool _initialized = false;

  AndroidLaunchIntentService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      _publish(await _channel.invokeMethod<String>('getInitialLaunchAction'));
      _widgetTarget(
        await _channel.invokeMethod<Object?>('getInitialWidgetTarget'),
      );
    } on MissingPluginException {
      // Non-Android builds do not provide launcher shortcuts.
    } on PlatformException {
      // A launcher failure must never prevent the app from opening normally.
    }
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method == 'widgetTarget') {
      _widgetTarget(call.arguments);
    } else if (call.method == 'launchAction') {
      _publish(call.arguments as String?);
    }
  }

  void _widgetTarget(Object? raw) {
    if (raw is! Map ||
        raw['connection'] is! String ||
        raw['session'] is! String ||
        raw['profile'] is! String)
      return;
    final connection = raw['connection'] as String;
    final session = raw['session'] as String;
    final profile = raw['profile'] as String;
    if (connection.isEmpty ||
        !RegExp(r'^[A-Za-z0-9._-]{1,128}$').hasMatch(session) ||
        (profile.isNotEmpty &&
            !RegExp(r'^[A-Za-z0-9._-]{1,80}$').hasMatch(profile)))
      return;
    pendingWidgetTarget.value = (
      connection: connection,
      profile: profile.isEmpty ? null : profile,
      session: session,
    );
  }

  void _publish(String? action) {
    if (action == _quickChatAction) pendingQuickChat.value = true;
    if (action == 'volumeVoice') pendingVolumeVoice.value = DateTime.now();
  }

  static Future<bool> openAssistantSettings() =>
      _openSettings('openAssistantSettings');

  static Future<bool> openAccessibilitySettings() =>
      _openSettings('openAccessibilitySettings');

  static Future<bool> _openSettings(String method) async {
    try {
      return await const MethodChannel(
            channelName,
          ).invokeMethod<bool>(method) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  bool takePendingVolumeVoice() {
    final pending = pendingVolumeVoice.value;
    if (pending == null) return false;
    pendingVolumeVoice.value = null;
    return DateTime.now().difference(pending) < const Duration(seconds: 20);
  }

  bool takePendingQuickChat() {
    final pending = pendingQuickChat.value;
    if (pending) pendingQuickChat.value = false;
    return pending;
  }

  void dispose() {
    _channel.setMethodCallHandler(null);
    pendingWidgetTarget.dispose();
    pendingQuickChat.dispose();
    pendingVolumeVoice.dispose();
  }
}
