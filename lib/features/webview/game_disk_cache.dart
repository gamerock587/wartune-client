import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

class GameDiskCache {
  GameDiskCache({Future<Directory>? directory})
    : _directory =
          directory ??
          getApplicationCacheDirectory().then(
            (dir) => Directory('${dir.path}/wartune-assets'),
          );

  final Future<Directory> _directory;
  static const maxBytes = 256 * 1024 * 1024;

  static bool cacheable(Uri url) =>
      url.host == 'cdn-sqhw.7road.net' &&
      RegExp(r'_[a-f0-9]{8,32}\.[a-z0-9]+$').hasMatch(url.path);

  Future<File> _file(Uri url) async {
    final dir = await _directory;
    await dir.create(recursive: true);
    final key = sha256.convert(utf8.encode('${url.origin}${url.path}'));
    return File('${dir.path}/$key.cache');
  }

  Future<({Uint8List data, String mime})?> read(Uri url) async {
    if (!cacheable(url)) return null;
    try {
      final file = await _file(url);
      final bytes = await file.readAsBytes();
      final end = bytes.indexOf(10);
      if (end < 1 || end > 512) return null;
      final meta = jsonDecode(utf8.decode(bytes.sublist(0, end))) as Map;
      final data = bytes.sublist(end + 1);
      if (meta['length'] != data.length) return null;
      await file.setLastModified(DateTime.now());
      return (data: data, mime: meta['mime'] as String);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(Uri url, Uint8List data, String mime) async {
    if (!cacheable(url) || data.isEmpty || data.length > maxBytes) return;
    File? pending;
    try {
      final file = await _file(url);
      pending = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      final header = utf8.encode(
        '${jsonEncode({'length': data.length, 'mime': mime})}\n',
      );
      final contents = BytesBuilder(copy: false)
        ..add(header)
        ..add(data);
      await pending.writeAsBytes(contents.takeBytes(), flush: true);
      await pending.rename(file.path);
      final files = await file.parent
          .list()
          .where((f) => f.path.endsWith('.cache'))
          .cast<File>()
          .toList();
      final entries = await Future.wait(
        files.map((f) async => (file: f, stat: await f.stat())),
      );
      entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      var total = entries.fold<int>(0, (n, e) => n + e.stat.size);
      for (final entry in entries) {
        if (total <= maxBytes) break;
        await entry.file.delete();
        total -= entry.stat.size;
      }
    } catch (_) {
      // Storage pressure must not turn a successful download into a failure.
    } finally {
      try {
        if (pending != null && await pending.exists()) await pending.delete();
      } catch (_) {}
    }
  }
}
