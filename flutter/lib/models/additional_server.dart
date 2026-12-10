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

String canonicalizeAdditionalServerHost(String host) {
  final value = host.trim();
  if (value.isEmpty) return '';

  String canonicalPort(String port) => int.tryParse(port)?.toString() ?? port;

  String canonicalIpv6(String address) {
    final lower = address.toLowerCase();
    final halves = lower.split('::');
    if (halves.length > 2 || lower.contains('.')) return lower;
    final left = halves.first.isEmpty ? <String>[] : halves.first.split(':');
    final right = halves.length == 1 || halves.last.isEmpty
        ? <String>[]
        : halves.last.split(':');
    final groups = <int>[];
    for (final part in [...left, ...right]) {
      final group = int.tryParse(part, radix: 16);
      if (part.isEmpty || part.length > 4 || group == null) return lower;
      groups.add(group);
    }
    if (halves.length == 1 && groups.length != 8 ||
        halves.length == 2 && groups.length >= 8) {
      return lower;
    }
    final expanded = [
      ...left.map((part) => int.parse(part, radix: 16)),
      if (halves.length == 2) ...List<int>.filled(8 - groups.length, 0),
      ...right.map((part) => int.parse(part, radix: 16)),
    ];
    var bestStart = -1;
    var bestLength = 1;
    for (var i = 0; i < expanded.length;) {
      if (expanded[i] != 0) {
        i++;
        continue;
      }
      var end = i + 1;
      while (end < expanded.length && expanded[end] == 0) {
        end++;
      }
      if (end - i > bestLength) {
        bestStart = i;
        bestLength = end - i;
      }
      i = end;
    }
    final rendered = expanded.map((group) => group.toRadixString(16)).toList();
    if (bestStart < 0) return rendered.join(':');
    final before = rendered.take(bestStart).join(':');
    final after = rendered.skip(bestStart + bestLength).join(':');
    if (before.isEmpty && after.isEmpty) return '::';
    if (before.isEmpty) return '::$after';
    if (after.isEmpty) return '$before::';
    return '$before::$after';
  }

  if (value.startsWith('[')) {
    final end = value.indexOf(']');
    if (end < 0) return value.toLowerCase();
    final address = canonicalIpv6(value.substring(1, end));
    final suffix = value.substring(end + 1);
    final port = suffix.isEmpty
        ? '21116'
        : suffix.startsWith(':')
            ? canonicalPort(suffix.substring(1))
            : suffix;
    return '[$address]:$port';
  }

  final colon = value.lastIndexOf(':');
  if (colon >= 0 && value.indexOf(':') != colon) {
    return '[${canonicalIpv6(value)}]:21116';
  }
  if (colon < 0) return '${value.toLowerCase()}:21116';
  return '${value.substring(0, colon).toLowerCase()}:${canonicalPort(value.substring(colon + 1))}';
}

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
