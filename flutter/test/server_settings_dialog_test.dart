import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/server_profile_dialog.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_profile.dart';

class _Binding extends Fake implements RustdeskImpl {
  final options = <String, String>{
    'custom-rendezvous-server': 'current-server.example:21116',
    'relay-server': 'current-server.example:21117',
    'api-server': 'https://api.current-server.example',
    'key': 'current-key',
    serverProfilesOption: jsonEncode([
      ServerProfile(
        'Current',
        ServerConfig(
          idServer: 'current-server.example:21116',
          relayServer: 'current-server.example:21117',
          apiServer: 'https://api.current-server.example',
          key: 'current-key',
        ),
      ),
      ServerProfile('Default', ServerConfig()),
      ServerProfile(
        'Office',
        ServerConfig(
          idServer: 'profile-server.example:21116',
          relayServer: 'profile-server.example:21117',
          apiServer: 'https://api.profile-server.example',
          key: 'profile-key',
        ),
      ),
    ]),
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
  String mainGetBuildinOption({required String key, dynamic hint}) => '';

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) => false;

  @override
  bool isDisableSettings({dynamic hint}) => false;
}

void main() {
  late _Binding binding;

  setUp(() {
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
  });

  Future<void> openApp(WidgetTester tester, {double textScale = 1}) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: MyTheme.lightTheme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: const Scaffold(),
    ));
  }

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

  testWidgets('server profile manager fits a narrow viewport', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await openApp(tester, textScale: 1.8);
    final dialogManager = OverlayDialogManager();
    final dialog = showServerProfileSettings(dialogManager);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Office'), findsOneWidget);
    expect(find.text('profile-server.example:21116'), findsOneWidget);

    final alert = find.byType(AlertDialog).first;
    final surface = find.descendant(
      of: alert,
      matching: find.byType(Material),
    );
    final size = tester.getSize(surface.first);
    expect(size.width, lessThanOrEqualTo(360));
    expect(size.height, lessThanOrEqualTo(640));

    dialogManager.dismissAll();
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('only non-current explicit profiles can be disabled',
      (tester) async {
    await openApp(tester);
    final dialogManager = OverlayDialogManager();
    final dialog = showServerProfileSettings(dialogManager);
    await tester.pumpAndSettle();

    expect(find.text('Current'), findsOneWidget);
    expect(find.text('Default server'), findsOneWidget);
    expect(
        find.text('This profile is used only when selected.'), findsOneWidget);
    expect(find.text('Enable'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.ancestor(
            of: find.byIcon(Icons.delete_outline).first,
            matching: find.byType(IconButton),
          ))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    final saved = (jsonDecode(binding.options[serverProfilesOption]!) as List)
        .cast<Map<String, dynamic>>();
    final office = saved.singleWhere((profile) => profile['name'] == 'Office');
    expect(office['enabled'], isFalse);

    dialogManager.dismissAll();
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('copy current profile preserves focus and config fields',
      (tester) async {
    String? clipboardText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboardText =
            (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
      } else if (call.method == 'Clipboard.getData' && clipboardText != null) {
        return <String, dynamic>{'text': clipboardText};
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    await openApp(tester);
    final dialogManager = OverlayDialogManager();
    final dialog = showServerProfileSettings(dialogManager);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Copy current'));
    await tester.pumpAndSettle();

    final hostField = find.byType(EditableText).at(1);
    await tester.tap(hostField);
    await tester.enterText(hostField, 'edited-server.example:21116');
    expect(tester.widget<EditableText>(hostField).focusNode.hasFocus, isTrue);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('edited-server.example:21116'), findsOneWidget);
    expect(tester.widget<EditableText>(hostField).focusNode.hasFocus, isTrue);

    await tester.enterText(find.byType(EditableText).at(0), 'Home');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final saved = (jsonDecode(binding.options[serverProfilesOption]!) as List)
        .last as Map<String, dynamic>;
    expect(saved['name'], 'Home');
    expect(saved['host'], 'edited-server.example:21116');

    await tester.tap(find.byTooltip('Export Server Config').last);
    await tester.pumpAndSettle();

    expect(clipboardText, isNotNull);
    final copied = ServerConfig.decode(clipboardText!);
    expect(copied.idServer, 'edited-server.example:21116');
    expect(copied.relayServer, 'current-server.example:21117');
    expect(copied.apiServer, 'https://api.current-server.example');
    expect(copied.key, 'current-key');

    await tester.tap(find.byTooltip('Edit').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(EditableText).at(1), '');
    await tester.tap(find.byTooltip('Import server config'));
    await tester.pumpAndSettle();

    const expectedConfig = [
      'edited-server.example:21116',
      'current-server.example:21117',
      'https://api.current-server.example',
      'current-key',
    ];
    expect([
      for (var i = 1; i <= 4; i++)
        tester
            .widget<EditableText>(find.byType(EditableText).at(i))
            .controller
            .text,
    ], expectedConfig);

    clipboardText = '{"host":123}';
    await tester.tap(find.byTooltip('Import server config'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect([
      for (var i = 1; i <= 4; i++)
        tester
            .widget<EditableText>(find.byType(EditableText).at(i))
            .controller
            .text,
    ], expectedConfig);

    await tester.pump(const Duration(seconds: 3));
    dialogManager.dismissAll();
    await tester.pumpAndSettle();
    await dialog;
  });
}
