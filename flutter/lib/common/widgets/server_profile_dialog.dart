import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/server_profile_status.dart';
import 'package:flutter_hbb/models/server_profile.dart';

Future<ServerConfig?> _readProfileClipboard() async {
  try {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || text.trim().isEmpty) {
      showToast(translate('Clipboard is empty'));
      return null;
    }
    return ServerConfig.decode(text);
  } catch (_) {
    showToast(translate('Invalid server configuration'));
    return null;
  }
}

Future<void> _copyProfileConfig(ServerConfig config) async {
  try {
    await Clipboard.setData(ClipboardData(text: config.encode()));
    showToast(translate('Export server configuration successfully'));
  } on Exception {
    showToast(translate('Failed'));
  }
}

Widget _profileField({
  required String label,
  required TextEditingController controller,
  String? errorText,
  bool autofocus = false,
}) {
  return TextFormField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: TextInputType.visiblePassword,
    textCapitalization: TextCapitalization.none,
    autocorrect: false,
    enableSuggestions: false,
    decoration: InputDecoration(
      labelText: label,
      errorText: errorText?.isEmpty == true ? null : errorText,
    ),
  );
}

Future<bool> _showServerProfileEditor(
  OverlayDialogManager dialogManager,
  ServerProfile? profile,
  Future<bool> Function(ServerProfile) onSave,
) async {
  final nameController = TextEditingController(
      text: profile == null
          ? ''
          : (profile.name.trim().isEmpty ? profile.address : profile.name));
  final hostController =
      TextEditingController(text: profile?.config.idServer ?? '');
  final relayController =
      TextEditingController(text: profile?.config.relayServer ?? '');
  final apiController =
      TextEditingController(text: profile?.config.apiServer ?? '');
  final keyController = TextEditingController(text: profile?.config.key ?? '');
  var saved = false;
  var isSaving = false;
  var isOpen = true;
  var nameError = '';
  var apiError = '';

  try {
    await dialogManager.show((setState, close, context) {
      Future<void> paste() async {
        if (isSaving) return;
        final config = await _readProfileClipboard();
        if (!isOpen || config == null) return;
        hostController.text = config.idServer;
        relayController.text = config.relayServer;
        apiController.text = config.apiServer;
        keyController.text = config.key;
        setState(() {
          apiError = '';
        });
      }

      Future<void> submit() async {
        final name = nameController.text.trim();
        final api = apiController.text.trim();
        if (api.isNotEmpty &&
            !(api.startsWith('http://') || api.startsWith('https://'))) {
          setState(() => apiError = translate('invalid_http'));
          return;
        }
        setState(() {
          nameError = '';
          apiError = '';
          isSaving = true;
        });
        try {
          final result = await onSave(ServerProfile(
            name,
            ServerConfig(
              idServer: hostController.text,
              relayServer: relayController.text,
              apiServer: api,
              key: keyController.text,
            ),
            enabled: profile?.enabled ?? true,
          ));
          if (result) {
            saved = true;
            close();
          }
        } catch (error) {
          if (isOpen) setState(() => nameError = error.toString());
        } finally {
          if (isOpen) setState(() => isSaving = false);
        }
      }

      final title =
          profile == null ? 'Add server profile' : 'Edit server profile';
      return CustomAlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(translate(title))),
            IconButton(
              tooltip: translate('Import server config'),
              onPressed: isSaving ? null : paste,
              icon: const Icon(Icons.paste),
            ),
            IconButton(
              tooltip: translate('Export Server Config'),
              onPressed: isSaving
                  ? null
                  : () => _copyProfileConfig(ServerConfig(
                        idServer: hostController.text,
                        relayServer: relayController.text,
                        apiServer: apiController.text,
                        key: keyController.text,
                      )),
              icon: const Icon(Icons.copy),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 500,
            maxHeight: MediaQuery.sizeOf(context).height * .55,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _profileField(
                  label: translate('Name'),
                  controller: nameController,
                  errorText: nameError,
                  autofocus: true,
                ),
                const SizedBox(height: 8),
                _profileField(
                  label: translate('Server address'),
                  controller: hostController,
                ),
                const SizedBox(height: 8),
                _profileField(
                  label: translate('Relay Server'),
                  controller: relayController,
                ),
                const SizedBox(height: 8),
                _profileField(
                  label: translate('API Server'),
                  controller: apiController,
                  errorText: apiError,
                ),
                const SizedBox(height: 8),
                _profileField(
                  label: translate('Key'),
                  controller: keyController,
                ),
                if (isSaving)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          dialogButton(
            'Cancel',
            onPressed: isSaving ? null : close,
            isOutline: true,
          ),
          dialogButton('OK', onPressed: isSaving ? null : submit),
        ],
        onCancel: close,
        preserveFocus: true,
      );
    }, backDismiss: true);
  } finally {
    isOpen = false;
    nameController.dispose();
    hostController.dispose();
    relayController.dispose();
    apiController.dispose();
    keyController.dispose();
  }
  return saved;
}

