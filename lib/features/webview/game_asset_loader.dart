import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'game_disk_cache.dart';

/// The legacy Flash CDN has no CORS headers. Fetch its public assets using
/// Android networking and return a browser-readable response. Never forward
/// account cookies or intercept login/API requests.
class GameAssetLoader {
  final _cache = GameDiskCache();
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'Mozilla/5.0 WartuneLauncher/1.0';

  static bool handles(WebResourceRequest request) {
    final uri = Uri.parse(request.url.toString());
    return uri.scheme == 'https' &&
        uri.host == 'cdn-sqhw.7road.net' &&
        uri.port == 443 &&
        request.method == 'GET';
  }

  Future<WebResourceResponse?> intercept(WebResourceRequest request) async {
    if (!handles(request)) return null;
    final url = Uri.parse(request.url.toString());
    final cached = await _cache.read(url);
    if (cached != null) {
      debugPrint('[WARTUNE CACHE] Hit: ${url.path}');
      return WebResourceResponse(
        data: cached.data,
        contentType: cached.mime,
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: {
          'Access-Control-Allow-Origin': '*',
          'Content-Length': '${cached.data.length}',
        },
      );
    }
    try {
      final upstreamRequest = await _client.getUrl(
        Uri.parse(request.url.toString()),
      );
      upstreamRequest.followRedirects = false;
      final upstream = await upstreamRequest.close().timeout(
        const Duration(seconds: 45),
      );
      if (upstream.statusCode >= 300 && upstream.statusCode < 400) {
        await upstream.drain<void>();
        return _failure('Unexpected CDN redirect');
      }
      final bytes = await upstream
          .fold<BytesBuilder>(
            BytesBuilder(copy: false),
            (buffer, chunk) => buffer..add(chunk),
          )
          .timeout(const Duration(seconds: 45));
      final data = bytes.takeBytes();
      if (upstream.statusCode == 200) {
        await _cache.write(
          url,
          data,
          upstream.headers.contentType?.mimeType ?? 'application/octet-stream',
        );
      }
      return WebResourceResponse(
        data: data,
        contentType:
            upstream.headers.contentType?.mimeType ??
            'application/octet-stream',
        statusCode: upstream.statusCode,
        reasonPhrase: upstream.reasonPhrase.isEmpty
            ? 'CDN response'
            : upstream.reasonPhrase,
        headers: {
          'Access-Control-Allow-Origin': '*',
          'Content-Length': '${data.length}',
        },
      );
    } catch (error) {
      debugPrint(
        '[WARTUNE CDN] ${Uri.parse(request.url.toString()).path}: $error',
      );
      return _failure('CDN download failed');
    }
  }

  WebResourceResponse _failure(String reason) => WebResourceResponse(
    statusCode: 502,
    reasonPhrase: reason,
    headers: const {'Access-Control-Allow-Origin': '*'},
  );

  void dispose() => _client.close(force: true);
}
