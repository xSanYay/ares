import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/nextgen_gateway.dart';
import '../data/personal_followups.dart';

class PersonalFollowupsSettings extends StatefulWidget {
  const PersonalFollowupsSettings({required this.gateway, super.key});
  final NextGenGateway gateway;

  @override
  State<PersonalFollowupsSettings> createState() =>
      _PersonalFollowupsSettingsState();
}

class _PersonalFollowupsSettingsState extends State<PersonalFollowupsSettings> {
  bool _busy = false;

  Future<void> _edit() async {
    final gateway = widget.gateway;
    bool current() =>
        mounted &&
        identical(gateway, widget.gateway) &&
        gateway.workspace.isCurrent;
    Future<Object?> request(String method, String path, {Object? body}) async {
      final result = await gateway.dashboard.apiRequest(
        method,
        path,
        body: body,
        queryParameters: const {'profile': 'personal'},
        maySend: current,
      );
      if (result.statusCode < 200 || result.statusCode >= 300) {
        throw StateError('Personal schedule request failed.');
      }
      return result.body.isEmpty ? null : jsonDecode(result.body);
    }

    setState(() => _busy = true);
    try {
      final data = await request('GET', 'cron/jobs');
      final rows = data is Map ? data['jobs'] ?? data['data'] : data;
      final jobs = (rows as List)
          .whereType<Map<String, dynamic>>()
          .where(isPersonalFollowupsJob)
          .toList();
      if (!current()) return;
      if (jobs.length != 1 || jobs.single['id'] is! String) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Personal follow-ups could not be found on this gateway.',
            ),
          ),
        );
        return;
      }
      final job = jobs.single;
      final configured = <String, String>{'origin': 'Your Telegram chat'};
      try {
        final data = await request('GET', 'cron/delivery-targets') as Map;
        for (final target in (data['targets'] as List).whereType<Map>()) {
          if (target['home_target_set'] == true &&
              target['id'] is String &&
              target['id'] != 'local' &&
              target['name'] is String) {
            configured[target['id'] as String] = target['name'] as String;
          }
        }
      } catch (_) {
        // Existing private DM remains selectable on older gateways.
      }
      if (!current()) return;
      final schedule = job['schedule'];
      final expression = schedule is Map ? schedule['expr'] : schedule;
      var count =
          personalFollowupSchedules.entries
              .where((entry) => entry.value == expression)
              .firstOrNull
              ?.key ??
          10;
      final extra = (job['deliver'] as String? ?? '')
          .split(',')
          .map((token) => token.trim())
          .where(
            (token) => token.isNotEmpty && token != 'local' && token != 'inbox',
          )
          .toSet();
      for (final token in extra) {
        configured.putIfAbsent(token, () => 'Existing destination');
      }
      final selected = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: const Text('Personal follow-ups'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: count,
                    decoration: const InputDecoration(
                      labelText: 'Checks per day',
                    ),
                    items: [
                      for (final value in personalFollowupSchedules.keys)
                        DropdownMenuItem(value: value, child: Text('$value')),
                    ],
                    onChanged: (value) {
                      if (value != null) update(() => count = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text('Results appear in your latest Personal chat.'),
                  for (final channel in configured.entries)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Also send to ${channel.value}'),
                      value: extra.contains(channel.key),
                      onChanged: (enabled) => update(() {
                        if (enabled == true) {
                          extra.add(channel.key);
                        } else {
                          extra.remove(channel.key);
                        }
                      }),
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
      if (selected != true || !current()) return;
      final id = Uri.encodeComponent(job['id'] as String);
      await request(
        'PUT',
        'cron/jobs/$id',
        body: {
          'updates': {
            'schedule': personalFollowupSchedules[count],
            'deliver': ['inbox', ...extra].join(','),
          },
        },
      );
      if (current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Personal will check $count times per day.')),
        );
      }
    } catch (_) {
      if (current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update Personal follow-ups.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.event_repeat_outlined),
    title: const Text('Personal follow-ups'),
    subtitle: const Text('Frequency and delivery'),
    onTap: _busy ? null : _edit,
  );
}