Future<void> showServerProfileSettings(
  OverlayDialogManager dialogManager, {
  VoidCallback? onChanged,
}) async {
  if (!canManageServerProfiles()) {
    showToast(translate('This setting is fixed by your administrator.'));
    return;
  }

  ServerConfig current;
  List<ServerProfile> profiles;
  try {
    final loaded = await loadServerProfiles();
    if (loaded.migrated) {
      current = loaded.current;
      profiles = [...loaded.profiles];
    } else {
      await saveServerProfiles(loaded.profiles);
      final migrated = await loadServerProfiles();
      current = migrated.current;
      profiles = [...migrated.profiles];
    }
  } on Exception {
    showToast(translate('Invalid server configuration'));
    return;
  }

  var isSaving = false;
  var isOpen = true;
  try {
    await dialogManager.show((setState, close, context) {
      Future<bool> save(List<ServerProfile> updated) async {
        if (isSaving) return false;
        setState(() => isSaving = true);
        try {
          await saveServerProfiles(updated);
          final loaded = await loadServerProfiles();
          if (isOpen) {
            setState(() => profiles = [...loaded.profiles]);
            onChanged?.call();
          }
          return true;
        } catch (error) {
          showToast(error.toString());
          return false;
        } finally {
          if (isOpen) setState(() => isSaving = false);
        }
      }

      Future<void> edit({int? index, ServerProfile? initial}) async {
        if (isSaving) return;
        final original = initial ?? (index == null ? null : profiles[index]);
        final result = await _showServerProfileEditor(
          dialogManager,
          original,
          (updated) {
            final next = [...profiles];
            if (index == null) {
              next.add(updated);
            } else {
              next[index] = updated;
            }
            return save(next);
          },
        );
        if (result && isOpen) setState(() {});
      }

      Future<void> remove(int index) async {
        if (index < 0 ||
            index >= profiles.length ||
            profiles[index].matches(current)) {
          return;
        }
        final next = [...profiles]..removeAt(index);
        await save(next);
      }

      Future<void> setEnabled(int index, bool enabled) async {
        if (index < 0 || index >= profiles.length) return;
        final profile = profiles[index];
        if (profile.config.idServer.trim().isEmpty ||
            profile.matches(current) ||
            profile.enabled == enabled) {
          return;
        }
        final next = [...profiles];
        next[index] = profile.copyWith(enabled: enabled);
        await save(next);
      }

      return CustomAlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(translate('Server profiles'))),
            IconButton(
              tooltip: translate('Copy current'),
              onPressed: isSaving
                  ? null
                  : () => edit(
                        initial: ServerProfile(
                          '',
                          ServerConfig(
                            idServer: current.idServer,
                            relayServer: current.relayServer,
                            apiServer: current.apiServer,
                            key: current.key,
                          ),
                        ),
                      ),
              icon: const Icon(Icons.content_copy),
            ),
            IconButton(
              tooltip: translate('Add'),
              onPressed: isSaving ? null : () => edit(),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        content: ServerProfileStatusView(
          current: current,
          refreshKey: profiles,
          refreshInterval: const Duration(seconds: 5),
          builder: (context, snapshot) => ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 500,
              maxHeight: MediaQuery.sizeOf(context).height * .6,
            ),
            child: profiles.isEmpty
                ? Text(translate('No server profiles'))
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...profiles.asMap().entries.map((entry) {
                          final index = entry.key;
                          final profile = entry.value;
                          final isCurrent = profile.matches(current);
                          final isExplicit =
                              profile.config.idServer.trim().isNotEmpty;
                          final status = buildServerProfileStatusText(context,
                              isExplicit ? snapshot.statusFor(profile) : null);
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  profile.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  profile.address,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  softWrap: true,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (!isExplicit)
                                  Text(
                                    translate(
                                        'This profile is used only when selected.'),
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                if (status != null) status,
                                Wrap(
                                  alignment: WrapAlignment.end,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 4,
                                  runSpacing: 2,
                                  children: [
                                    if (isExplicit && !isCurrent)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(translate('Enable')),
                                          Switch(
                                            value: profile.enabled,
                                            onChanged: isSaving
                                                ? null
                                                : (value) =>
                                                    setEnabled(index, value),
                                          ),
                                        ],
                                      ),
                                    IconButton(
                                      tooltip:
                                          translate('Export Server Config'),
                                      onPressed: isSaving
                                          ? null
                                          : () => _copyProfileConfig(
                                              profile.config),
                                      icon: const Icon(Icons.copy_outlined),
                                    ),
                                    IconButton(
                                      tooltip: translate('Edit'),
                                      onPressed: isSaving
                                          ? null
                                          : () => edit(index: index),
                                      icon: const Icon(Icons.edit_outlined),
                                    ),
                                    IconButton(
                                      tooltip: translate('Delete'),
                                      onPressed: isSaving || isCurrent
                                          ? null
                                          : () => remove(index),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                                if (index != profiles.length - 1)
                                  const Divider(height: 1),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
          ),
        ),
        actions: [
          dialogButton(
            'Close',
            onPressed: isSaving ? null : close,
            isOutline: true,
          ),
        ],
        onCancel: close,
        preserveFocus: true,
      );
    }, backDismiss: true);
  } finally {
    isOpen = false;
  }
}
