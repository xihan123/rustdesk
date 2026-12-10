import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/common/widgets/server_profile_dialog.dart';
import 'package:flutter_hbb/common/widgets/server_profile_status.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_profile.dart';

class ServerProfileSelector extends StatefulWidget {
  const ServerProfileSelector({Key? key, this.horizontalPadding = 0})
      : super(key: key);

  final double horizontalPadding;

  @override
  State<ServerProfileSelector> createState() => _ServerProfileSelectorState();
}

class _ServerProfileSelectorState extends State<ServerProfileSelector> {
  ServerConfig _current = ServerConfig();
  List<ServerProfile> _profiles = [];
  var _loaded = false;
  var _applying = false;
  var _loadId = 0;
  var _locked = isDesktop && bind.mainIsInstalled();

  @override
  void initState() {
    super.initState();
    serverProfilesChanged.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    serverProfilesChanged.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => unawaited(_load());

  Future<void> _load() async {
    final loadId = ++_loadId;
    try {
      final result = await loadServerProfiles();
      if (mounted && loadId == _loadId) {
        setState(() {
          _current = result.current;
          _profiles = result.profiles;
          _loaded = true;
        });
      }
    } catch (error) {
      debugPrint('Failed to load server profiles: $error');
      if (mounted && loadId == _loadId) setState(() => _loaded = true);
    }
  }

  int? get _activeIndex {
    final profiles = _selectableProfiles;
    for (var i = 0; i < profiles.length; i++) {
      if (profiles[i].matches(_current)) return i;
    }
    return null;
  }

  List<ServerProfile> get _selectableProfiles =>
      _profiles.where((profile) => profile.enabled).toList();

  Future<void> _apply(int? index) async {
    final profiles = _selectableProfiles;
    if (_locked ||
        !canManageServerProfiles() ||
        index == null ||
        index < 0 ||
        index >= profiles.length ||
        _applying) {
      return;
    }
    setState(() => _applying = true);
    try {
      await applyServerProfile(profiles[index]);
    } catch (error) {
      showToast(error.toString());
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        await _load();
      }
    }
  }

  Future<void> _unlock() async {
    final unlockPin = bind.mainGetUnlockPin();
    if (unlockPin.isEmpty || isUnlockPinDisabled()) {
      if (await callMainCheckSuperUserPermission() && mounted) {
        setState(() => _locked = false);
      }
    } else {
      checkUnlockPinDialog(unlockPin, () {
        if (mounted) setState(() => _locked = false);
      });
    }
  }

  Widget _profileItem(
    ServerProfile profile,
    ServerProfileStatusSnapshot snapshot,
  ) {
    final status = buildServerProfileStatusText(
      context,
      snapshot.statusFor(profile),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(profile.label, maxLines: 1, overflow: TextOverflow.ellipsis),
        Text(
          profile.address,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (status != null) status,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || !canViewServerProfiles()) {
      return const SizedBox.shrink();
    }
    final activeIndex = _activeIndex;
    final profiles = _selectableProfiles;
    return ServerProfileStatusView(
      current: _current,
      refreshKey: _profiles,
      refreshInterval: const Duration(seconds: 5),
      builder: (context, snapshot) => Padding(
        padding: EdgeInsets.only(
          top: 8,
          left: widget.horizontalPadding,
          right: widget.horizontalPadding,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.dns_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        translate('Current server'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        ServerProfile('', _current).address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (buildServerProfileStatusText(
                              context, snapshot.currentStatus) !=
                          null)
                        buildServerProfileStatusText(
                            context, snapshot.currentStatus)!,
                      if (activeIndex != null &&
                          profiles[activeIndex].name.trim().isNotEmpty)
                        Text(
                          profiles[activeIndex].name.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                if (_locked)
                  IconButton(
                    tooltip: translate('Unlock Network Settings'),
                    onPressed: _unlock,
                    icon: const Icon(Icons.lock_outline),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: profiles.isEmpty
                      ? Text(
                          translate('No server profiles'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            isExpanded: true,
                            itemHeight: null,
                            value: activeIndex,
                            hint: Text(
                              translate('Select server profile'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            items: [
                              for (var i = 0; i < profiles.length; i++)
                                DropdownMenuItem<int>(
                                  value: i,
                                  child: _profileItem(profiles[i], snapshot),
                                ),
                            ],
                            onChanged: _locked ||
                                    !canManageServerProfiles() ||
                                    _applying
                                ? null
                                : _apply,
                          ),
                        ),
                ),
                IconButton(
                  tooltip: translate('Server profiles'),
                  onPressed: _locked || !canManageServerProfiles() || _applying
                      ? null
                      : () => showServerProfileSettings(gFFI.dialogManager),
                  icon: const Icon(Icons.settings_outlined),
                ),
                if (_applying)
                  const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            if (_locked)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _unlock,
                  icon: const Icon(Icons.security, size: 18),
                  label: Text(translate('Unlock Network Settings')),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
