import 'package:flutter/material.dart';

import '../data/private_update_controller.dart';

const privateApkUpdates = bool.fromEnvironment('ARES_PRIVATE_UPDATES');

class PrivateUpdateTile extends StatefulWidget {
  const PrivateUpdateTile({super.key, required this.gateway, this.controller});

  final Uri gateway;
  final PrivateUpdateController? controller;

  @override
  State<PrivateUpdateTile> createState() => _PrivateUpdateTileState();
}

class _PrivateUpdateTileState extends State<PrivateUpdateTile> {
  Future<bool> _confirm(String version, int bytes) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update to Ares $version?'),
        content: Text(
          'Download ${(bytes / (1024 * 1024)).ceil()} MB '
          '${privateUpdatesFromGitHub ? 'from GitHub' : 'over Tailscale'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  @override
  Widget build(BuildContext context) {
    final updater = widget.controller ?? PrivateUpdateController.instance;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) => ListTile(
        leading: updater.busy
            ? SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: updater.progress,
                ),
              )
            : const Icon(Icons.system_update_outlined),
        title: Text(updater.ready ? 'Install update' : 'Check for updates'),
        subtitle: Text(updater.status),
        enabled: !updater.busy,
        onTap: updater.busy
            ? null
            : updater.ready
            ? updater.install
            : () => updater.check(widget.gateway, _confirm),
      ),
    );
  }
}
