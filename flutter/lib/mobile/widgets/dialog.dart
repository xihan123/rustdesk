import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/api_server_warning.dart';
import 'package:flutter_hbb/common/widgets/setting_widgets.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../models/platform_model.dart';

String _additionalServerStatusText(String? status) => switch (status) {
      'online' => translate('Online'),
      'offline' => translate('Offline'),
      'not-deployed' => translate('Not deployed'),
      'id-conflict' => translate('ID conflict'),
      'unsupported' => translate('Unsupported'),
      _ => '',
    };

Future<T?> _readAdditionalServerClipboard<T>(T Function(String) decode) async {
  try {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.trim().isEmpty) {
      showToast(translate('Clipboard is empty'));
      return null;
    }
    return decode(text);
  } on FormatException {
    showToast(translate('Invalid server configuration'));
  } on Exception {
    showToast(translate('Failed'));
  }
  return null;
}

List<Widget> _additionalServerClipboardButtons({
  required bool enabled,
  required VoidCallback paste,
  required String Function() encode,
}) {
  Future<void> copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: encode()));
      showToast(translate('Export server configuration successfully'));
    } on Exception {
      showToast(translate('Failed'));
    }
  }

  return [
    IconButton(
      tooltip: translate('Import server config'),
      onPressed: enabled ? paste : null,
      icon: const Icon(Icons.paste),
    ),
    IconButton(
      tooltip: translate('Export Server Config'),
      onPressed: enabled ? copy : null,
      icon: const Icon(Icons.copy),
    ),
  ];
}

