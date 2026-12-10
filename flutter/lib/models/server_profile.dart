import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../common.dart';
import '../consts.dart';
import 'additional_server.dart';
import 'platform_model.dart';

const serverProfilesOption = 'server-profiles';
const applyServerProfileOption = 'apply-server-profile';
const _configKeys = [
  'custom-rendezvous-server',
  'relay-server',
  'api-server',
  'key'
];

bool canManageServerProfiles() =>
    !isWeb &&
    !bind.isDisableSettings() &&
    bind.mainGetBuildinOption(key: kOptionHideServerSetting) != 'Y' &&
    bind.mainGetBuildinOption(key: kOptionHideNetworkSetting) != 'Y' &&
    ![
      serverProfilesOption,
      applyServerProfileOption,
      additionalRendezvousServersOption,
      ..._configKeys,
    ].any((key) => isOptionFixed(key) == true);

bool canViewServerProfiles() =>
    !isWeb &&
    !bind.isDisableSettings() &&
    bind.mainGetBuildinOption(key: kOptionHideServerSetting) != 'Y' &&
    bind.mainGetBuildinOption(key: kOptionHideNetworkSetting) != 'Y';

class ServerProfile {
  ServerProfile(this.name, this.config, {this.enabled = true});

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final host = json['host'];
    final relay = json['relay'];
    final api = json['api'];
    final key = json['key'];
    final enabled = json['enabled'] ?? true;
    if ([name, host, relay, api, key].any((value) => value is! String) ||
        enabled is! bool) {
      throw const FormatException('Invalid server profile');
    }
    return ServerProfile(
      name as String,
      ServerConfig(
        idServer: host as String,
        relayServer: relay as String,
        apiServer: api as String,
        key: key as String,
      ),
      enabled: enabled,
    );
  }

  final String name;
  final ServerConfig config;
  final bool enabled;

  ServerProfile copyWith({String? name, ServerConfig? config, bool? enabled}) =>
      ServerProfile(name ?? this.name, config ?? this.config,
          enabled: enabled ?? this.enabled);

  String get label => name.trim().isEmpty ? address : name.trim();

  String get address =>
      config.idServer.isEmpty ? translate('Default server') : config.idServer;

  bool matches(ServerConfig other) =>
      config.idServer == other.idServer &&
      config.relayServer == other.relayServer &&
      config.apiServer == other.apiServer &&
      config.key == other.key;

  Map<String, dynamic> toJson() => {
        'name': name,
        'host': config.idServer,
        'relay': config.relayServer,
        'api': config.apiServer,
        'key': config.key,
        'enabled': enabled,
      };
}

Future<({ServerConfig current, List<ServerProfile> profiles, bool migrated})>
    loadServerProfiles() async {
  final values = await Future.wait([
    for (final key in _configKeys) bind.mainGetOption(key: key),
    bind.mainGetOption(key: serverProfilesOption),
  ]);
  final current = ServerConfig(
    idServer: values[0],
    relayServer: values[1],
    apiServer: values[2],
    key: values[3],
  );
  final raw = values[4];
  if (raw.isNotEmpty) {
    final decoded = jsonDecode(raw);
    if (decoded is! List ||
        decoded.any((entry) => entry is! Map<String, dynamic>)) {
      throw const FormatException('Invalid server profiles');
    }
    final profiles = decoded
        .map((entry) => ServerProfile.fromJson(entry as Map<String, dynamic>))
        .toList();
    return (current: current, profiles: profiles, migrated: true);
  }
  final legacy =
      await bind.mainGetOption(key: additionalRendezvousServersOption);
  final profiles = <ServerProfile>[
    ServerProfile(
      current.idServer.isEmpty ? translate('Default server') : current.idServer,
      current,
    ),
    if (legacy.isNotEmpty)
      for (final server in decodeAdditionalServers(legacy))
        if (!ServerProfile(
          server.host,
          ServerConfig(
            idServer: server.host,
            relayServer: server.relay,
            key: server.key,
          ),
        ).matches(current))
          ServerProfile(
            server.host,
            ServerConfig(
              idServer: server.host,
              relayServer: server.relay,
              key: server.key,
            ),
            enabled: server.enabled,
          ),
  ];
  return (current: current, profiles: profiles, migrated: false);
}

Future<String> connectIdToCurrentServerProfile(String id) async {
  if (id.isEmpty) return id;
  if (connectIdToAdditionalServer(id, 'profile-check') == id) return id;
  try {
    final result = await loadServerProfiles();
    final enabledProfiles =
        result.profiles.where((profile) => profile.enabled).toList();
    final host = result.current.idServer.trim();
    if (!result.migrated ||
        enabledProfiles.map((profile) => profile.config.idServer).toSet().length <=
            1 ||
        !enabledProfiles.any((profile) => profile.matches(result.current)) ||
        host.isEmpty) {
      return id;
    }
    final routed = connectIdToAdditionalServer(id, host);
    const marker = '?additional=1';
    return routed.endsWith(marker)
        ? routed.substring(0, routed.length - marker.length)
        : routed;
  } catch (error) {
    debugPrint('Failed to associate peer with the current server profile: $error');
    return id;
  }
}

Future<void> saveServerProfiles(List<ServerProfile> profiles) async {
  await bind.mainSetOption(
      key: serverProfilesOption, value: jsonEncode(profiles));
  notifyServerProfilesChanged();
}

Future<void> applyServerProfile(ServerProfile profile) async {
  final oldApiServer = await bind.mainGetApiServer();
  await bind.mainSetOption(
      key: applyServerProfileOption, value: jsonEncode(profile));
  final newApiServer = await bind.mainGetApiServer();
  if (oldApiServer.isNotEmpty &&
      oldApiServer != newApiServer &&
      gFFI.userModel.isLogin) {
    gFFI.userModel.logOut(apiServer: oldApiServer);
  }
  notifyServerProfilesChanged();
}
