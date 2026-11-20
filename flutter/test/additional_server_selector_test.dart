import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/additional_server_selector.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{
    additionalRendezvousServersOption:
        '[{"host":"edge.example:21116","enabled":true}]',
    additionalRendezvousServerStatusOption: '{"edge.example:21116":"offline"}',
  };
  int optionReads = 0;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async {
    optionReads++;
    return options[key] ?? '';
  }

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
}

void main() {
  final binding = _Binding();

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  testWidgets(
      'refreshes server status while preserving selection and stops '
      'polling on dispose', (tester) async {
    binding.options[additionalRendezvousServerStatusOption] =
        jsonEncode({'edge.example:21116': 'offline'});
    binding.optionReads = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdditionalServerSelector(onChanged: (_) {}),
      ),
    ));
    await tester.pumpAndSettle();

    final dropdown = find.byType(DropdownButton<String>);
    expect(dropdown, findsOneWidget);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    await tester.tap(find.text('edge.example:21116').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(dropdown).value,
        'edge.example:21116');

    binding.options[additionalRendezvousServerStatusOption] =
        jsonEncode({'edge.example:21116': 'online'});
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    expect(find.text('Online'), findsOneWidget);
    expect(tester.widget<DropdownButton<String>>(dropdown).value,
        'edge.example:21116');

    await tester.pumpWidget(const SizedBox.shrink());
    final readsAfterDispose = binding.optionReads;
    await tester.pump(const Duration(seconds: 9));
    expect(binding.optionReads, readsAfterDispose);
  });
}
