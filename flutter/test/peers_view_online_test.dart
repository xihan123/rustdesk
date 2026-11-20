import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('private server peers keep online refreshes enabled on public servers',
      () {
    expect(hasPrivateServerPeerIds(['123456789']), isFalse);
    expect(hasPrivateServerPeerIds(['123456789@public']), isFalse);
    expect(
      hasPrivateServerPeerIds([
        '123456789',
        '123456789@edge.example:21116?additional=1',
      ]),
      isTrue,
    );
  });
}
