import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/server_profile_selector.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_profile.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  _Binding() {
    final main = ServerProfile(
      'Main',
      ServerConfig(
        idServer: 'main.example:21116',
        relayServer: 'main-relay.example:21117',
        apiServer: 'https://main-api.example',
        key: 'main-key',
      ),
    );
    final edge = ServerProfile(
      'Edge',
      ServerConfig(
        idServer: 'edge.example:21116',
        relayServer: 'edge-relay.example:21117',
        apiServer: 'https://edge-api.example',
        key: 'edge-key',
      ),
    );
    final hidden = ServerProfile(
      'Hidden',
      ServerConfig(idServer: 'hidden.example:21116'),
      enabled: false,
    );
    options.addAll({
      'custom-rendezvous-server': main.config.idServer,
      'relay-server': main.config.relayServer,
      'api-server': main.config.apiServer,
      'key': main.config.key,
      serverProfilesOption: jsonEncode([main, edge, hidden]),
      additionalRendezvousServerStatusOption:
          jsonEncode({'EDGE.EXAMPLE': 'online'}),
    });
  }

  final options = <String, String>{};
  final applyAttempts = <String>[];
  var failApply = true;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      options[key] ?? '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      options['api-server'] ?? '';

  @override
  Future<String> mainGetConnectStatus({dynamic hint}) async => '{}';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    if (key == applyServerProfileOption) {
      final profile =
          ServerProfile.fromJson(jsonDecode(value) as Map<String, dynamic>);
      applyAttempts.add(profile.name);
      if (failApply) throw StateError('simulated apply failure');
      options['custom-rendezvous-server'] = profile.config.idServer;
      options['relay-server'] = profile.config.relayServer;
      options['api-server'] = profile.config.apiServer;
      options['key'] = profile.config.key;
      return;
    }
    options[key] = value;
  }

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) => false;

  @override
  bool isDisableSettings({dynamic hint}) => false;

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  bool mainIsInstalled({dynamic hint}) => false;
}

void main() {
  late _Binding binding;

  setUp(() async {
    isTest = true;
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  testWidgets('keeps selection on failure and updates it after apply',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: MyTheme.lightTheme,
      home: const Scaffold(body: ServerProfileSelector()),
    ));
    await tester.pumpAndSettle();

    final dropdown = find.byType(DropdownButton<int>);
    final currentServerRow = find
        .descendant(
          of: find.byType(ServerProfileSelector),
          matching: find.byType(Row),
        )
        .first;
    expect(dropdown, findsOneWidget);
    expect(tester.widget<DropdownButton<int>>(dropdown).value, 0);
    expect(
      find.descendant(
        of: currentServerRow,
        matching: find.text('main.example:21116'),
      ),
      findsOneWidget,
    );

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    expect(find.text('Hidden'), findsNothing);
    expect(find.text('Online'), findsWidgets);
    await tester.tap(find.text('Edge').last);
    await tester.pumpAndSettle();

    expect(binding.applyAttempts, ['Edge']);
    expect(tester.widget<DropdownButton<int>>(dropdown).value, 0);
    expect(
      find.descendant(
        of: currentServerRow,
        matching: find.text('main.example:21116'),
      ),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    binding.failApply = false;

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edge').last);
    await tester.pumpAndSettle();

    expect(binding.applyAttempts, ['Edge', 'Edge']);
    expect(binding.options['custom-rendezvous-server'], 'edge.example:21116');
    expect(binding.options['relay-server'], 'edge-relay.example:21117');
    expect(binding.options['api-server'], 'https://edge-api.example');
    expect(binding.options['key'], 'edge-key');
    expect(tester.widget<DropdownButton<int>>(dropdown).value, 1);
    expect(
      find.descendant(
        of: currentServerRow,
        matching: find.text('edge.example:21116'),
      ),
      findsOneWidget,
    );

    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: MyTheme.lightTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(1.8),
        ),
        child: child!,
      ),
      home: const Scaffold(body: ServerProfileSelector()),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Main').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
