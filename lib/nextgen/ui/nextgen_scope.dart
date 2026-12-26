// What every NextGen screen needs: the shared connection store, preferences,
// the gateway in use and the actions that change it.
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/connection_manager.dart';
import '../../core/widgets/hermes_profile_picker.dart';
import '../data/agent_inbox.dart';
import '../data/nextgen_gateway.dart';

typedef NgAgentEntry = ({
  String? sessionId,
  bool workspace,
  bool fresh,
  bool startedFreshFromDigest,
  String? initialText,
});

typedef NgOpenAgent =
    Future<void> Function(
      HermesProfileChoices,
      String?,
      String?, {
      required bool workspace,
      required bool fresh,
      bool startedFreshFromDigest,
      String? initialText,
    });

class NgScope extends InheritedWidget {
  const NgScope({
    super.key,
    required this.connManager,
    required this.gateway,
    this.digestCache,
    required this.connections,
    required this.switchTo,
    this.switchProfile,
    this.openAgent,
    this.sendFromDigest,
    this.activityProfiles,
    this.switchOverviewGateway,
    required this.addGateway,
    required this.signOut,
    required this.reload,
    required this.signInAgain,
    required super.child,
  });

  final ConnectionManager connManager;
  final NextGenGateway gateway;
  final NgDigestCache? digestCache;
  final List<SavedConnection> connections;

  /// Switches NextGen to another saved gateway.
  final Future<void> Function(String connectionId) switchTo;

  /// Switches the same signed-in gateway to a discovered Hermes profile.
  final Future<void> Function(HermesProfileChoices choices, String? profile)?
  switchProfile;

  final NgOpenAgent? openAgent;
  final Future<String?> Function(String profile, String text)? sendFromDigest;
  final Future<List<NextGenGateway>> Function(NextGenGateway)? activityProfiles;
  final Future<void> Function(String)? switchOverviewGateway;

  /// Opens the connect flow to add a gateway.
  final Future<void> Function() addGateway;

  /// Signs out of (and forgets) a gateway.
  final Future<void> Function(SavedConnection connection) signOut;

  /// Re-reads saved connections (after editing them elsewhere).
  final Future<void> Function() reload;

  /// Opens the sign-in flow for the gateway in use.
  final Future<void> Function() signInAgain;

  SharedPreferences get prefs => connManager.prefs;
  SavedConnection get connection => gateway.connection;

  static NgScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<NgScope>();
    assert(scope != null, 'No NgScope above this widget');
    return scope!;
  }

  @override
  bool updateShouldNotify(NgScope oldWidget) =>
      oldWidget.gateway != gateway || oldWidget.connections != connections;
}
