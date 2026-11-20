import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

class GameServer {
  const GameServer(this.host, this.name, this.fingerprint);
  final String host, name, fingerprint;
  static GameServer? parse(String host, dynamic data) {
    if (data is! Map ||
        data['type'] != 'wartune-server' ||
        data['version'] != 1 ||
        data['fingerprint'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(data['fingerprint'])) {
      return null;
    }
    return GameServer(
      host,
      data['name'] is String ? data['name'] : 'Windows PC',
      data['fingerprint'],
    );
  }
}

bool isLocalHost(String host) {
  final address = InternetAddress.tryParse(host);
  if (address == null || address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return b[0] == 10 ||
      b[0] == 127 ||
      b[0] == 192 && b[1] == 168 ||
      b[0] == 172 && b[1] >= 16 && b[1] <= 31;
}

class RemoteClient {
  RawDatagramSocket? _discovery;
  HttpClient? _http;
  WebSocket? socket;
  bool _closed = false;

  Future<List<GameServer>> discover({
    String subnetPrefix = '192.168.100',
  }) async {
    final found = <String, GameServer>{};
    final udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    _discovery = udp;
    udp.broadcastEnabled = true;
    final listener = udp.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? message;
      while ((message = udp.receive()) != null) {
        if (!isLocalHost(message!.address.address)) continue;
        try {
          final server = GameServer.parse(
            message.address.address,
            jsonDecode(utf8.decode(message.data)),
          );
          if (server != null) found[server.fingerprint] = server;
        } catch (_) {
          /* Ignore unrelated LAN traffic. */
        }
      }
    });
    final query = ascii.encode('WARTUNE_DISCOVER_V1');
    for (var attempt = 0; attempt < 3 && !_closed; attempt++) {
      udp.send(query, InternetAddress('255.255.255.255'), 47990);
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    await listener.cancel();
    udp.close();
    if (identical(_discovery, udp)) _discovery = null;
    // Routed Wi-Fi/mesh networks may block broadcasts while allowing TCP.
    // Probe only the requested PC subnet and our dedicated server port.
    if (found.isEmpty && isLocalHost('$subnetPrefix.1') && !_closed) {
      var next = 1;
      await Future.wait(
        List.generate(24, (_) async {
          while (next <= 254 && !_closed) {
            final host = '$subnetPrefix.${next++}';
            try {
              final probe = await Socket.connect(
                host,
                47991,
                timeout: const Duration(milliseconds: 450),
              );
              probe.destroy();
              final server = await lookup(host);
              found[server.fingerprint] = server;
            } catch (_) {
              /* Closed ports and non-Wartune services are ignored. */
            }
          }
        }),
      );
    }
    return found.values.toList();
  }

  HttpClient _client(String? fingerprint) {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false))
      ..connectionTimeout = const Duration(seconds: 6);
    client.badCertificateCallback = (certificate, host, port) =>
        isLocalHost(host) &&
        port == 47991 &&
        (fingerprint == null ||
            sha256.convert(certificate.der).toString() == fingerprint);
    return client;
  }

  Future<GameServer> lookup(String host) async {
    if (!isLocalHost(host)) {
      throw const FormatException(
        'Enter a local IPv4 address, such as 192.168.1.20.',
      );
    }
    final client = _client(null);
    try {
      final request = await client.getUrl(Uri.https('$host:47991', '/info'));
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      final server = GameServer.parse(
        host,
        jsonDecode(await utf8.decoder.bind(response).join()),
      );
      if (server == null) {
        throw const FormatException('This is not a Wartune server.');
      }
      return server;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> pair(GameServer server, String pin) async {
    final client = _client(server.fingerprint);
    try {
      final request = await client.postUrl(
        Uri.https('${server.host}:47991', '/pair'),
      );
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'pin': pin}));
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode == 429) {
        throw const FormatException('Too many attempts. Wait one minute.');
      }
      if (response.statusCode != 200) {
        throw const FormatException('The pairing code is incorrect.');
      }
      final json =
          jsonDecode(await utf8.decoder.bind(response).join())
              as Map<String, dynamic>;
      return json['token'] as String;
    } finally {
      client.close(force: true);
    }
  }

  Future<WebSocket> connect(GameServer server, String token) async {
    await disconnect();
    _http = _client(server.fingerprint);
    socket = await WebSocket.connect(
      'wss://${server.host}:47991/stream',
      headers: {'Authorization': 'Bearer $token'},
      customClient: _http,
    ).timeout(const Duration(seconds: 10));
    socket!.pingInterval = const Duration(seconds: 15);
    return socket!;
  }

  void send(Map<String, dynamic> input) {
    if (socket?.readyState == WebSocket.open) socket!.add(jsonEncode(input));
  }

  void acknowledge() {
    if (socket?.readyState == WebSocket.open) socket!.add('ack');
  }

  Future<void> disconnect() async {
    final previous = socket;
    socket = null;
    unawaited(previous?.close());
    _http?.close(force: true);
    _http = null;
  }

  Future<void> dispose() async {
    _closed = true;
    _discovery?.close();
    await disconnect();
  }

  static Future<File> _credentialFile() async => File(
    '${(await getApplicationSupportDirectory()).path}/remote-pairing.json',
  );
  static Future<void> remember(GameServer server, String token) async {
    await (await _credentialFile()).writeAsString(
      jsonEncode({
        'host': server.host,
        'name': server.name,
        'fingerprint': server.fingerprint,
        'token': token,
      }),
      flush: true,
    );
  }

  static Future<Map<String, dynamic>?> remembered() async {
    try {
      return jsonDecode(await (await _credentialFile()).readAsString())
          as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
