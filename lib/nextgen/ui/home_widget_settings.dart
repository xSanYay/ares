import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/home_widget.dart';

class HomeWidgetSettings extends StatelessWidget {
  const HomeWidgetSettings({required this.prefs, super.key});
  final SharedPreferences prefs;

  Future<void> _edit(BuildContext context) async {
    const modes = {'system': 'Match phone', 'light': 'Light', 'dark': 'Dark'};
    const accents = {
      'ember': 'Terracotta',
      'blue': 'Blue',
      'green': 'Green',
      'violet': 'Violet',
    };
    var mode = prefs.getString(AresHomeWidget.modeKey) ?? 'system';
    var accent = prefs.getString(AresHomeWidget.accentKey) ?? 'ember';
    final save = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Home screen widget'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: modes.containsKey(mode) ? mode : 'system',
                  decoration: const InputDecoration(labelText: 'Theme'),
                  items: [
                    for (final entry in modes.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) => update(() => mode = value!),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: accents.containsKey(accent) ? accent : 'ember',
                  decoration: const InputDecoration(labelText: 'Accent'),
                  items: [
                    for (final entry in accents.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) => update(() => accent = value!),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (save != true || !context.mounted) return;
    if (!await AresHomeWidget.saveTheme(mode, accent)) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save widget appearance.')),
        );
      }
      return;
    }
    await prefs.setString(AresHomeWidget.modeKey, mode);
    await prefs.setString(AresHomeWidget.accentKey, accent);
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.widgets_outlined),
    title: const Text('Home screen widget'),
    subtitle: const Text('Theme and accent'),
    onTap: () => _edit(context),
  );
}
