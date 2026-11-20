import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:wartune_launcher/features/webview/game_disk_cache.dart';

void main() {
  test(
    'cached bytes survive reopening and ignore changing nonce queries',
    () async {
      final dir = await Directory.systemTemp.createTemp('wartune-cache-test');
      try {
        final url = Uri.parse(
          'https://cdn-sqhw.7road.net/2_b75ac0db.png?rnd=1',
        );
        final cache = GameDiskCache(directory: Future.value(dir));
        await cache.write(
          url,
          Uint8List.fromList([0, 128, 255]),
          'application/octet-stream',
        );
        final reopened = GameDiskCache(directory: Future.value(dir));
        final result = await reopened.read(url.replace(query: 'rnd=2'));
        expect(result?.data, [0, 128, 255]);
        expect(result?.mime, 'application/octet-stream');
        expect(
          await reopened.read(url.replace(path: '/2_11111111.png')),
          isNull,
        );
        final file = (await dir.list().toList()).whereType<File>().single;
        await file.writeAsBytes([1, 2]);
        expect(await reopened.read(url), isNull);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
  test('mutable config and account URLs are never cached', () {
    expect(
      GameDiskCache.cacheable(
        Uri.parse('https://cdn-sqhw.7road.net/config.xml'),
      ),
      isFalse,
    );
    expect(
      GameDiskCache.cacheable(
        Uri.parse('https://7.wan.com/login_12345678.php'),
      ),
      isFalse,
    );
  });
}
