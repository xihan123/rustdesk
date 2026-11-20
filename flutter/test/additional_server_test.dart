import 'dart:convert';

import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const publicKey = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';

  test('additional server lists preserve all profiles and their enabled state',
      () {
    final copied = encodeAdditionalServers(const [
      AdditionalServer(host: 'first.example:21116'),
      AdditionalServer(
        host: 'edge.example:21116',
        relay: 'relay.example:21117',
        key: publicKey,
        enabled: false,
      ),
    ]);

    expect(decodeAdditionalServers(copied).map((server) => server.toJson()), [
      {'host': 'first.example:21116', 'relay': '', 'key': '', 'enabled': true},
      {
        'host': 'edge.example:21116',
        'relay': 'relay.example:21117',
        'key': publicKey,
        'enabled': false,
      },
    ]);
  });

  test('server status host keys normalize hostnames and IPv6 endpoints', () {
    expect(canonicalizeAdditionalServerHost(' HBBS.Example.COM '),
        'hbbs.example.com:21116');
    expect(canonicalizeAdditionalServerHost('EDGE.Example:021118'),
        'edge.example:21118');
    expect(canonicalizeAdditionalServerHost('[2001:0DB8:0:0::1]'),
        '[2001:db8::1]:21116');
    expect(
        canonicalizeAdditionalServerHost('2001:db8::1'), '[2001:db8::1]:21116');
  });

  test('single server config accepts clipboard JSON and RustDesk share strings',
      () {
    final copied = encodeAdditionalServerConfig(
      host: 'edge.example',
      relay: 'relay.example',
      key: publicKey,
    );
    const legacyWithApiServer =
        '=0nI9EUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFUQBFkI6ISeltm'
        'IsISZsBXbhhXZukGch9yL6MHc0RHaiojIpBXYiwiIlxGctFGel5SehxWZyJiOikXYsVmciwi'
        'IlxGctFGel5SZnRWZiojI0N3boJye';

    expect(jsonDecode(copied), {
      'host': 'edge.example',
      'relay': 'relay.example',
      'key': publicKey,
    });
    for (final text in [copied, legacyWithApiServer]) {
      final server = decodeAdditionalServerConfig(text);
      expect((server.host, server.relay, server.key),
          ('edge.example', 'relay.example', publicKey));
    }
  });

  test('malformed clipboard configuration cannot produce a partial profile',
      () {
    expect(
      () => decodeAdditionalServers('[{"host":"edge.example"}, {"host":42}]'),
      throwsFormatException,
    );
    expect(
      () =>
          decodeAdditionalServerConfig('{"host":" ","relay":"relay.example"}'),
      throwsFormatException,
    );
  });

  test('routes numeric and custom IDs and restores their display values', () {
    for (final id in ['123456789', 'custom-123/r', r'custom-123\r']) {
      final routed = connectIdToAdditionalServer(id, 'edge.example:21116');

      expect(routed, '$id@edge.example:21116?additional=1');
      expect(displayIdFromConnectId(routed), id);
    }
  });

  test('keeps the selected additional server separate between connects', () {
    final lastRemoteId = connectIdToAdditionalServer('123456789', 'a.example');
    final reloadedDisplayId = displayIdFromConnectId(lastRemoteId);
    final routedB = connectIdToAdditionalServer(reloadedDisplayId, 'b.example');

    expect(reloadedDisplayId, '123456789');
    expect(routedB, '123456789@b.example?additional=1');
  });

  test('leaves explicit server addresses and unrelated query IDs unchanged',
      () {
    for (final id in [
      '123456789@external.example',
      '123456789?key=abc',
      'peer.example:21118',
      'x',
    ]) {
      expect(connectIdToAdditionalServer(id, 'edge.example'), id);
    }

    expect(displayIdFromConnectId('123456789@external.example'),
        '123456789@external.example');
  });
}
