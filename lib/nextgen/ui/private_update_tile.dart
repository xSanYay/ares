import 'package:flutter/material.dart';
import 'package:shad/shad.dart';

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
  Future<bool> _confirm(
    AresUpdateSource source,
    String version,
    int bytes,
  ) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update to Ares $version?'),
        content: Text(
          'Download ${(bytes / (1024 * 1024)).ceil()} MB '
          '${source == AresUpdateSource.github ? 'from GitHub' : 'over Tailscale'}.',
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
    final brightness = Theme.of(context).brightness;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final status = updater.status;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: updater.busy
                  ? SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: updater.progress,
                      ),
                    )
                  : const Icon(Icons.system_update_outlined),
              title: Text(
                updater.ready ? 'Install update' : 'Check for updates',
              ),
              subtitle: status == null ? null : Text(status),
              enabled: !updater.busy,
              onTap: updater.ready && !updater.busy ? updater.install : null,
            ),
            if (!updater.ready)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
                child: ShadTheme(
                  data: ShadThemeData(brightness: brightness),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _sourceButton(
                        updater,
                        AresUpdateSource.tailnet,
                        'Tailnet',
                      ),
                      _sourceButton(updater, AresUpdateSource.github, 'GitHub'),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _sourceButton(
    PrivateUpdateController updater,
    AresUpdateSource source,
    String label,
  ) => ShadButton.outline(
    enabled: !updater.busy,
    onPressed: () => updater.check(
      widget.gateway,
      (version, bytes) => _confirm(source, version, bytes),
      source: source,
    ),
    child: Text(label),
  );
}
