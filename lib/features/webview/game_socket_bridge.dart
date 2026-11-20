import 'dart:io';
import 'dart:math';

/// Local WebSocket transport for this server's Flash TCP connection.
/// The upstream is fixed; pages cannot choose arbitrary destinations.
class GameSocketBridge {
  GameSocketBridge({this.host = 's48-kabam-sq.7road.net', this.port = 5006});

  final String host;
  final int port;
  HttpServer? _server;
  final _sockets = <Socket>{};
  final _webSockets = <WebSocket>{};
  final _token = List.generate(
    24,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  bool _disposed = false;

  Future<String> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_disposed) {
      await server.close(force: true);
      throw StateError('Socket bridge disposed');
    }
    _server = server;
    server.listen(_accept);
    return 'ws://127.0.0.1:${server.port}/$_token';
  }

  Future<void> _accept(HttpRequest request) async {
    if (request.uri.path != '/$_token' ||
        request.headers.value('origin') != 'https://$host' ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }
    Socket? tcp;
    WebSocket? ws;
    try {
      tcp = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 20),
      );
      if (_disposed) {
        tcp.destroy();
        return;
      }
      ws = await WebSocketTransformer.upgrade(request);
      _sockets.add(tcp);
      _webSockets.add(ws);
      final connection = tcp;
      final browser = ws;
      void close() {
        _sockets.remove(connection);
        _webSockets.remove(browser);
        connection.destroy();
        browser.close();
      }

      browser.listen(
        (data) {
          if (data is List<int>) {
            connection.add(data);
          } else {
            close();
          }
        },
        onDone: close,
        onError: (_) => close(),
      );
      connection.listen(browser.add, onDone: close, onError: (_) => close());
    } catch (_) {
      tcp?.destroy();
      if (ws != null) {
        await ws.close();
      } else {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _server?.close(force: true);
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    for (final socket in _webSockets.toList()) {
      socket.close();
    }
    _sockets.clear();
    _webSockets.clear();
  }
}
