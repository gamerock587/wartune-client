import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'remote_client.dart';

class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key});
  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen>
    with WidgetsBindingObserver {
  final _client = RemoteClient();
  List<GameServer> _servers = [];
  GameServer? _connected;
  Map<String, dynamic>? _saved;
  ui.Image? _frame;
  Timer? _scanTimer;
  bool _scanning = false,
      _connecting = false,
      _decoding = false,
      _manualDisconnect = false;
  String? _error;
  int? _pointer;
  int _generation = 0, _lastMove = 0;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  Future<void> _initialize() async {
    _saved = await RemoteClient.remembered();
    if (!mounted) return;
    await _scan();
    _scanTimer = Timer.periodic(const Duration(seconds: 6), (_) => _scan());
  }

  Future<void> _scan() async {
    if (!_foreground ||
        _scanning ||
        _connecting ||
        _connected != null ||
        !mounted) {
      return;
    }
    setState(() => _scanning = true);
    try {
      final savedHost = _saved?['host'] as String?;
      final subnet = savedHost != null && !savedHost.startsWith('127.')
          ? savedHost.substring(0, savedHost.lastIndexOf('.'))
          : '192.168.100';
      var servers = await _client.discover(subnetPrefix: subnet);
      if (servers.isEmpty && _saved != null) {
        try {
          servers = [await _client.lookup(_saved!['host'] as String)];
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _servers = servers;
        _scanning = false;
      });
      if (!_manualDisconnect && _saved != null) {
        for (final server in servers) {
          if (server.fingerprint == _saved!['fingerprint']) {
            await _connect(server, _saved!['token'] as String);
            break;
          }
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _scanning = false;
          _error =
              'Could not search the network. Check Wi-Fi or enter the PC address.';
        });
      }
    }
  }

  Future<String?> _ask(
    String title,
    String label, {
    bool digits = false,
    bool secret = false,
  }) async {
    final controller = TextEditingController();
    final answer = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            obscureText: secret,
            keyboardType: digits ? TextInputType.number : TextInputType.text,
            inputFormatters: digits
                ? [FilteringTextInputFormatter.digitsOnly]
                : null,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (text) => Navigator.pop(context, text),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    // Dialog transitions may still reference the editing controller this frame.
    Future<void>.delayed(const Duration(milliseconds: 300), controller.dispose);
    return answer;
  }

  Future<void> _pair(GameServer server) async {
    if (_connecting) return;
    if (_saved?['fingerprint'] == server.fingerprint) {
      await _connect(server, _saved!['token'] as String);
      return;
    }
    final pin = await _ask(
      'Pair with ${server.name}',
      '8-digit server pairing code',
      digits: true,
      secret: true,
    );
    if (pin == null || !mounted) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final token = await _client.pair(server, pin.trim());
      await RemoteClient.remember(server, token);
      _saved = await RemoteClient.remembered();
      await _connect(server, token);
    } catch (error) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = '$error';
        });
      }
    }
  }

  Future<void> _connect(GameServer server, String token) async {
    if (!mounted) return;
    final generation = ++_generation;
    setState(() {
      _connecting = true;
      _error = null;
      _manualDisconnect = false;
    });
    try {
      final socket = await _client.connect(server, token);
      if (!mounted || generation != _generation) return;
      setState(() {
        _connected = server;
        _connecting = false;
      });
      socket.listen(
        (data) async {
          if (data is! List<int> || _decoding || generation != _generation) {
            return;
          }
          _decoding = true;
          try {
            final codec = await ui.instantiateImageCodec(
              Uint8List.fromList(data),
            );
            final decoded = await codec.getNextFrame();
            codec.dispose();
            if (mounted && generation == _generation) {
              final old = _frame;
              setState(() => _frame = decoded.image);
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => old?.dispose(),
              );
            } else {
              decoded.image.dispose();
            }
          } catch (_) {
            if (mounted) {
              setState(() => _error = 'Could not decode the game picture.');
            }
          } finally {
            _decoding = false;
            if (generation == _generation) _client.acknowledge();
          }
        },
        onDone: () => _lost(generation),
        onError: (_) => _lost(generation),
      );
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _connected = null;
          _connecting = false;
          _error =
              'Cannot connect. Check that the server is running and no other phone is connected.';
        });
      }
    }
  }

  void _lost(int generation) {
    if (!mounted || generation != _generation) return;
    setState(() {
      _connected = null;
      _error = 'Connection lost. Searching for your PC again…';
    });
  }

  void _disconnect() {
    _client.send({'type': 'up', 'x': 0, 'y': 0});
    ++_generation;
    _client.disconnect();
    setState(() {
      _connected = null;
      _manualDisconnect = true;
      _pointer = null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _foreground = false;
      _client.send({'type': 'up', 'x': 0, 'y': 0});
      ++_generation;
      _client.disconnect();
      _connected = null;
      _pointer = null;
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _scan();
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    _scanTimer?.cancel();
    _client.dispose();
    _frame?.dispose();
    super.dispose();
  }

  void _point(String type, Offset position, Size size) => _client.send({
    'type': type,
    'x': (position.dx / size.width * 1280).clamp(0, 1279).round(),
    'y': (position.dy / size.height * 720).clamp(0, 719).round(),
  });
  Future<void> _manual() async {
    final address = await _ask('Connect by address', 'PC IPv4 address');
    if (address == null || !mounted) return;
    try {
      final server = await _client.lookup(address.trim());
      if (mounted) await _pair(server);
    } catch (error) {
      if (mounted) setState(() => _error = 'Server not found: $error');
    }
  }

  Widget _action(IconData icon, String label, VoidCallback action) =>
      IconButton(tooltip: label, onPressed: action, icon: Icon(icon, size: 22));
  @override
  Widget build(BuildContext context) {
    if (_connected == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SizedBox(
              width: 660,
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.all(24),
                children: [
                  const Row(
                    children: [
                      Icon(Icons.desktop_windows, size: 36),
                      SizedBox(width: 16),
                      Text(
                        'Wartune · PC mode',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Your PC runs the game. Play here over Wi-Fi.',
                    style: TextStyle(fontSize: 17),
                  ),
                  const SizedBox(height: 20),
                  if (_connecting) const LinearProgressIndicator(),
                  for (final server in _servers)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.computer),
                        title: Text(server.name),
                        subtitle: Text(server.host),
                        trailing: FilledButton(
                          onPressed: _connecting ? null : () => _pair(server),
                          child: const Text('Play'),
                        ),
                      ),
                    ),
                  if (_servers.isEmpty)
                    Text(
                      _scanning
                          ? 'Searching your local network…'
                          : 'No PC found. Start WartuneServer on your PC and connect both devices to the same network.',
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: _scanning ? null : _scan,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Search again'),
                      ),
                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: _manual,
                        child: const Text('Enter PC address'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1280 / 720,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final size = Size(box.maxWidth, box.maxHeight);
                      return Listener(
                        onPointerDown: (event) {
                          if (_pointer != null) return;
                          _pointer = event.pointer;
                          _point('down', event.localPosition, size);
                        },
                        onPointerMove: (event) {
                          final now = DateTime.now().millisecondsSinceEpoch;
                          if (event.pointer == _pointer &&
                              now - _lastMove >= 30) {
                            _lastMove = now;
                            _point('move', event.localPosition, size);
                          }
                        },
                        onPointerUp: (event) {
                          if (event.pointer == _pointer) {
                            _point('up', event.localPosition, size);
                            _pointer = null;
                          }
                        },
                        onPointerCancel: (event) {
                          _point('up', event.localPosition, size);
                          _pointer = null;
                        },
                        child: _frame == null
                            ? const Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(),
                                    SizedBox(height: 16),
                                    Text('Starting the game on your PC…'),
                                  ],
                                ),
                              )
                            : RawImage(
                                image: _frame,
                                fit: BoxFit.fill,
                                filterQuality: FilterQuality.low,
                              ),
                      );
                    },
                  ),
                ),
              ),
            ),
            ColoredBox(
              color: const Color(0xff151520),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    _action(Icons.close, 'Disconnect', _disconnect),
                    Expanded(
                      child: Text(
                        _connected!.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    _action(Icons.keyboard, 'Type text', () async {
                      final text = await _ask('Send text to the game', 'Text');
                      if (text != null) {
                        _client.send({'type': 'text', 'text': text});
                      }
                    }),
                    _action(
                      Icons.keyboard_return,
                      'Enter',
                      () => _client.send({'type': 'key', 'key': 13}),
                    ),
                    _action(
                      Icons.backspace_outlined,
                      'Backspace',
                      () => _client.send({'type': 'key', 'key': 8}),
                    ),
                    _action(
                      Icons.keyboard_arrow_up,
                      'Scroll up',
                      () => _client.send({
                        'type': 'wheel',
                        'x': 640,
                        'y': 360,
                        'delta': 120,
                      }),
                    ),
                    _action(
                      Icons.keyboard_arrow_down,
                      'Scroll down',
                      () => _client.send({
                        'type': 'wheel',
                        'x': 640,
                        'y': 360,
                        'delta': -120,
                      }),
                    ),
                    _action(
                      Icons.refresh,
                      'Reload game',
                      () => _client.send({'type': 'reload'}),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
