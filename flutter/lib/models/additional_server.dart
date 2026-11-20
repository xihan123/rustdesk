import 'dart:convert';

import 'package:flutter/foundation.dart';

const additionalRendezvousServersOption = 'additional-rendezvous-servers';
const additionalRendezvousServerStatusOption =
    'additional-rendezvous-server-status';

final additionalServersChanged = ValueNotifier<int>(0);

void notifyAdditionalServersChanged() {
  additionalServersChanged.value++;
}

class AdditionalServer {
  const AdditionalServer({
    required this.host,
    this.relay = '',
    this.key = '',
    this.enabled = true,
  });

  final String host;
  final String relay;
  final String key;
  final bool enabled;

  factory AdditionalServer.fromJson(Map<String, dynamic> json) {
    final host = json['host'];
    final relay = json['relay'] ?? '';
    final key = json['key'] ?? '';
    final enabled = json['enabled'] ?? true;
    if (host is! String ||
        relay is! String ||
        key is! String ||
        enabled is! bool) {
      throw const FormatException('Invalid additional server');
    }
    return AdditionalServer(
      host: host,
      relay: relay,
      key: key,
      enabled: enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'host': host,
        'relay': relay,
        'key': key,
        'enabled': enabled,
      };
}

List<AdditionalServer> decodeAdditionalServers(String value) {
  final decoded = jsonDecode(value);
  if (decoded is! List) {
    throw const FormatException('Additional servers must be an array');
  }
  return decoded
      .map((entry) => entry is Map<String, dynamic>
          ? AdditionalServer.fromJson(entry)
          : throw const FormatException('Invalid additional server'))
      .toList();
}

String encodeAdditionalServers(List<AdditionalServer> servers) =>
    jsonEncode(servers);

AdditionalServer decodeAdditionalServerConfig(String value) {
  final input = value.trim();
  final json = input.startsWith('{')
      ? input
      : utf8.decode(
          base64Decode(base64.normalize(input.split('').reversed.join())),
          allowMalformed: true,
        );
  final decoded = jsonDecode(json);
  if (decoded is Map<String, dynamic>) {
    final server = AdditionalServer.fromJson(decoded);
    if (server.host.trim().isNotEmpty) return server;
  }
  throw const FormatException('Invalid additional server');
}

String encodeAdditionalServerConfig({
  required String host,
  required String relay,
  required String key,
}) =>
    jsonEncode({'host': host.trim(), 'relay': relay.trim(), 'key': key.trim()});

String connectIdToAdditionalServer(String id, String? host) {
  if (host == null || host.isEmpty) return id;
  final remoteId = id.endsWith('/r') || id.endsWith(r'\r')
      ? id.substring(0, id.length - 2)
      : id;
  if (!RegExp(r'^(?:\d+|[a-zA-Z][\w-]{5,15})$').hasMatch(remoteId)) {
    return id;
  }
  return '$id@$host?additional=1';
}

String displayIdFromConnectId(String id) {
  const marker = '?additional=1';
  if (!id.endsWith(marker)) return id;
  final routedId = id.substring(0, id.length - marker.length);
  final hostSeparator = routedId.lastIndexOf('@');
  if (hostSeparator < 0) return id;
  final remoteId = routedId.substring(0, hostSeparator);
  final plainId = remoteId.endsWith('/r') || remoteId.endsWith(r'\r')
      ? remoteId.substring(0, remoteId.length - 2)
      : remoteId;
  return RegExp(r'^(?:\d+|[a-zA-Z][\w-]{5,15})$').hasMatch(plainId)
      ? remoteId
      : id;
}
