import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/additional_server_list_tile.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{
    additionalRendezvousServersOption:
        '[{"host":"long-server-address.example:21116","enabled":true}]',
    additionalRendezvousServerStatusOption:
        '{"long-server-address.example:21116":"offline"}',
  };

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      options[key] ?? '';

  @override
  Future<void> mainSetOption(
      {required String key, required String value, dynamic hint}) async {
    options[key] = value;
  }

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) => false;
}

void main() {
  late _Binding binding;

  setUp(() {
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
  });

  testWidgets('server settings text fields preserve literal input',
      (tester) async {
    final controller = TextEditingController(text: 'AbCdR1c1E=');
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: serverSettingsTextFormField(
          label: 'Key',
          controller: controller,
          errorMsg: '',
          autofocus: true,
        ),
      ),
    ));

    final textField = tester.widget<TextField>(find.byType(TextField));

    expect(textField.controller, controller);
    expect(textField.autofocus, isTrue);
    expect(textField.keyboardType, TextInputType.visiblePassword);
    expect(textField.textCapitalization, TextCapitalization.none);
    expect(textField.autocorrect, isFalse);
    expect(textField.enableSuggestions, isFalse);
    expect(textField.smartDashesType, SmartDashesType.disabled);
    expect(textField.smartQuotesType, SmartQuotesType.disabled);
    expect(textField.enableIMEPersonalizedLearning, isFalse);
    expect(
      textField.spellCheckConfiguration,
      const SpellCheckConfiguration.disabled(),
    );
  });

  testWidgets('server status refresh preserves editor focus', (tester) async {
    final dialogManager = OverlayDialogManager();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: const Scaffold(),
    ));

    showAdditionalServerSettings(dialogManager);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();

    final hostField = find.byType(EditableText).first;
    expect(tester.widget<EditableText>(hostField).focusNode.hasFocus, isTrue);
    await tester.enterText(hostField, 'typed-server.example');

    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('typed-server.example'), findsOneWidget);
    expect(tester.widget<EditableText>(hostField).focusNode.hasFocus, isTrue);

    binding.options[additionalRendezvousServerStatusOption] =
        '{"long-server-address.example:21116":"online"}';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 1));

    expect(find.text('Online'), findsOneWidget);
    expect(tester.widget<EditableText>(hostField).focusNode.hasFocus, isTrue);
    dialogManager.dismissAll();
    await tester.pumpAndSettle();
  });

  testWidgets('additional server rows fit a narrow dialog at large text scale',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dialogManager = OverlayDialogManager();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(1.8),
        ),
        child: child!,
      ),
      home: const Scaffold(),
    ));

    showAdditionalServerSettings(dialogManager);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final dialogSize = tester.getSize(find.byType(AlertDialog).first);
    final dialogSurface = find.descendant(
      of: find.byType(AlertDialog).first,
      matching: find.byType(Material),
    );
    expect(tester.getSize(dialogSurface.first).height, lessThanOrEqualTo(600));
    expect(dialogSize.width, lessThanOrEqualTo(360));
    expect(find.byType(AdditionalServerListTile), findsOneWidget);
    expect(find.text('long-server-address.example:21116'), findsOneWidget);
    dialogManager.dismissAll();
    await tester.pumpAndSettle();
  });
}
