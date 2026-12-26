import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'widgets.dart';

class AutomaticScreenshotSettings extends StatefulWidget {
  const AutomaticScreenshotSettings({
    super.key,
    required this.account,
    required this.gateway,
  });

  final String account;
  final String gateway;

  @override
  State<AutomaticScreenshotSettings> createState() =>
      _AutomaticScreenshotSettingsState();
}

class _AutomaticScreenshotSettingsState
    extends State<AutomaticScreenshotSettings> {
  static const _channel = MethodChannel('ares/screenshot_watch');
  bool _available = false;
  String? _activeAccount;
  bool _busy = false;
  bool _failed = false;
  Map<String, String> _status = const {};

  void _apply(Map<String, String> status) {
    setState(() {
      _available = true;
      _activeAccount = status['account'];
      _status = status;
    });
  }

  Future<void> _scan() async {
    setState(() => _busy = true);
    try {
      final status = await _channel.invokeMapMethod<String, String>('scan');
      if (mounted && status != null) _apply(status);
    } on PlatformException {
      if (mounted) {
        setState(
          () => _status = {..._status, 'scan': 'Could not run the media scan.'},
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _detail(String label, String key) {
    final value = _status[key] ?? 'None yet';
    final timestamp = int.tryParse(_status['${key}At'] ?? '');
    if (timestamp == null) return '$label · $value';
    final time = TimeOfDay.fromDateTime(
      DateTime.fromMillisecondsSinceEpoch(timestamp),
    ).format(context);
    return '$label · $time · $value';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await _channel.invokeMapMethod<String, String>('status');
      if (mounted && status != null) _apply(status);
    } on MissingPluginException {
      // The setting is only available in the Android app.
    }
  }

  Future<void> _change(bool enable) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final active =
          await _channel.invokeMethod<bool>(
            enable ? 'enable' : 'disable',
            widget.account,
          ) ??
          false;
      if (!mounted) return;
      setState(() {
        _activeAccount = active ? widget.account : null;
        _failed = enable && !active;
      });
      await _load();
    } on PlatformException {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_available) return const SizedBox.shrink();
    return NgCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Automatically analyze screenshots'),
            subtitle: Text(
              _failed
                  ? 'Allow full photo access to enable automatic analysis.'
                  : _activeAccount != null && _activeAccount != widget.account
                  ? 'Sending newly saved screenshots to Personal on another gateway.'
                  : 'Send newly saved screenshots to Personal on ${widget.gateway}.',
            ),
            value: _activeAccount != null,
            onChanged: _busy ? null : _change,
          ),
          if (_activeAccount != null) ...[
            Text(_detail('Photo access', 'permission')),
            Text(_detail('Background watcher', 'watch')),
            Text(_detail('Last scan', 'scan')),
            Text(_detail('Last screenshot', 'detected')),
            Text(_detail('Last analysis', 'result')),
            Wrap(
              children: [
                TextButton(
                  onPressed: _busy ? null : _scan,
                  child: const Text('Scan now'),
                ),
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('Refresh status'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
