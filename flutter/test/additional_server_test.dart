import 'package:flutter_hbb/models/additional_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
