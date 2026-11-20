import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wartune_launcher/features/webview/ruffle_injector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'loader and configuration are bundled before site scripts run',
    () async {
      final script = await RuffleInjector.loadScript();
      expect(script, contains("publicPath: window.location.origin"));
      expect(script, contains('polyfills: true'));
      expect(script, isNot(contains('https://unpkg.com')));
      expect(script, contains('Shockwave Flash 32.0 r0'));
    },
  );

  test('every referenced runtime chunk and WASM is available locally', () async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final files = manifest.listAssets().where(
      (p) => p.startsWith('assets/ruffle/'),
    );
    final chunks = files.where(
      (p) => p.contains('core.ruffle.') && p.endsWith('.js'),
    );
    final wasm = files.where((p) => p.endsWith('.wasm'));
    expect(chunks.length, 2);
    expect(wasm.length, 2);
    for (final file in [...chunks, ...wasm]) {
      final response = await RuffleInjector.intercept(
        WebResourceRequest(
          url: WebUri(
            'https://game.example${RuffleInjector.resourcePath}${file.split('/').last}',
          ),
        ),
      );
      expect(response?.statusCode, 200);
      expect(response?.data, isNotEmpty);
      if (file.endsWith('.wasm')) {
        expect(response?.contentType, 'application/wasm');
        expect(response?.data?.take(4), [0, 97, 115, 109]);
      }
    }
  });

  test(
    'asset handler leaves game requests alone and rejects traversal',
    () async {
      expect(
        await RuffleInjector.intercept(
          WebResourceRequest(
            url: WebUri('https://game.example/client/game.swf'),
          ),
        ),
        isNull,
      );
      expect(
        (await RuffleInjector.intercept(
          WebResourceRequest(
            url: WebUri(
              'https://game.example${RuffleInjector.resourcePath}nested/file.js',
            ),
          ),
        ))?.statusCode,
        404,
      );
    },
  );
}
