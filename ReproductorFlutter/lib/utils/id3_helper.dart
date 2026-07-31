import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class Id3Helper {
  static const _channel = MethodChannel('com.example.reproductor_nuevo/metadata');
  static final Map<String, Map<String, String>> _tagCache = {};
  static final Set<String> _loadingArt = {};

  static Future<Map<String, String>> extractTags(String filePath) async {
    if (_tagCache.containsKey(filePath)) {
      return _tagCache[filePath]!;
    }
    try {
      final result = await _channel.invokeMethod('getMetadata', {'path': filePath});
      if (result is Map) {
        final tags = Map<String, String>.from(result.map((k, v) => MapEntry(k.toString(), v.toString())));
        _tagCache[filePath] = tags;
        return tags;
      }
    } catch (_) {}
    final fallback = <String, String>{};
    final name = filePath.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    fallback['title'] = dot > 0 ? name.substring(0, dot) : name;
    fallback['artist'] = 'Desconocido';
    fallback['album'] = 'Desconocido';
    _tagCache[filePath] = fallback;
    return fallback;
  }

  static Future<String?> extractAlbumArt(String filePath) async {
    try {
      final result = await _channel.invokeMethod('getAlbumArt', {'path': filePath});
      if (result is String && File(result).existsSync()) {
        return result;
      }
    } catch (_) {}
    return null;
  }

  static String formatTitle(String filePath, Map<String, String>? tags) {
    if (tags != null && (tags['title']?.isNotEmpty ?? false)) {
      return tags['title']!;
    }
    final name = filePath.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static Future<List<String>> scanDirectories() async {
    try {
      final result = await _channel.invokeMethod('scanAudioDirectories');
      if (result is List) {
        return result.cast<String>();
      }
    } catch (_) {}
    return [];
  }

  static Future<String> getCachedArtPath(String songPath) async {
    final dir = await getTemporaryDirectory();
    final name = songPath.split(Platform.pathSeparator).last;
    final cacheFile = File('${dir.path}/album_art_$name');
    if (await cacheFile.exists()) return cacheFile.path;
    if (_loadingArt.contains(songPath)) return '';
    _loadingArt.add(songPath);
    try {
      final art = await extractAlbumArt(songPath);
      if (art != null) {
        await cacheFile.writeAsBytes(await File(art).readAsBytes());
        _loadingArt.remove(songPath);
        return cacheFile.path;
      }
    } catch (_) {}
    _loadingArt.remove(songPath);
    return '';
  }
}
