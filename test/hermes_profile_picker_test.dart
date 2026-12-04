import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_workspace.dart';
import 'package:hermes_android/core/widgets/hermes_profile_picker.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('profile picker keeps server default distinct from default', (
    tester,
  ) async {
    final requests = <Uri>[];
    final dashboard = DashboardClient(
      host: 'fixture.test',
      proxied: true,
      httpClient: MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode({
            'profiles': [
              {'name': 'default'},
              {'name': 'writer'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final owner = RemoteWorkspaceOwner(
      connectionId: 'fixture-connection',
      expectedBaseUrl: dashboard.baseUrl,
      profile: null,
      dashboard: dashboard,
      connect: () async => throw StateError('The picker must use REST.'),
      ownsSocket: (_) => false,
    );
    final selected = <String?>[];
    addTearDown(dashboard.close);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HermesProfilePickerButton(
            owner: owner,
            dashboard: dashboard,
            route: owner.route(),
            currentProfile: null,
            onSelected: (choices, profile) async {
              expect(choices.isCurrent, isTrue);
              selected.add(profile);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(requests.single.path, '/api/profiles');
    expect(requests.single.queryParameters, isEmpty);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('hermes-profile-server-default')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('hermes-profile-choice-default')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('hermes-profile-server-default')),
    );
    await tester.pumpAndSettle();
    expect(selected, [null]);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('hermes-profile-choice-default')),
    );
    await tester.pumpAndSettle();
    expect(selected, [null, 'default']);
  });
}