void showAdditionalServerSettings(OverlayDialogManager dialogManager,
    {VoidCallback? onChanged}) async {
  if (bind.mainIsOptionFixed(key: additionalRendezvousServersOption)) {
    showToast(translate('This setting is fixed by your administrator.'));
    return;
  }
  List<AdditionalServer> servers;
  Map<String, String> statuses = {};
  try {
    final raw =
        await bind.mainGetOption(key: additionalRendezvousServersOption);
    servers = decodeAdditionalServers(raw.isEmpty ? '[]' : raw);
    final rawStatuses =
        await bind.mainGetOption(key: additionalRendezvousServerStatusOption);
    if (rawStatuses.isNotEmpty) {
      statuses = (jsonDecode(rawStatuses) as Map<String, dynamic>)
          .map((host, status) => MapEntry(host, status.toString()));
    }
  } catch (error) {
    debugPrint('Failed to load additional servers: $error');
    showToast(translate('Invalid server configuration'));
    return;
  }

  var isSaving = false;
  var isOpen = true;
  await dialogManager.show((setState, close, context) {
    Future<bool> save(List<AdditionalServer> updated,
        {bool rethrowError = false, String? pastedConfig}) async {
      setState(() => isSaving = true);
      try {
        if (bind.mainIsOptionFixed(key: additionalRendezvousServersOption)) {
          throw StateError(
              translate('This setting is fixed by your administrator.'));
        }
        await bind.mainSetOption(
          key: additionalRendezvousServersOption,
          // Rust validates the original clipboard JSON before canonicalizing it.
          value: pastedConfig ?? encodeAdditionalServers(updated),
        );
        final raw =
            await bind.mainGetOption(key: additionalRendezvousServersOption);
        final canonicalServers =
            decodeAdditionalServers(raw.isEmpty ? '[]' : raw);
        setState(() => servers = canonicalServers);
        notifyAdditionalServersChanged();
        onChanged?.call();
        return true;
      } catch (error) {
        debugPrint('Failed to save additional servers: $error');
        if (rethrowError) rethrow;
        showToast(error.toString());
        return false;
      } finally {
        setState(() => isSaving = false);
      }
    }

    Future<void> edit([int? index]) async {
      final original = index == null ? null : servers[index];
      final result = await _showAdditionalServerEditor(
        dialogManager,
        original,
        (updated) {
          final next = [...servers];
          if (index == null) {
            next.add(updated);
          } else {
            next[index] = updated;
          }
          return save(next, rethrowError: true);
        },
      );
      if (result) setState(() {});
    }

    Future<void> remove(int index) async {
      final next = [...servers]..removeAt(index);
      await save(next);
    }

    Future<void> paste() async {
      if (isSaving) return;
      setState(() => isSaving = true);
      try {
        final config = await _readAdditionalServerClipboard(
          (text) => (source: text, servers: decodeAdditionalServers(text)),
        );
        if (!isOpen || config == null) return;
        final updated = config.servers;
        final replace = await dialogManager.show<bool>((_, close, __) {
          return CustomAlertDialog(
            title: Text(
              '${translate('Replace')}: ${translate('Additional servers')}?',
            ),
            content: Text(
              updated.isEmpty
                  ? translate('No additional servers')
                  : updated.map((server) => server.host).join('\n'),
            ),
            actions: [
              dialogButton('Cancel', onPressed: close, isOutline: true),
              dialogButton('Replace', onPressed: () => close(true)),
            ],
            onCancel: close,
          );
        }, backDismiss: true);
        if (!isOpen || replace != true) return;
        if (await save(updated, pastedConfig: config.source)) {
          showToast(translate('Import server configuration successfully'));
        }
      } finally {
        if (isOpen && isSaving) setState(() => isSaving = false);
      }
    }

    return CustomAlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(translate('Additional servers'))),
          IconButton(
            tooltip: translate('Add'),
            onPressed: isSaving ? null : () => edit(),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: servers.isEmpty
            ? Text(translate('No additional servers'))
            : SizedBox(
                width: 500,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (var i = 0; i < servers.length; i++)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Switch(
                          value: servers[i].enabled,
                          onChanged: isSaving
                              ? null
                              : (enabled) => save([
                                    for (var j = 0; j < servers.length; j++)
                                      if (i == j)
                                        AdditionalServer(
                                          host: servers[j].host,
                                          relay: servers[j].relay,
                                          key: servers[j].key,
                                          enabled: enabled,
                                        )
                                      else
                                        servers[j],
                                  ]),
                        ),
                        title: Text(servers[i].host),
                        subtitle: _additionalServerStatusText(
                                    statuses[servers[i].host])
                                .isEmpty
                            ? null
                            : Text(_additionalServerStatusText(
                                statuses[servers[i].host])),
                        trailing: Wrap(
                          spacing: 0,
                          children: [
                            IconButton(
                              tooltip: translate('Edit'),
                              onPressed: isSaving ? null : () => edit(i),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: translate('Delete'),
                              onPressed: isSaving ? null : () => remove(i),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        ..._additionalServerClipboardButtons(
          enabled: !isSaving,
          paste: paste,
          encode: () => encodeAdditionalServers(servers),
        ),
        dialogButton('Close',
            onPressed: isSaving ? null : close, isOutline: true),
      ],
    );
  });
  isOpen = false;
}

Future<bool> _showAdditionalServerEditor(
  OverlayDialogManager dialogManager,
  AdditionalServer? server,
  Future<bool> Function(AdditionalServer) onSave,
) async {
  final hostController = TextEditingController(text: server?.host ?? '');
  final relayController = TextEditingController(text: server?.relay ?? '');
  final keyController = TextEditingController(text: server?.key ?? '');
  var result = false;
  var isSaving = false;
  var isOpen = true;
  var hostError = '';
  try {
    await dialogManager.show((setState, close, context) {
      Future<void> paste() async {
        final config =
            await _readAdditionalServerClipboard(decodeAdditionalServerConfig);
        if (!isOpen || isSaving || config == null) return;
        hostController.text = config.host;
        relayController.text = config.relay;
        keyController.text = config.key;
        setState(() => hostError = '');
      }

      Future<void> submit() async {
        final host = hostController.text.trim();
        if (host.isEmpty) {
          setState(() => hostError = translate('Can not be empty'));
          return;
        }
        setState(() {
          hostError = '';
          isSaving = true;
        });
        var saved = false;
        try {
          saved = await onSave(AdditionalServer(
            host: host,
            relay: relayController.text.trim(),
            key: keyController.text.trim(),
            enabled: server?.enabled ?? true,
          ));
        } catch (error) {
          setState(() => hostError = error.toString());
        } finally {
          setState(() => isSaving = false);
        }
        if (saved) {
          result = true;
          close();
        }
      }

      return CustomAlertDialog(
        title: Row(
          children: [
            Expanded(
              child:
                  Text(translate(server == null ? 'Add server' : 'Edit server')),
            ),
            ..._additionalServerClipboardButtons(
              enabled: !isSaving,
              paste: paste,
              encode: () => encodeAdditionalServerConfig(
                host: hostController.text,
                relay: relayController.text,
                key: keyController.text,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 320),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              serverSettingsTextFormField(
                label: translate('Server address'),
                controller: hostController,
                errorMsg: hostError,
                autofocus: true,
              ),
              const SizedBox(height: 8),
              serverSettingsTextFormField(
                label: translate('Relay Server'),
                controller: relayController,
                errorMsg: '',
              ),
              const SizedBox(height: 8),
              serverSettingsTextFormField(
                label: translate('Key'),
                controller: keyController,
                errorMsg: '',
              ),
              if (isSaving) const LinearProgressIndicator(),
            ],
          ),
        ),
        actions: [
          dialogButton('Cancel',
              onPressed: isSaving ? null : close, isOutline: true),
          dialogButton('OK', onPressed: isSaving ? null : submit),
        ],
      );
    });
  } finally {
    isOpen = false;
    hostController.dispose();
    relayController.dispose();
    keyController.dispose();
  }
  return result;
}

void _showSuccess() {
  showToast(translate("Successful"));
}

void setTemporaryPasswordLengthDialog(
    OverlayDialogManager dialogManager) async {
  List<String> lengths = ['6', '8', '10'];
  String length = await bind.mainGetOption(key: "temporary-password-length");
  var index = lengths.indexOf(length);
  if (index < 0) index = 0;
  length = lengths[index];
  dialogManager.show((setState, close, context) {
    setLength(newValue) {
      final oldValue = length;
      if (oldValue == newValue) return;
      setState(() {
        length = newValue;
      });
      bind.mainSetOption(key: "temporary-password-length", value: newValue);
      bind.mainUpdateTemporaryPassword();
      Future.delayed(Duration(milliseconds: 200), () {
        close();
        _showSuccess();
      });
    }

    return CustomAlertDialog(
      title: Text(translate("Set one-time password length")),
      content: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: lengths
              .map(
                (value) => Row(
                  children: [
                    Text(value),
                    Radio(
                        value: value, groupValue: length, onChanged: setLength),
                  ],
                ),
              )
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}

void showServerSettings(OverlayDialogManager dialogManager,
    void Function(VoidCallback) setState) async {
  Map<String, dynamic> options = {};
  try {
    options = jsonDecode(await bind.mainGetOptions());
  } catch (e) {
    print("Invalid server config: $e");
  }
  showServerSettingsWithValue(
      ServerConfig.fromOptions(options), dialogManager, setState);
}

void showServerSettingsWithValue(
    ServerConfig serverConfig,
    OverlayDialogManager dialogManager,
    void Function(VoidCallback)? upSetState) async {
  const labelWidth = 120.0;
  const labelSpacing = 8.0;
  var isInProgress = false;
  final idCtrl = TextEditingController(text: serverConfig.idServer);
  final relayCtrl = TextEditingController(text: serverConfig.relayServer);
  final apiCtrl = TextEditingController(text: serverConfig.apiServer);
  final keyCtrl = TextEditingController(text: serverConfig.key);

  RxString idServerMsg = ''.obs;
  RxString relayServerMsg = ''.obs;
  RxString apiServerMsg = ''.obs;

  final controllers = [idCtrl, relayCtrl, apiCtrl, keyCtrl];
  final errMsgs = [
    idServerMsg,
    relayServerMsg,
    apiServerMsg,
  ];

  dialogManager.show((setState, close, context) {
    Future<bool> submit() async {
      setState(() {
        isInProgress = true;
      });
      bool ret = await setServerConfig(
          null,
          errMsgs,
          ServerConfig(
              idServer: idCtrl.text.trim(),
              relayServer: relayCtrl.text.trim(),
              apiServer: apiCtrl.text.trim(),
              key: keyCtrl.text.trim()));
      setState(() {
        isInProgress = false;
      });
      return ret;
    }

    Widget buildField(
        String label, TextEditingController controller, String errorMsg,
        {String? Function(String?)? validator, bool autofocus = false}) {
      if (isDesktop || isWeb) {
        return Row(
          children: [
            SizedBox(
              width: labelWidth,
              child: Text(label),
            ),
            SizedBox(width: labelSpacing),
            Expanded(
              child: serverSettingsTextFormField(
                label: label,
                controller: controller,
                errorMsg: errorMsg,
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                showLabelText: false,
                validator: validator,
                autofocus: autofocus,
              ).workaroundFreezeLinuxMint(),
            ),
          ],
        );
      }

      return serverSettingsTextFormField(
        label: label,
        controller: controller,
        errorMsg: errorMsg,
        validator: validator,
      ).workaroundFreezeLinuxMint();
    }

    return CustomAlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(translate('ID/Relay Server'))),
          ...ServerConfigImportExportWidgets(controllers, errMsgs),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Form(
          child: Obx(() => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  buildField(translate('ID Server'), idCtrl, idServerMsg.value,
                      autofocus: true),
                  SizedBox(height: 8),
                  if (!isIOS && !isWeb) ...[
                    buildField(translate('Relay Server'), relayCtrl,
                        relayServerMsg.value),
                    SizedBox(height: 8),
                  ],
                  buildField(
                    translate('API Server'),
                    apiCtrl,
                    apiServerMsg.value,
                    validator: (v) {
                      if (v != null && v.isNotEmpty) {
                        if (!(v.startsWith('http://') ||
                            v.startsWith("https://"))) {
                          return translate("invalid_http");
                        }
                      }
                      return null;
                    },
                  ),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: isDesktop || isWeb ? labelWidth + labelSpacing : 0,
                    ),
                    child: ApiServerWarning(
                      controller: apiCtrl,
                      idController: idCtrl,
                      message: translate('api_server_connection_tip'),
                      emptyMessage: translate('api_server_empty_tip'),
                    ),
                  ),
                  SizedBox(height: 8),
                  buildField('Key', keyCtrl, ''),
                  if (isInProgress)
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(),
                    ),
                ],
              )),
        ),
      ),
      actions: [
        dialogButton('Cancel', onPressed: () {
          close();
        }, isOutline: true),
        dialogButton(
          'OK',
          onPressed: () async {
            if (await submit()) {
              close();
              showToast(translate('Successful'));
              upSetState?.call(() {});
            } else {
              showToast(translate('Failed'));
            }
          },
        ),
      ],
    );
  });
}

TextFormField serverSettingsTextFormField({
  required String label,
  required TextEditingController controller,
  required String errorMsg,
  String? Function(String?)? validator,
  bool autofocus = false,
  bool showLabelText = true,
  EdgeInsetsGeometry? contentPadding,
}) {
  return TextFormField(
    controller: controller,
    decoration: InputDecoration(
      labelText: showLabelText ? label : null,
      errorText: errorMsg.isEmpty ? null : errorMsg,
      contentPadding: contentPadding,
    ),
    validator: validator,
    autofocus: autofocus,
    keyboardType: TextInputType.visiblePassword,
    textCapitalization: TextCapitalization.none,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    enableIMEPersonalizedLearning: false,
    spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
  );
}

void setPrivacyModeDialog(
  OverlayDialogManager dialogManager,
  List<TToggleMenu> privacyModeList,
  RxString privacyModeState,
) async {
  dialogManager.dismissAll();
  dialogManager.show((setState, close, context) {
    return CustomAlertDialog(
      title: Text(translate('Privacy mode')),
      content: Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: privacyModeList
              .map((value) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: value.child,
                    value: value.value,
                    onChanged: value.onChanged,
                  ))
              .toList()),
    );
  }, backDismiss: true, clickMaskDismiss: true);
}
