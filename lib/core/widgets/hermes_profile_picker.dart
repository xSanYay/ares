import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/connection_manager.dart';
import '../services/dashboard_api_client.dart';
import '../services/connection_mutation_barrier.dart';
import '../services/remote_workspace.dart';

@immutable
class HermesProfileChoices {
  const HermesProfileChoices({
    required this.owner,
    required this.route,
    required this.names,
  });

  final RemoteWorkspaceOwner owner;
  final WorkspaceRoute route;
  final Map<String, String> names;

  bool get isCurrent =>
      owner.isCurrent &&
      owner.connectionId == route.connectionId &&
      owner.profile == route.profile;
}

const _gatewayDefaultChoice = '__ares_gateway_default__';

/// A chat-navigation picker for agents exposed by the current Hermes gateway.
/// It reads the authenticated REST profile roster from the current owner and
/// passes that same fenced roster back to the caller when selected.
class HermesProfilePickerButton extends StatefulWidget {
  const HermesProfilePickerButton({
    super.key,
    required this.owner,
    required this.dashboard,
    required this.route,
    required this.currentProfile,
    required this.onSelected,
    this.enabled = true,
    this.compact = false,
  });

  final RemoteWorkspaceOwner owner;
  final WorkspaceRoute route;
  final String? currentProfile;
  final DashboardClient dashboard;
  final Future<void> Function(HermesProfileChoices choices, String? profile)
  onSelected;
  final bool enabled;
  final bool compact;

  @override
  State<HermesProfilePickerButton> createState() =>
      _HermesProfilePickerButtonState();
}

class _HermesProfilePickerButtonState extends State<HermesProfilePickerButton> {
  HermesProfileChoices? _choices;
  Object? _error;
  bool _loading = true;
  int _generation = 0;

  String? get _currentName {
    final value = widget.currentProfile?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant HermesProfilePickerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.owner, oldWidget.owner) ||
        widget.route != oldWidget.route ||
        widget.currentProfile != oldWidget.currentProfile) {
      _reload();
    }
  }

  void _reload() {
    final generation = ++_generation;
    _choices = null;
    _error = null;
    _loading = true;
    unawaited(_readRoster(generation));
  }

  Future<void> _readRoster(int generation) async {
    try {
      final owner = widget.owner;
      final route = widget.route;
      final dashboard = widget.dashboard;
      if (owner.connectionId != route.connectionId ||
          owner.profile != route.profile ||
          !owner.isCurrent) {
        throw StateError('Profile owner changed.');
      }
      final account = ConnectionMutationBarrier.capture(route.connectionId);
      final names = await DashboardApiClient.profilesFromDashboard(dashboard);
      if (!owner.isCurrent ||
          !ConnectionMutationBarrier.isCurrent(route.connectionId, account)) {
        return;
      }
      final choices = HermesProfileChoices(
        owner: owner,
        route: route,
        names: Map.unmodifiable({
          for (final name in names)
            if (isProfileId(name)) name: name,
        }),
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _choices = choices;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _select(HermesProfileChoices choices, String value) async {
    final profile = value == _gatewayDefaultChoice ? null : value;
    if (!widget.enabled ||
        !choices.isCurrent ||
        (profile != null && !choices.names.containsKey(profile))) {
      return;
    }
    await widget.onSelected(choices, profile);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final choices = _choices;
    final currentLabel = choices?.names[_currentName]?.trim();
    final label = _currentName == null
        ? l.ng_server_default
        : currentLabel == null || currentLabel.isEmpty
        ? _currentName!
        : currentLabel;
    final icon = _loading
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(_error == null ? Icons.smart_toy_outlined : Icons.refresh);
    final child = widget.compact
        ? _error != null
              ? IconButton(
                  key: const ValueKey('hermes-profile-picker'),
                  tooltip: l.retry,
                  onPressed: _reload,
                  icon: icon,
                )
              : Icon(
                  Icons.smart_toy_outlined,
                  key: const ValueKey('hermes-profile-picker'),
                )
        : TextButton.icon(
            key: const ValueKey('hermes-profile-picker'),
            onPressed: _loading
                ? null
                : _error != null
                ? _reload
                : null,
            icon: icon,
            label: Text(
              choices == null ? l.profile : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
          );
    if (choices == null || _error != null) {
      return Tooltip(
        message: _error == null ? l.switch_profile : l.retry,
        child: child,
      );
    }
    return PopupMenuButton<String>(
      enabled: widget.enabled,
      tooltip: widget.compact
          ? '${l.switch_profile}: $label'
          : l.switch_profile,
      onSelected: (name) => unawaited(_select(choices, name)),
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          enabled: false,
          child: Text(
            l.profile,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        PopupMenuItem<String>(
          key: const ValueKey('hermes-profile-server-default'),
          value: _gatewayDefaultChoice,
          child: Row(
            children: [
              Icon(
                _currentName == null
                    ? Icons.check_circle
                    : Icons.circle_outlined,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(l.ng_server_default)),
            ],
          ),
        ),
        for (final entry in choices.names.entries)
          PopupMenuItem<String>(
            key: ValueKey('hermes-profile-choice-${entry.key}'),
            value: entry.key,
            child: Row(
              children: [
                Icon(
                  entry.key == _currentName
                      ? Icons.check_circle
                      : Icons.circle_outlined,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    entry.value.trim().isEmpty ? entry.key : entry.value,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: child,
    );
  }
}
