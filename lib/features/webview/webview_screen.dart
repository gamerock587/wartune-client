import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../debug/debug_console_screen.dart';
import '../debug/debug_state.dart';
import 'ruffle_injector.dart';
import 'game_asset_loader.dart';
import 'game_socket_bridge.dart';
import 'webview_state.dart';

// ── Configuration record loaded once from assets ─────────────────────────────
typedef _WebViewConfig = ({
  InAppWebViewSettings settings,
  List<UserScript> scripts,
});

// ─────────────────────────────────────────────────────────────────────────────
// WebViewScreen — full-screen WebView with Ruffle injection + debug console
// ─────────────────────────────────────────────────────────────────────────────
class WebViewScreen extends ConsumerStatefulWidget {
  const WebViewScreen({super.key});

  @override
  ConsumerState<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends ConsumerState<WebViewScreen> {
  InAppWebViewController? _ctrl;
  final _gameAssets = GameAssetLoader();
  final _gameSocket = GameSocketBridge();
  final _urlTextCtrl = TextEditingController(text: kDefaultGameUrl);
  bool _showUrlBar = false;

  // Loaded once in initState; FutureBuilder re-uses the cached result on
  // parent rebuilds so the native WebView is never recreated.
  late final Future<_WebViewConfig> _configFuture;

  @override
  void initState() {
    super.initState();
    _configFuture = _loadConfig();
  }

  Future<_WebViewConfig> _loadConfig() async {
    final socketUrl = await _gameSocket.start();
    final js = await RuffleInjector.loadScript(socketProxyUrl: socketUrl);
    return (
      settings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        cacheEnabled: true,
        cacheMode: CacheMode.LOAD_DEFAULT,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        useHybridComposition: true,
        supportZoom: true,
        useWideViewPort: true,
        loadWithOverviewMode: true,
        userAgent: kDesktopUserAgent,
        useShouldInterceptRequest: true,
        thirdPartyCookiesEnabled: true,
      ),
      scripts: [
        UserScript(
          source: js,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      ],
    );
  }

  @override
  void dispose() {
    _gameAssets.dispose();
    _gameSocket.dispose();
    _urlTextCtrl.dispose();
    super.dispose();
  }

  // ── JS bridge ────────────────────────────────────────────────────────────────

  void _registerHandlers(InAppWebViewController c) {
    c.addJavaScriptHandler(
      handlerName: 'onSocketError',
      callback: (args) {
        if (args.isEmpty) return;
        try {
          final m = jsonDecode(args[0] as String) as Map<String, dynamic>;
          _log(
            DebugLevel.socket,
            '[SOCKET ERROR] ${m['url']}\n'
            '  ⚠ ${m['note'] ?? 'WebSocket connection failed.'}',
            ts: (m['ts'] as num?)?.toInt(),
          );
        } catch (_) {}
      },
    );

    c.addJavaScriptHandler(
      handlerName: 'onSocketClose',
      callback: (args) {
        if (args.isEmpty) return;
        try {
          final m = jsonDecode(args[0] as String) as Map<String, dynamic>;
          _log(
            DebugLevel.socket,
            '[SOCKET CLOSED] ${m['url']}  '
            'code=${m['code']}  reason="${m['reason']}"',
            ts: (m['ts'] as num?)?.toInt(),
          );
        } catch (_) {}
      },
    );

    c.addJavaScriptHandler(
      handlerName: 'onNetworkError',
      callback: (args) {
        if (args.isEmpty) return;
        try {
          final m = jsonDecode(args[0] as String) as Map<String, dynamic>;
          // Skip analytics/ad-network errors — irrelevant to gameplay
          final uri = Uri.tryParse(m['url'] as String? ?? '');
          if (uri != null && _analyticsHosts.contains(uri.host)) return;
          final status = m['status'];
          final error = m['error'];
          final detail = status != null
              ? 'HTTP $status'
              : (error ?? 'network failure');
          _log(
            DebugLevel.network,
            '[NET ERR] ${m['method'] ?? ''} ${m['url']}  — $detail',
            ts: (m['ts'] as num?)?.toInt(),
          );
        } catch (_) {}
      },
    );

    c.addJavaScriptHandler(
      handlerName: 'onRuffleLoaded',
      callback: (args) {
        _log(
          DebugLevel.ruffle,
          '[RUFFLE] Bundled runtime initialized (game loading is separate)',
        );
      },
    );

    c.addJavaScriptHandler(
      handlerName: 'onRuffleError',
      callback: (args) {
        if (args.isEmpty) return;
        try {
          final m = jsonDecode(args[0] as String) as Map<String, dynamic>;
          _log(
            DebugLevel.error,
            '[RUFFLE ERROR] ${m['message']}',
            ts: (m['ts'] as num?)?.toInt(),
          );
        } catch (_) {}
      },
    );
  }

  void _log(DebugLevel level, String message, {int? ts}) {
    ref
        .read(debugProvider.notifier)
        .add(
          DebugEntry(
            level: level,
            message: message,
            timestamp: ts != null
                ? DateTime.fromMillisecondsSinceEpoch(ts)
                : DateTime.now(),
          ),
        );
  }

  static DebugLevel _fromConsoleLevel(ConsoleMessageLevel lvl) {
    switch (lvl) {
      case ConsoleMessageLevel.ERROR:
        return DebugLevel.error;
      case ConsoleMessageLevel.WARNING:
        return DebugLevel.warn;
      case ConsoleMessageLevel.DEBUG:
        return DebugLevel.debug;
      case ConsoleMessageLevel.TIP:
        return DebugLevel.info;
      default:
        return DebugLevel.log;
    }
  }

  /// Strip Ruffle's %c console colour markers and their trailing CSS arguments.
  /// e.g. "%cWARN%c core/src/stub.rs:144%c msg color: orange; background: #444 ..."
  /// becomes "WARN core/src/stub.rs:144 msg"
  static String _cleanMsg(String raw) {
    final noMarkers = raw.replaceAll('%c', '');
    return noMarkers
        .replaceAll(
          RegExp(
            r'(?:\s+(?:color|background(?:-color)?|font-(?:style|weight|size)):\s*\S+(?:\s*;\s*[a-zA-Z-]+:\s*\S+)*)+$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
  }

  // Analytics/ad-network domains whose NET ERR entries are not game-related.
  static const _analyticsHosts = {
    'analytics.google.com',
    'www.google.com',
    'www.googleadservices.com',
    'ad.doubleclick.net',
    'www.googletagmanager.com',
    'googletagmanager.com',
  };

  // ── Navigation helpers ────────────────────────────────────────────────────────

  void _loadUrl(String raw) {
    final url = raw.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid URL — include https://')),
      );
      return;
    }
    _ctrl?.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    setState(() => _showUrlBar = false);
  }

  void _openDebugConsole() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const DebugConsoleScreen()));
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final wvState = ref.watch(webViewStateProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            children: [
              // ── WebView ─────────────────────────────────────────────────────
              FutureBuilder<_WebViewConfig>(
                future: _configFuture,
                builder: (ctx, snap) {
                  if (!snap.hasData) {
                    if (snap.hasError) {
                      return _ErrorOverlay(
                        message:
                            'Could not initialize Flash emulator: ${snap.error}',
                        onRetry: null,
                        onLog: _openDebugConsole,
                      );
                    }
                    return const Center(child: CircularProgressIndicator());
                  }
                  final cfg = snap.data!;
                  return InAppWebView(
                    initialUrlRequest: URLRequest(
                      url: WebUri(kDefaultGameUrl),
                      headers: const {'Referer': 'https://7.wan.com/'},
                    ),
                    initialSettings: cfg.settings,
                    initialUserScripts: UnmodifiableListView(cfg.scripts),
                    shouldInterceptRequest: (c, request) async =>
                        await RuffleInjector.intercept(request) ??
                        await _gameAssets.intercept(request),
                    onWebViewCreated: (c) {
                      _ctrl = c;
                      _registerHandlers(c);
                    },
                    onLoadStart: (c, url) {
                      ref
                          .read(webViewStateProvider.notifier)
                          .setLoading(url?.toString() ?? '');
                    },
                    onLoadStop: (c, url) async {
                      ref
                          .read(webViewStateProvider.notifier)
                          .setLoaded(url?.toString() ?? '');
                      final back = await c.canGoBack();
                      ref
                          .read(webViewStateProvider.notifier)
                          .setCanGoBack(back);
                    },
                    onProgressChanged: (c, p) {
                      ref.read(webViewStateProvider.notifier).setProgress(p);
                    },
                    onReceivedError: (c, req, err) {
                      final msg = '${err.description}  [${err.type}]';
                      if (req.isForMainFrame == true) {
                        ref.read(webViewStateProvider.notifier).setError(msg);
                      }
                      _log(
                        DebugLevel.error,
                        '[PAGE ERROR] $msg\n  URL: ${req.url}',
                      );
                    },
                    onConsoleMessage: (c, msg) {
                      _log(
                        _fromConsoleLevel(msg.messageLevel),
                        _cleanMsg(msg.message),
                      );
                    },
                  );
                },
              ),

              // ── Loading progress bar ──────────────────────────────────────
              if (wvState.status == WebViewStatus.loading)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: wvState.progress == 0
                        ? null // indeterminate
                        : wvState.progress / 100,
                    backgroundColor: Colors.transparent,
                    minHeight: 3,
                  ),
                ),

              // ── Error overlay ─────────────────────────────────────────────
              if (wvState.status == WebViewStatus.error)
                _ErrorOverlay(
                  message: wvState.errorMessage ?? 'Unknown error',
                  onRetry: () => _ctrl?.reload(),
                  onLog: _openDebugConsole,
                ),

              // ── Floating toolbar ──────────────────────────────────────────
              Positioned(
                top: 8,
                right: 8,
                child: _Toolbar(
                  canGoBack: wvState.canGoBack,
                  onBack: () => _ctrl?.goBack(),
                  onReload: () => _ctrl?.reload(),
                  onUrl: () => setState(() => _showUrlBar = !_showUrlBar),
                  onDebug: _openDebugConsole,
                  onFullscreen: () => SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.immersiveSticky,
                  ),
                ),
              ),

              // ── URL bar ───────────────────────────────────────────────────
              if (_showUrlBar)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _UrlBar(
                    controller: _urlTextCtrl,
                    onGo: _loadUrl,
                    onDismiss: () => setState(() => _showUrlBar = false),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleBack() async {
    if (await _ctrl?.canGoBack() == true) {
      _ctrl?.goBack();
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Private sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _Toolbar extends StatelessWidget {
  const _Toolbar({
    required this.canGoBack,
    required this.onBack,
    required this.onReload,
    required this.onUrl,
    required this.onDebug,
    required this.onFullscreen,
  });

  final bool canGoBack;
  final VoidCallback onBack;
  final VoidCallback onReload;
  final VoidCallback onUrl;
  final VoidCallback onDebug;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Btn(
            icon: Icons.arrow_back_ios_new,
            tooltip: 'Back',
            onPressed: canGoBack ? onBack : null,
          ),
          _Btn(icon: Icons.refresh, tooltip: 'Reload', onPressed: onReload),
          _Btn(icon: Icons.link, tooltip: 'Change URL', onPressed: onUrl),
          _Btn(
            icon: Icons.terminal,
            tooltip: 'Debug Console',
            onPressed: onDebug,
          ),
          _Btn(
            icon: Icons.fullscreen,
            tooltip: 'Immersive mode',
            onPressed: onFullscreen,
          ),
        ],
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        icon: Icon(
          icon,
          color: onPressed != null ? Colors.white70 : Colors.white24,
          size: 20,
        ),
        onPressed: onPressed,
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      ),
    );
  }
}

class _ErrorOverlay extends StatelessWidget {
  const _ErrorOverlay({
    required this.message,
    required this.onRetry,
    required this.onLog,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback onLog;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xEE0D0D14),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.signal_wifi_off,
                size: 56,
                color: Colors.white38,
              ),
              const SizedBox(height: 16),
              const Text(
                'Failed to load game',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FilledButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                    onPressed: onRetry,
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.bug_report_outlined),
                    label: const Text('Open Log'),
                    onPressed: onLog,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UrlBar extends StatelessWidget {
  const _UrlBar({
    required this.controller,
    required this.onGo,
    required this.onDismiss,
  });

  final TextEditingController controller;
  final void Function(String) onGo;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1A1A2E),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white54),
              onPressed: onDismiss,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: controller,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  hintText: 'Enter game URL (https://...)',
                  hintStyle: TextStyle(color: Colors.white38),
                  filled: true,
                  fillColor: Color(0xFF2A2A40),
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  isDense: true,
                ),
                keyboardType: TextInputType.url,
                onSubmitted: onGo,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => onGo(controller.text),
              child: const Text('Go'),
            ),
          ],
        ),
      ),
    );
  }
}
