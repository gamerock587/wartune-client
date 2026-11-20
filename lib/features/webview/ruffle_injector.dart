import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class RuffleInjector {
  const RuffleInjector._();

  static const resourcePath = '/__wartune_ruffle__/';

  /// Execute the real loader synchronously, before SWFObject detects Flash.
  /// An asynchronously inserted script is too late even at document start.
  static Future<String> loadScript({String? socketProxyUrl}) async {
    final diagnostics = await rootBundle.loadString(
      'assets/js/ruffle_inject.js',
    );
    final player = await rootBundle.loadString('assets/ruffle/ruffle.js');
    final socketConfig = socketProxyUrl == null
        ? ''
        : 'window.RufflePlayer.config.sockets = [{'
              'host: "s48-kabam-sq.7road.net", port: 5006, '
              'proxy: ${jsonEncode(socketProxyUrl)}}];';
    return '$diagnostics\n$socketConfig\ntry {\n$player\n'
        'window.__wartuneRuffleReport("onRuffleLoaded", {ts: Date.now()});\n'
        '} catch (error) {\n'
        'window.__wartuneRuffleReport("onRuffleError", '
        '{message: String(error), ts: Date.now()});\n}';
  }

  /// Serve only bundled files under a reserved same-origin path. This avoids
  /// CDN outages, mixed content and cross-origin WASM requests.
  static Future<WebResourceResponse?> intercept(
    WebResourceRequest request,
  ) async {
    final uri = Uri.parse(request.url.toString());
    if (!['http', 'https'].contains(uri.scheme) ||
        !uri.path.startsWith(resourcePath)) {
      return null;
    }
    final file = uri.path.substring(resourcePath.length);
    if (!RegExp(r'^[a-zA-Z0-9_.-]+\.(js|wasm)$').hasMatch(file)) {
      return WebResourceResponse(statusCode: 404, reasonPhrase: 'Not Found');
    }
    try {
      final bytes = await rootBundle.load('assets/ruffle/$file');
      return WebResourceResponse(
        data: bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        ),
        contentType: file.endsWith('.wasm')
            ? 'application/wasm'
            : 'application/javascript',
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: const {'Cache-Control': 'no-store'},
      );
    } catch (_) {
      return WebResourceResponse(statusCode: 404, reasonPhrase: 'Not Found');
    }
  }
}
