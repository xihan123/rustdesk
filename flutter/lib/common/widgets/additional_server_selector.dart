import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class AdditionalServerSelector extends StatefulWidget {
  const AdditionalServerSelector(
      {Key? key, required this.onChanged, this.horizontalPadding = 0})
      : super(key: key);

  final ValueChanged<String?> onChanged;
  final double horizontalPadding;

  @override
  State<AdditionalServerSelector> createState() =>
      _AdditionalServerSelectorState();
}

class _AdditionalServerSelectorState extends State<AdditionalServerSelector>
    with WidgetsBindingObserver {
  List<AdditionalServer> _servers = [];
  Map<String, String> _statuses = {};
  String? _selectedHost;
  bool _loaded = false;
  bool _isResumed = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    additionalServersChanged.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    WidgetsBinding.instance.removeObserver(this);
    additionalServersChanged.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => _load();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isResumed = state == AppLifecycleState.resumed;
    if (_isResumed) {
      _load();
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _load() async {
    try {
      final rawServers =
          await bind.mainGetOption(key: additionalRendezvousServersOption);
      final rawStatuses =
          await bind.mainGetOption(key: additionalRendezvousServerStatusOption);
      final servers =
          decodeAdditionalServers(rawServers.isEmpty ? '[]' : rawServers);
      final statuses = rawStatuses.isEmpty
          ? <String, String>{}
          : (jsonDecode(rawStatuses) as Map<String, dynamic>)
              .map((host, status) => MapEntry(host, status.toString()));
      if (mounted) {
        final oldSelectedHost = _selectedHost;
        final selectedHost = oldSelectedHost != null &&
                servers.any((server) =>
                    server.host == oldSelectedHost && server.enabled)
            ? oldSelectedHost
            : null;
        _updatePolling(servers);
        final serversChanged = encodeAdditionalServers(servers) !=
            encodeAdditionalServers(_servers);
        final statusesChanged = !mapEquals(statuses, _statuses);
        final selectionChanged = oldSelectedHost != selectedHost;
        if (!_loaded || serversChanged || statusesChanged || selectionChanged) {
          setState(() {
            _servers = servers;
            _statuses = statuses;
            _selectedHost = selectedHost;
            _loaded = true;
          });
        }
        if (oldSelectedHost != selectedHost) widget.onChanged(selectedHost);
      }
    } catch (error) {
      debugPrint('Failed to load additional servers: $error');
      if (mounted && !_loaded) setState(() => _loaded = true);
    }
  }

  void _updatePolling(List<AdditionalServer> servers) {
    final shouldPoll =
        !isWeb && _isResumed && servers.any((server) => server.enabled);
    if (!shouldPoll) {
      _pollTimer?.cancel();
      _pollTimer = null;
    } else {
      _pollTimer ??=
          Timer.periodic(const Duration(seconds: 3), (_) => _load());
    }
  }

  String _statusLabel(String? status) => switch (status) {
        'online' => translate('Online'),
        'offline' => translate('Offline'),
        'not-deployed' => translate('Not deployed'),
        'id-conflict' => translate('ID conflict'),
        'unsupported' => translate('Unsupported'),
        _ => '',
      };

  Color _statusColor(String? status, BuildContext context) => switch (status) {
        'online' => Colors.green,
        'offline' => Theme.of(context).disabledColor,
        'not-deployed' => Colors.orange,
        'id-conflict' => Theme.of(context).colorScheme.error,
        _ => Theme.of(context).disabledColor,
      };

  Widget _serverItem(String host, BuildContext context) {
    final status = _statuses[host];
    final label = _statusLabel(status);
    return Row(
      children: [
        Expanded(child: Text(host, overflow: TextOverflow.ellipsis)),
        if (label.isNotEmpty) ...[
          const SizedBox(width: 8),
          Icon(Icons.circle, size: 8, color: _statusColor(status, context)),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: _statusColor(status, context))),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isWeb || !_loaded) return const SizedBox.shrink();
    final enabled = _servers.where((server) => server.enabled).toList();
    if (enabled.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(
        top: 8,
        left: widget.horizontalPadding,
        right: widget.horizontalPadding,
      ),
      child: Row(
        children: [
          Text(translate('Server')),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _selectedHost ?? '',
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(translate('Default server')),
                  ),
                  ...enabled.map((server) => DropdownMenuItem(
                        value: server.host,
                        child: _serverItem(server.host, context),
                      )),
                ],
                onTap: () => _load(),
                onChanged: (host) {
                  final value = host == null || host.isEmpty ? null : host;
                  setState(() => _selectedHost = value);
                  widget.onChanged(value);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
