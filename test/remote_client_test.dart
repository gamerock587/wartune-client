import 'package:flutter_test/flutter_test.dart';
import 'package:wartune_launcher/features/remote/remote_client.dart';

void main() {
  test('remote connections are limited to numeric local IPv4 addresses', () {
    for (final host in [
      '192.168.100.8',
      '192.168.68.104',
      '10.5.0.2',
      '172.16.0.2',
      '172.31.255.254',
      '127.0.0.1',
    ]) {
      expect(isLocalHost(host), isTrue, reason: host);
    }
    for (final host in [
      '8.8.8.8',
      '172.32.0.1',
      '172.15.0.1',
      'example.com',
      '::1',
      '192.168.100.999',
      '192.168.100',
    ]) {
      expect(isLocalHost(host), isFalse, reason: host);
    }
  });
  test(
    'discovery rejects unrelated services and malformed certificate pins',
    () {
      final message = {
        'type': 'wartune-server',
        'version': 1,
        'name': 'My PC',
        'fingerprint': 'a' * 64,
      };
      expect(GameServer.parse('192.168.100.8', message)?.name, 'My PC');
      expect(
        GameServer.parse('192.168.100.8', {...message, 'version': 2}),
        isNull,
      );
      expect(
        GameServer.parse('192.168.100.8', {...message, 'type': 'other'}),
        isNull,
      );
      expect(
        GameServer.parse('192.168.100.8', {
          ...message,
          'fingerprint': 'invalid',
        }),
        isNull,
      );
      expect(GameServer.parse('192.168.100.8', []), isNull);
    },
  );
}
