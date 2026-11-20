import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wartune_launcher/features/webview/game_socket_bridge.dart';

void main() {
  test(
    'bridge preserves binary bytes both ways and rejects other origins',
    () async {
      final upstream = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((socket) => socket.listen(socket.add));
      final bridge = GameSocketBridge(host: '127.0.0.1', port: upstream.port);
      final url = await bridge.start();
      try {
        await expectLater(
          WebSocket.connect(
            url,
            headers: {'Origin': 'https://unrelated.example'},
          ),
          throwsA(isA<WebSocketException>()),
        );
        final ws = await WebSocket.connect(
          url,
          headers: {'Origin': 'https://127.0.0.1'},
        );
        final response = ws.first;
        ws.add([0, 1, 127, 128, 255]);
        expect(await response.timeout(const Duration(seconds: 5)), [
          0,
          1,
          127,
          128,
          255,
        ]);
        await ws.close();
      } finally {
        bridge.dispose();
        await upstream.close();
      }
    },
  );
}
