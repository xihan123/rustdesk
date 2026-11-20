import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_profile.dart';

class ServerProfileStatusSnapshot {
  ServerProfileStatusSnapshot({
    required this.additional,
    required this.primary,
    required this.current,
  });

  final Map<String, String> additional;
  final String? primary;
  final ServerConfig current;

  String? statusFor(ServerProfile profile) {
    if (profile.matches(current)) return primary;
    if (!profile.enabled) return null;
    if (profile.config.idServer.trim().isEmpty) return null;
    return additional[
        canonicalizeAdditionalServerHost(profile.config.idServer)];
  }

  String? get currentStatus => primary;
}

class ServerProfileStatusView extends StatefulWidget {
  const ServerProfileStatusView({
    Key? key,
    required this.current,
    required this.refreshKey,
    required this.builder,
    this.refreshInterval,
  }) : super(key: key);

  final ServerConfig current;
  final Object refreshKey;
  final Duration? refreshInterval;
  final Widget Function(
      BuildContext context, ServerProfileStatusSnapshot snapshot) builder;

  @override
  State<ServerProfileStatusView> createState() =>
      _ServerProfileStatusViewState();
}

class _ServerProfileStatusViewState extends State<ServerProfileStatusView> {
  ServerProfileStatusSnapshot _snapshot = ServerProfileStatusSnapshot(
    additional: {},
    primary: null,
    current: ServerConfig(),
  );
  Timer? _timer;
  var _loadId = 0;

  @override
  void initState() {
    super.initState();
    _snapshot = ServerProfileStatusSnapshot(
      additional: const {},
      primary: null,
      current: widget.current,
    );
    _load();
    final interval = widget.refreshInterval;
    if (interval != null) {
      _timer = Timer.periodic(interval, (_) => unawaited(_load()));
    }
  }

  @override
  void didUpdateWidget(covariant ServerProfileStatusView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshKey != widget.refreshKey ||
        !_sameConfig(oldWidget.current, widget.current)) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final loadId = ++_loadId;
    var additional = <String, String>{};
    String? primaryStatus;
    try {
      final raw =
          await bind.mainGetOption(key: additionalRendezvousServerStatusOption);
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        additional = {
          for (final entry in decoded.entries)
            if (entry.value is String)
              canonicalizeAdditionalServerHost(entry.key):
                  entry.value as String,
        };
      }
    } catch (_) {}
    try {
      final decoded = jsonDecode(await bind.mainGetConnectStatus());
      if (decoded is Map<String, dynamic>) {
        final statusNum = decoded['status_num'];
        if (statusNum is int) {
          primaryStatus = statusNum > 0
              ? 'online'
              : statusNum == 0
                  ? 'connecting'
                  : 'offline';
        }
      }
    } catch (_) {}
    if (!mounted || loadId != _loadId) return;
    setState(() {
      _snapshot = ServerProfileStatusSnapshot(
        additional: additional,
        primary: primaryStatus,
        current: widget.current,
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _snapshot);
}

bool _sameConfig(ServerConfig a, ServerConfig b) =>
    a.idServer == b.idServer &&
    a.relayServer == b.relayServer &&
    a.apiServer == b.apiServer &&
    a.key == b.key;

String? serverProfileStatusLabel(String? status) {
  switch (status) {
    case 'online':
      return translate('Online');
    case 'offline':
      return translate('Offline');
    case 'connecting':
      return translate('connecting_status');
    case 'id-conflict':
      return translate('ID conflict');
    case 'not-deployed':
      return translate('Not deployed');
    case 'unsupported':
      return translate('server_not_support');
    default:
      return null;
  }
}

Widget? buildServerProfileStatusText(
  BuildContext context,
  String? status,
) {
  final label = serverProfileStatusLabel(status);
  if (label == null) return null;
  return Text(label, style: Theme.of(context).textTheme.bodySmall);
}
