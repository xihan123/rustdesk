import 'dart:convert';

import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_profile.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProfileBinding extends Fake implements RustdeskImpl {
  _ProfileBinding(this.options);

  final Map<String, String> options;

  @override
  Future<String> mainGetOption({required String key, dynamic hint}) async =>
      options[key] ?? '';
}

void main() {
  const profileJson = {
    'name': 'Edge',
    'host': 'edge.example:21116',
    'relay': '',
    'api': '',
    'key': '',
  };

  test('server profiles default enabled and preserve a disabled state', () {
    expect(ServerProfile.fromJson(profileJson).enabled, isTrue);

    final disabled = ServerProfile.fromJson({
      ...profileJson,
      'enabled': false,
    });
    expect(disabled.enabled, isFalse);
    expect(ServerProfile.fromJson(disabled.toJson()).enabled, isFalse);
  });

  test('server profiles reject a non-boolean enabled value', () {
    expect(
      () => ServerProfile.fromJson({...profileJson, 'enabled': 'false'}),
      throwsFormatException,
    );
  });

  test('legacy migration preserves disabled additional servers', () async {
    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'main.example:21116',
      'relay-server': '',
      'api-server': '',
      'key': '',
      serverProfilesOption: '',
      additionalRendezvousServersOption: encodeAdditionalServers(const [
        AdditionalServer(host: 'edge.example:21116', enabled: false),
      ]),
    }));

    final loaded = await loadServerProfiles();
    final legacy = loaded.profiles.singleWhere(
        (profile) => profile.config.idServer == 'edge.example:21116');
    expect(legacy.enabled, isFalse);
  });

  test('manual IDs use the selected saved profile host', () async {
    final profiles = jsonEncode([
      {
        'name': 'Default',
        'host': '',
        'relay': '',
        'api': '',
        'key': '',
      },
      {...profileJson, 'name': 'A', 'host': 'a.example:21116'},
      {...profileJson, 'name': 'B', 'host': 'b.example:21116'},
    ]);
    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'a.example:21116',
      serverProfilesOption: profiles,
    }));

    expect(await connectIdToCurrentServerProfile('123456789'),
        '123456789@a.example:21116');

    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'b.example:21116',
      serverProfilesOption: profiles,
    }));
    expect(await connectIdToCurrentServerProfile('123456789'),
        '123456789@b.example:21116');
  });

  test('default and one custom profile enable scoped manual IDs', () async {
    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'a.example:21116',
      serverProfilesOption: jsonEncode([
        {
          'name': 'Default',
          'host': '',
          'relay': '',
          'api': '',
          'key': '',
        },
        {...profileJson, 'name': 'A', 'host': 'a.example:21116'},
      ]),
    }));

    expect(await connectIdToCurrentServerProfile('123456789'),
        '123456789@a.example:21116');
  });

  test('manual ID association leaves explicit, direct, and unconfigured IDs',
      () async {
    const profiles = '[{"name":"A","host":"a.example:21116",'
        '"relay":"","api":"","key":""},'
        '{"name":"B","host":"b.example:21116",'
        '"relay":"","api":"","key":""}]';
    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'a.example:21116',
      serverProfilesOption: profiles,
    }));

    for (final id in [
      '123456789@external.example',
      '123456789?key=abc',
      '192.168.1.10',
      '192.168.1.10:21116',
    ]) {
      expect(await connectIdToCurrentServerProfile(id), id);
    }

    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'unsaved.example:21116',
      serverProfilesOption: profiles,
    }));
    expect(await connectIdToCurrentServerProfile('123456789'), '123456789');

    platformFFI.setBindingForTesting(_ProfileBinding({
      'custom-rendezvous-server': 'a.example:21116',
      serverProfilesOption: '',
      additionalRendezvousServersOption: encodeAdditionalServers(const [
        AdditionalServer(host: 'b.example:21116'),
      ]),
    }));
    expect(await connectIdToCurrentServerProfile('123456789'), '123456789');
  });
}
