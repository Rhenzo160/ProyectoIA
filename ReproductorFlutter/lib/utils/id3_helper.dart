import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Lectura de metadatos y carátulas.
///
/// En Android usa el canal nativo (rápido y completo). En Windows/Linux el
/// canal no existe, así que se leen las etiquetas directamente del archivo:
/// ID3v1/ID3v2 (MP3), Vorbis (FLAC), átomos MP4 (M4A/AAC) y RIFF INFO (WAV).
class Id3Helper {
  static const _channel = MethodChannel('com.example.reproductor_nuevo/metadata');
  static final Map<String, Map<String, String>> _tagCache = {};
  static final Set<String> _loadingArt = {};

  static const _genreNames = <String>[
    'Blues', 'Classic Rock', 'Country', 'Dance', 'Disco', 'Funk', 'Grunge',
    'Hip-Hop', 'Jazz', 'Metal', 'New Age', 'Oldies', 'Other', 'Pop', 'R&B',
    'Rap', 'Reggae', 'Rock', 'Techno', 'Industrial', 'Alternative', 'Ska',
    'Death Metal', 'Pranks', 'Soundtrack', 'Euro-Techno', 'Ambient',
    'Trip-Hop', 'Vocal', 'Jazz+Funk', 'Fusion', 'Trance', 'Classical',
    'Instrumental', 'Acid', 'House', 'Game', 'Sound Clip', 'Gospel', 'Noise',
    'Alternative Rock', 'Bass', 'Soul', 'Punk', 'Space', 'Meditative',
    'Instrumental Pop', 'Instrumental Rock', 'Ethnic', 'Gothic', 'Darkwave',
    'Techno-Industrial', 'Electronic', 'Pop-Folk', 'Eurodance', 'Dream',
    'Southern Rock', 'Comedy', 'Cult', 'Gangsta', 'Top 40', 'Christian Rap',
    'Pop/Funk', 'Jungle', 'Native American', 'Cabaret', 'New Wave',
    'Psychedelic', 'Rave', 'Showtunes', 'Trailer', 'Lo-Fi', 'Tribal',
    'Acid Punk', 'Acid Jazz', 'Polka', 'Retro', 'Musical', 'Rock & Roll',
    'Hard Rock', 'Folk', 'Folk-Rock', 'National Folk', 'Swing', 'Fast Fusion',
    'Bebop', 'Latin', 'Revival', 'Celtic', 'Bluegrass', 'Avantgarde',
    'Gothic Rock', 'Progressive Rock', 'Psychedelic Rock', 'Symphonic Rock',
    'Slow Rock', 'Big Band', 'Chorus', 'Easy Listening', 'Acoustic', 'Humour',
    'Speech', 'Chanson', 'Opera', 'Chamber Music', 'Sonata', 'Symphony',
    'Booty Bass', 'Primus', 'Porn Groove', 'Satire', 'Slow Jam', 'Club',
    'Tango', 'Samba', 'Folklore', 'Ballad', 'Power Ballad', 'Rhythmic Soul',
    'Freestyle', 'Duet', 'Punk Rock', 'Drum Solo', 'A Cappella', 'Euro-House',
    'Dance Hall', 'Goa', 'Drum & Bass', 'Club-House', 'Hardcore', 'Terror',
    'Indie', 'BritPop', 'Afro-Punk', 'Polsk Punk', 'Beat',
    'Christian Gangsta Rap', 'Heavy Metal', 'Black Metal', 'Crossover',
    'Contemporary Christian', 'Christian Rock', 'Merengue', 'Salsa',
    'Thrash Metal', 'Anime', 'JPop', 'Synthpop', 'Abstract', 'Art Rock',
    'Baroque', 'Bhangra', 'Big Beat', 'Breakbeat', 'Chillout', 'Downtempo',
    'Dub', 'EBM', 'Eclectic', 'Electro', 'Electroclash', 'Emo',
    'Experimental', 'Garage', 'Global', 'IDM', 'Illbient', 'Industro-Goth',
    'Jam Band', 'Krautrock', 'Leftfield', 'Lounge', 'Math Rock', 'New Romantic',
    'Nu-Breakz', 'Post-Punk', 'Post-Rock', 'Psytrance', 'Shoegaze',
    'Space Rock', 'Trop Rock', 'World Music', 'Neoclassical', 'Audiobook',
    'Audio Theatre', 'Neue Deutsche Welle', 'Podcast', 'Indie Rock',
    'G-Funk', 'Dubstep', 'Garage Rock', 'Psybient',
  ];

  static const Map<String, String> _textFrames = {
    'TIT2': 'title',
    'TT2': 'title',
    'TPE1': 'artist',
    'TP1': 'artist',
    'TPE2': 'album_artist',
    'TALB': 'album',
    'TAL': 'album',
    'TCON': 'genre',
    'TCO': 'genre',
    'TYER': 'year',
    'TYE': 'year',
    'TDRC': 'year',
    'TRCK': 'track',
    'TRK': 'track',
  };

  static Future<Map<String, String>> extractTags(String filePath) async {
    if (_tagCache.containsKey(filePath)) {
      return _tagCache[filePath]!;
    }

    final tags = <String, String>{};

    // 1) Canal nativo (Android). En Windows/Linux falla y se ignora.
    try {
      final result =
          await _channel.invokeMethod('getMetadata', {'path': filePath});
      if (result is Map) {
        result.forEach((k, v) {
          final value = v?.toString().trim() ?? '';
          if (value.isNotEmpty) tags[k.toString()] = value;
        });
      }
    } catch (_) {}

    // 2) Lector Dart propio (Windows, Linux y respaldo en cualquier plataforma).
    if (_needsDartFallback(tags)) {
      try {
        final dartTags = await _readTagsFromFile(filePath);
        dartTags.forEach((key, value) {
          if (_isMissing(tags[key]) && !_isMissing(value)) {
            tags[key] = value;
          }
        });
      } catch (_) {}
    }

    // 3) Respaldo final con el nombre del archivo. Se reconoce el patrón
    //    "Artista - Título", típico de descargas, para no perder el artista
    //    cuando el archivo no trae etiquetas.
    final name = filePath.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    final baseName = dot > 0 ? name.substring(0, dot) : name;
    final dash = baseName.indexOf(' - ');
    if (dash > 0) {
      final possibleArtist = baseName.substring(0, dash).trim();
      final possibleTitle = _cleanDownloadName(baseName.substring(dash + 3));
      if (_isMissing(tags['artist']) && possibleArtist.isNotEmpty) {
        tags['artist'] = possibleArtist;
      }
      if (_isMissing(tags['title']) && possibleTitle.isNotEmpty) {
        tags['title'] = possibleTitle;
      }
    }
    if (_isMissing(tags['title'])) tags['title'] = _cleanDownloadName(baseName);
    if (_isMissing(tags['artist'])) tags['artist'] = 'Desconocido';
    if (_isMissing(tags['album'])) tags['album'] = 'Desconocido';

    _tagCache[filePath] = tags;
    return tags;
  }

  /// Limpia sufijos habituales de descarga: "(MP3_160K)", "[Official Video]".
  static String _cleanDownloadName(String value) {
    var text = value.trim();
    text = text.replaceAll(
      RegExp(r'\s*[\(\[](mp3|m4a|flac|wav|320k|160k|128k|official|video|lyrics?|letra|audio)[^\)\]]*[\)\]]',
          caseSensitive: false),
      '',
    );
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? value.trim() : text;
  }

  static bool _needsDartFallback(Map<String, String> tags) {
    if (tags.isEmpty) return true;
    if (Platform.isWindows || Platform.isLinux) return true;
    return _isMissing(tags['artist']) || _isMissing(tags['album']);
  }

  static bool _isMissing(String? value) {
    if (value == null) return true;
    final v = value.trim();
    if (v.isEmpty) return true;
    final lower = v.toLowerCase();
    return lower == 'desconocido' ||
        lower == 'unknown' ||
        lower == 'artista desconocido';
  }

  static Future<String?> extractAlbumArt(String filePath) async {
    // 1) Canal nativo.
    try {
      final result =
          await _channel.invokeMethod('getAlbumArt', {'path': filePath});
      if (result is String && File(result).existsSync()) {
        return result;
      }
    } catch (_) {}

    // 2) Lector Dart: carátula incrustada en el archivo.
    try {
      final bytes = await _readEmbeddedArt(filePath);
      if (bytes != null && bytes.length > 64) {
        final dir = await getTemporaryDirectory();
        final file = File(
          '${dir.path}${Platform.pathSeparator}embedded_art_${_stableHash(filePath)}.img',
        );
        await file.writeAsBytes(bytes, flush: false);
        return file.path;
      }
    } catch (_) {}
    return null;
  }

  static String formatTitle(String filePath, Map<String, String>? tags) {
    if (tags != null && !_isMissing(tags['title'])) {
      return tags['title']!;
    }
    final name = filePath.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static Future<List<String>> scanDirectories() async {
    try {
      final result = await _channel.invokeMethod('scanAudioDirectories');
      if (result is List && result.isNotEmpty) {
        return result.cast<String>();
      }
    } catch (_) {}
    // Fallback (Windows/desktop): carpetas comunes de música
    try {
      final candidates = <String>[];
      final home =
          Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) {
        for (final name in [
          'Music',
          'Música',
          'Downloads',
          'Descargas',
          'Documents',
          'Documentos',
        ]) {
          final d = Directory('$home${Platform.pathSeparator}$name');
          if (await d.exists()) candidates.add(d.path);
        }
      }
      return candidates;
    } catch (_) {}
    return [];
  }

  static Future<String> getCachedArtPath(String songPath) async {
    final dir = await getTemporaryDirectory();
    // La firma incluye tamaño y fecha para no reutilizar una carátula vieja
    // cuando el archivo cambia, y el hash evita choques entre canciones con
    // el mismo nombre en carpetas distintas.
    var signature = songPath;
    try {
      final stat = await File(songPath).stat();
      signature += '|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
    } catch (_) {}
    final cacheFile = File(
      '${dir.path}${Platform.pathSeparator}album_art_${_stableHash(signature)}.img',
    );
    if (await cacheFile.exists()) return cacheFile.path;
    if (_loadingArt.contains(songPath)) return '';
    _loadingArt.add(songPath);
    try {
      final art = await extractAlbumArt(songPath);
      if (art != null && File(art).existsSync()) {
        await cacheFile.writeAsBytes(await File(art).readAsBytes());
        return cacheFile.path;
      }
    } catch (_) {
      // Sin carátula: la interfaz usará el ícono por defecto.
    } finally {
      _loadingArt.remove(songPath);
    }
    return '';
  }

  // ───────────────────────── Lectura de etiquetas ─────────────────────────

  static Future<Map<String, String>> _readTagsFromFile(String path) async {
    final ext = _extension(path);
    if (ext == 'flac') return _readFlacTags(path);
    if (ext == 'm4a' || ext == 'mp4' || ext == 'm4v' || ext == 'aac') {
      return _readMp4Tags(path);
    }
    if (ext == 'wav' || ext == 'wave') return _readWavTags(path);
    if (ext == 'ogg' || ext == 'opus') return _readOggTags(path);
    return _readMp3Tags(path);
  }

  static Future<Uint8List?> _readEmbeddedArt(String path) async {
    final ext = _extension(path);
    if (ext == 'flac') return _readFlacArt(path);
    if (ext == 'm4a' || ext == 'mp4' || ext == 'm4v' || ext == 'aac') {
      return _readMp4Art(path);
    }
    if (ext == 'ogg' || ext == 'opus') return _readOggArt(path);
    if (ext == 'wav' || ext == 'wave') {
      return await _readId3Art(path) ?? await _readWavId3Art(path);
    }
    return _readId3Art(path);
  }

  static String _extension(String path) {
    final dot = path.lastIndexOf('.');
    return dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
  }

  static int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final code in value.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  // ───────────── MP3: ID3v2 + ID3v1 ─────────────

  static Future<Map<String, String>> _readMp3Tags(String path) async {
    Map<String, String> tags = {};
    try {
      tags = await _readId3v2Tags(path);
    } catch (_) {}
    if (_isMissing(tags['title']) ||
        _isMissing(tags['artist']) ||
        _isMissing(tags['album'])) {
      try {
        final v1 = await _readId3v1Tags(path);
        v1.forEach((key, value) {
          if (_isMissing(tags[key]) && !_isMissing(value)) tags[key] = value;
        });
      } catch (_) {}
    }
    return tags;
  }

  static Future<Map<String, String>> _readId3v2Tags(String path) async {
    final tags = <String, String>{};
    final raf = await File(path).open();
    try {
      final header = await raf.read(10);
      if (header.length < 10 ||
          header[0] != 0x49 ||
          header[1] != 0x44 ||
          header[2] != 0x33) {
        return tags;
      }
      final version = header[3];
      final flags = header[5];
      var size = _syncSafe(header, 6);
      if (version == 4 && (flags & 0x10) != 0) size += 10;
      if (size <= 0 || size > 64 * 1024 * 1024) return tags;

      var body = await raf.read(size);
      if ((flags & 0x80) != 0) body = _removeUnsynchronisation(body);

      var offset = 0;
      if (version == 3 && (flags & 0x40) != 0 && body.length >= 4) {
        offset = 4 + _be32(body, 0);
      } else if (version == 4 && (flags & 0x40) != 0 && body.length >= 4) {
        offset = _syncSafe(body, 0);
      }

      while (offset < body.length) {
        if (version == 2) {
          if (offset + 6 > body.length) break;
          final id = latin1.decode(body.sublist(offset, offset + 3));
          final frameSize =
              (body[offset + 3] << 16) | (body[offset + 4] << 8) | body[offset + 5];
          offset += 6;
          if (id.startsWith('\x00') || frameSize <= 0) break;
          final end = min(offset + frameSize, body.length);
          final data = body.sublist(offset, end);
          _applyTextFrame(tags, id, data);
          offset = end;
        } else {
          if (offset + 10 > body.length) break;
          final id = latin1.decode(body.sublist(offset, offset + 4));
          final frameSize = version == 4
              ? _syncSafe(body, offset + 4)
              : _be32(body, offset + 4);
          final frameFlags = (body[offset + 8] << 8) | body[offset + 9];
          offset += 10;
          if (id.startsWith('\x00') || frameSize <= 0) break;
          final end = min(offset + frameSize, body.length);
          final data = body.sublist(offset, end);
          // Marcos comprimidos o cifrados: se omiten.
          if ((frameFlags & 0x00C0) == 0) {
            _applyTextFrame(tags, id, data);
          }
          offset = end;
        }
      }
    } finally {
      await raf.close();
    }
    return tags;
  }

  static void _applyTextFrame(
    Map<String, String> tags,
    String id,
    Uint8List data,
  ) {
    final key = _textFrames[id];
    if (key == null) return;
    var value = _decodeTextFrame(data);
    if (key == 'genre') value = _cleanGenre(value);
    if (!_isMissing(value)) tags[key] = value;
  }

  static Future<Map<String, String>> _readId3v1Tags(String path) async {
    final tags = <String, String>{};
    final file = File(path);
    final length = await file.length();
    if (length < 128) return tags;
    final raf = await file.open();
    try {
      await raf.setPosition(length - 128);
      final data = await raf.read(128);
      if (data.length < 128 ||
          data[0] != 0x54 ||
          data[1] != 0x41 ||
          data[2] != 0x47) {
        return tags;
      }
      String field(int start, int end) => _cleanString(
            latin1.decode(data.sublist(start, end), allowInvalid: true),
          );
      tags['title'] = field(3, 33);
      tags['artist'] = field(33, 63);
      tags['album'] = field(63, 93);
      tags['year'] = field(93, 97);
      final genreIndex = data[127];
      if (genreIndex < _genreNames.length) {
        tags['genre'] = _genreNames[genreIndex];
      }
      tags.removeWhere((_, value) => _isMissing(value));
    } finally {
      await raf.close();
    }
    return tags;
  }

  static Future<Uint8List?> _readId3Art(String path) async {
    final raf = await File(path).open();
    try {
      final header = await raf.read(10);
      if (header.length < 10 ||
          header[0] != 0x49 ||
          header[1] != 0x44 ||
          header[2] != 0x33) {
        return null;
      }
      final version = header[3];
      final flags = header[5];
      var size = _syncSafe(header, 6);
      if (version == 4 && (flags & 0x10) != 0) size += 10;
      if (size <= 0 || size > 64 * 1024 * 1024) return null;
      var body = await raf.read(size);
      if ((flags & 0x80) != 0) body = _removeUnsynchronisation(body);

      var offset = 0;
      if (version == 3 && (flags & 0x40) != 0 && body.length >= 4) {
        offset = 4 + _be32(body, 0);
      } else if (version == 4 && (flags & 0x40) != 0 && body.length >= 4) {
        offset = _syncSafe(body, 0);
      }

      while (offset < body.length) {
        if (version == 2) {
          if (offset + 6 > body.length) break;
          final id = latin1.decode(body.sublist(offset, offset + 3));
          final frameSize =
              (body[offset + 3] << 16) | (body[offset + 4] << 8) | body[offset + 5];
          offset += 6;
          if (id.startsWith('\x00') || frameSize <= 0) break;
          final end = min(offset + frameSize, body.length);
          if (id == 'PIC') return _parseApic(body.sublist(offset, end), true);
          offset = end;
        } else {
          if (offset + 10 > body.length) break;
          final id = latin1.decode(body.sublist(offset, offset + 4));
          final frameSize = version == 4
              ? _syncSafe(body, offset + 4)
              : _be32(body, offset + 4);
          offset += 10;
          if (id.startsWith('\x00') || frameSize <= 0) break;
          final end = min(offset + frameSize, body.length);
          if (id == 'APIC') return _parseApic(body.sublist(offset, end), false);
          offset = end;
        }
      }
    } finally {
      await raf.close();
    }
    return null;
  }

  static Uint8List? _parseApic(Uint8List data, bool v22) {
    if (data.length < 8) return null;
    final encoding = data[0];
    var i = 1;
    if (v22) {
      i = 4; // formato de imagen de 3 bytes ("JPG"/"PNG")
    } else {
      while (i < data.length && data[i] != 0) {
        i++;
      }
      i++; // fin del MIME
    }
    if (i >= data.length) return null;
    i++; // tipo de imagen
    if (encoding == 1 || encoding == 2) {
      while (i + 1 < data.length && !(data[i] == 0 && data[i + 1] == 0)) {
        i += 2;
      }
      i += 2;
    } else {
      while (i < data.length && data[i] != 0) {
        i++;
      }
      i++;
    }
    if (i >= data.length) return null;
    return data.sublist(i);
  }

  // ───────────── FLAC: Vorbis comments + PICTURE ─────────────

  static Future<Map<String, String>> _readFlacTags(String path) async {
    final tags = <String, String>{};
    final raf = await File(path).open();
    try {
      final marker = await raf.read(4);
      if (latin1.decode(marker, allowInvalid: true) != 'fLaC') return tags;

      var last = false;
      while (!last) {
        final header = await raf.read(4);
        if (header.length < 4) break;
        last = (header[0] & 0x80) != 0;
        final type = header[0] & 0x7F;
        final length = (header[1] << 16) | (header[2] << 8) | header[3];
        if (length < 0) break;
        if (type == 4) {
          final data = await raf.read(length);
          _applyVorbisComments(tags, data);
        } else {
          await raf.setPosition(await raf.position() + length);
        }
      }
    } finally {
      await raf.close();
    }
    return tags;
  }

  static void _applyVorbisComments(Map<String, String> tags, Uint8List data) {
    if (data.length < 8) return;
    var offset = 0;
    final vendorLength = _le32(data, offset);
    offset += 4 + vendorLength;
    if (offset + 4 > data.length) return;
    final count = _le32(data, offset);
    offset += 4;
    if (count < 0 || count > 10000) return;

    for (var i = 0; i < count && offset + 4 <= data.length; i++) {
      final length = _le32(data, offset);
      offset += 4;
      if (length < 0 || offset + length > data.length) break;
      final line = utf8.decode(
        data.sublist(offset, offset + length),
        allowMalformed: true,
      );
      offset += length;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).toUpperCase();
      final value = line.substring(eq + 1).trim();
      if (value.isEmpty) continue;
      switch (key) {
        case 'TITLE':
          tags['title'] = value;
          break;
        case 'ARTIST':
          tags['artist'] = value;
          break;
        case 'ALBUM':
          tags['album'] = value;
          break;
        case 'GENRE':
          tags['genre'] = value;
          break;
        case 'DATE':
        case 'YEAR':
          tags['year'] = value.length >= 4 ? value.substring(0, 4) : value;
          break;
        case 'TRACKNUMBER':
          tags['track'] = value;
          break;
        case 'ALBUMARTIST':
        case 'ALBUM ARTIST':
          tags['album_artist'] = value;
          break;
      }
    }
  }

  static Future<Uint8List?> _readFlacArt(String path) async {
    final raf = await File(path).open();
    try {
      final marker = await raf.read(4);
      if (latin1.decode(marker, allowInvalid: true) != 'fLaC') return null;
      var last = false;
      while (!last) {
        final header = await raf.read(4);
        if (header.length < 4) break;
        last = (header[0] & 0x80) != 0;
        final type = header[0] & 0x7F;
        final length = (header[1] << 16) | (header[2] << 8) | header[3];
        if (length <= 0) break;
        if (type == 6) {
          final data = await raf.read(length);
          return _parseFlacPicture(data);
        }
        await raf.setPosition(await raf.position() + length);
      }
    } finally {
      await raf.close();
    }
    return null;
  }

  static Uint8List? _parseFlacPicture(Uint8List data) {
    var offset = 0;
    if (data.length < 32) return null;
    offset += 4; // tipo de imagen
    final mimeLength = _be32(data, offset);
    offset += 4;
    if (mimeLength < 0 || offset + mimeLength > data.length) return null;
    offset += mimeLength;
    final descLength = _be32(data, offset);
    offset += 4;
    if (descLength < 0 || offset + descLength > data.length) return null;
    offset += descLength;
    offset += 16; // ancho, alto, profundidad y colores
    if (offset + 4 > data.length) return null;
    final artLength = _be32(data, offset);
    offset += 4;
    if (artLength <= 0 || offset + artLength > data.length) return null;
    return data.sublist(offset, offset + artLength);
  }

  // ───────────── M4A/MP4: átomos ─────────────

  static Future<Map<String, String>> _readMp4Tags(String path) async {
    final tags = <String, String>{};
    final raf = await File(path).open();
    try {
      final length = await raf.length();
      await _walkMp4Atoms(raf, 0, length, tags, null, 0);
    } finally {
      await raf.close();
    }
    return tags;
  }

  static Future<Uint8List?> _readMp4Art(String path) async {
    Uint8List? art;
    final raf = await File(path).open();
    try {
      final length = await raf.length();
      await _walkMp4Atoms(raf, 0, length, <String, String>{}, (bytes) {
        art ??= bytes;
      }, 0);
    } finally {
      await raf.close();
    }
    return art;
  }

  static Future<void> _walkMp4Atoms(
    RandomAccessFile raf,
    int start,
    int end,
    Map<String, String> tags,
    void Function(Uint8List bytes)? onArt,
    int depth,
  ) async {
    if (depth > 8) return;
    var position = start;
    while (position + 8 <= end) {
      await raf.setPosition(position);
      final header = await raf.read(8);
      if (header.length < 8) break;
      var size = _be32(header, 0);
      final type = latin1.decode(header.sublist(4, 8), allowInvalid: true);
      var headerSize = 8;
      if (size == 1) {
        final extended = await raf.read(8);
        if (extended.length < 8) break;
        size = _be64(extended, 0);
        headerSize = 16;
      } else if (size == 0) {
        size = end - position;
      }
      if (size < headerSize) break;
      final contentStart = position + headerSize;
      final contentEnd = min(position + size, end);

      if (type == 'moov' || type == 'udta') {
        await _walkMp4Atoms(raf, contentStart, contentEnd, tags, onArt, depth + 1);
      } else if (type == 'meta') {
        await _walkMp4Atoms(raf, contentStart + 4, contentEnd, tags, onArt, depth + 1);
      } else if (type == 'ilst') {
        await _walkMp4Ilst(raf, contentStart, contentEnd, tags, onArt);
      }
      position = contentEnd;
    }
  }

  static Future<void> _walkMp4Ilst(
    RandomAccessFile raf,
    int start,
    int end,
    Map<String, String> tags,
    void Function(Uint8List bytes)? onArt,
  ) async {
    var position = start;
    while (position + 8 <= end) {
      await raf.setPosition(position);
      final header = await raf.read(8);
      if (header.length < 8) break;
      final size = _be32(header, 0);
      final key = latin1.decode(header.sublist(4, 8), allowInvalid: true);
      if (size < 8) break;
      final contentStart = position + 8;
      final contentEnd = min(position + size, end);
      if (contentStart + 8 <= contentEnd) {
        await raf.setPosition(contentStart);
        final dataHeader = await raf.read(8);
        if (dataHeader.length == 8) {
          final dataSize = _be32(dataHeader, 0);
          final dataType =
              latin1.decode(dataHeader.sublist(4, 8), allowInvalid: true);
          if (dataType == 'data' && dataSize >= 16) {
            final payloadLength = min(dataSize - 8, contentEnd - contentStart - 8);
            final payload = payloadLength > 0
                ? await raf.read(payloadLength)
                : Uint8List(0);
            if (payload.length >= 8) {
              final value = payload.sublist(8);
              _applyMp4Value(tags, key, value, onArt);
            }
          }
        }
      }
      position = contentEnd;
    }
  }

  static void _applyMp4Value(
    Map<String, String> tags,
    String key,
    Uint8List value,
    void Function(Uint8List bytes)? onArt,
  ) {
    if (key == 'covr') {
      if (value.isNotEmpty) onArt?.call(value);
      return;
    }
    if (key == 'trkn') {
      if (value.length >= 4) {
        final track = _be16(value, 2);
        if (track > 0) tags['track'] = track.toString();
      }
      return;
    }
    final text = _cleanString(
      utf8.decode(value, allowMalformed: true),
    );
    if (text.isEmpty) return;
    switch (key) {
      case '©nam':
        tags['title'] = text;
        break;
      case '©ART':
        tags['artist'] = text;
        break;
      case 'aART':
        tags['album_artist'] = text;
        break;
      case '©alb':
        tags['album'] = text;
        break;
      case '©gen':
        tags['genre'] = text;
        break;
      case 'gnre':
        tags['genre'] = text;
        break;
      case '©day':
        tags['year'] = text.length >= 4 ? text.substring(0, 4) : text;
        break;
    }
  }

  // ───────────── WAV: RIFF INFO + ID3 ─────────────

  static Future<Map<String, String>> _readWavTags(String path) async {
    final tags = <String, String>{};
    final raf = await File(path).open();
    try {
      final header = await raf.read(12);
      if (header.length < 12 ||
          latin1.decode(header.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
          latin1.decode(header.sublist(8, 12), allowInvalid: true) != 'WAVE') {
        return tags;
      }
      while (true) {
        final chunk = await raf.read(8);
        if (chunk.length < 8) break;
        final id = latin1.decode(chunk.sublist(0, 4), allowInvalid: true);
        final size = _le32(chunk, 4);
        if (size < 0) break;
        if (id == 'LIST') {
          final subtype = await raf.read(4);
          if (latin1.decode(subtype, allowInvalid: true) == 'INFO') {
            final infoEnd = await raf.position() + size - 4;
            while (await raf.position() + 8 <= infoEnd) {
              final sub = await raf.read(8);
              if (sub.length < 8) break;
              final subId = latin1.decode(sub.sublist(0, 4), allowInvalid: true);
              final subSize = _le32(sub, 4);
              if (subSize < 0 || subSize > 1024 * 1024) break;
              final value = await raf.read(subSize);
              final text = _cleanString(
                latin1.decode(value, allowInvalid: true),
              );
              switch (subId) {
                case 'INAM':
                  tags['title'] = text;
                  break;
                case 'IART':
                  tags['artist'] = text;
                  break;
                case 'IPRD':
                  tags['album'] = text;
                  break;
                case 'IGNR':
                  tags['genre'] = text;
                  break;
                case 'ICRD':
                  tags['year'] = text;
                  break;
              }
            }
            await raf.setPosition(infoEnd);
          } else {
            await raf.setPosition(await raf.position() + size - 4);
          }
        } else {
          await raf.setPosition(await raf.position() + size);
        }
      }
    } finally {
      await raf.close();
    }
    return tags;
  }

  static Future<Uint8List?> _readWavId3Art(String path) async {
    final raf = await File(path).open();
    try {
      final header = await raf.read(12);
      if (header.length < 12) return null;
      while (true) {
        final chunk = await raf.read(8);
        if (chunk.length < 8) break;
        final id = latin1.decode(chunk.sublist(0, 4), allowInvalid: true);
        final size = _le32(chunk, 4);
        if (size < 0) break;
        if (id == 'id3 ' || id == 'ID3 ') {
          final data = await raf.read(size);
          return _readId3ArtFromBytes(data);
        }
        await raf.setPosition(await raf.position() + size);
      }
    } finally {
      await raf.close();
    }
    return null;
  }

  static Future<Uint8List?> _readId3ArtFromBytes(Uint8List data) async {
    if (data.length < 10) return null;
    final temp = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}id3_probe_${DateTime.now().microsecondsSinceEpoch}.mp3',
    );
    try {
      await temp.writeAsBytes(data, flush: false);
      return await _readId3Art(temp.path);
    } finally {
      try {
        await temp.delete();
      } catch (_) {}
    }
  }

  // ───────────── OGG/Opus: comentarios Vorbis ─────────────

  static Future<Map<String, String>> _readOggTags(String path) async {
    final tags = <String, String>{};
    final raf = await File(path).open();
    try {
      final head = await raf.read(256 * 1024);
      // Vorbis: el paquete de comentarios es 0x03 + "vorbis" + datos.
      final vorbis = _findVorbisCommentPacket(head);
      if (vorbis >= 0) {
        _applyVorbisComments(tags, head.sublist(min(vorbis + 6, head.length)));
      } else {
        final opus = _indexOfAscii(head, 'OpusTags');
        if (opus >= 0) {
          _applyVorbisComments(tags, head.sublist(min(opus + 8, head.length)));
        }
      }
    } finally {
      await raf.close();
    }
    return tags;
  }

  /// Devuelve la posición de "vorbis" en el paquete de comentarios (0x03).
  static int _findVorbisCommentPacket(Uint8List data) {
    var from = 0;
    while (true) {
      final index = _indexOfAsciiFrom(data, 'vorbis', from);
      if (index < 0) return -1;
      if (index > 0 && data[index - 1] == 0x03) return index;
      from = index + 1;
    }
  }

  static Future<Uint8List?> _readOggArt(String path) async {
    // Las carátulas en OGG son poco frecuentes; se usa la imagen de carpeta.
    return null;
  }

  // ───────────── Utilidades de bytes y texto ─────────────

  static int _syncSafe(Uint8List data, int offset) {
    if (offset + 4 > data.length) return 0;
    return ((data[offset] & 0x7F) << 21) |
        ((data[offset + 1] & 0x7F) << 14) |
        ((data[offset + 2] & 0x7F) << 7) |
        (data[offset + 3] & 0x7F);
  }

  static int _be16(Uint8List data, int offset) {
    if (offset + 2 > data.length) return 0;
    return (data[offset] << 8) | data[offset + 1];
  }

  static int _be32(Uint8List data, int offset) {
    if (offset + 4 > data.length) return 0;
    return (data[offset] << 24) |
        (data[offset + 1] << 16) |
        (data[offset + 2] << 8) |
        data[offset + 3];
  }

  static int _be64(Uint8List data, int offset) {
    if (offset + 8 > data.length) return 0;
    return (_be32(data, offset) << 32) | _be32(data, offset + 4);
  }

  static int _le32(Uint8List data, int offset) {
    if (offset + 4 > data.length) return 0;
    return data[offset] |
        (data[offset + 1] << 8) |
        (data[offset + 2] << 16) |
        (data[offset + 3] << 24);
  }

  static Uint8List _removeUnsynchronisation(Uint8List data) {
    final out = <int>[];
    for (var i = 0; i < data.length; i++) {
      out.add(data[i]);
      if (data[i] == 0xFF && i + 1 < data.length && data[i + 1] == 0x00) {
        i++;
      }
    }
    return Uint8List.fromList(out);
  }

  static String _decodeTextFrame(Uint8List data) {
    if (data.isEmpty) return '';
    final encoding = data[0];
    final bytes = data.sublist(1);
    switch (encoding) {
      case 0:
        return _cleanString(latin1.decode(bytes, allowInvalid: true));
      case 1:
        return _decodeUtf16WithBom(bytes);
      case 2:
        return _decodeUtf16(bytes, littleEndian: false);
      case 3:
        return _cleanString(utf8.decode(bytes, allowMalformed: true));
      default:
        return _cleanString(latin1.decode(bytes, allowInvalid: true));
    }
  }

  static String _decodeUtf16WithBom(Uint8List bytes) {
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: false);
    }
    return _decodeUtf16(bytes, littleEndian: true);
  }

  static String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
    final units = <int>[];
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      units.add(
        littleEndian
            ? (bytes[i] | (bytes[i + 1] << 8))
            : ((bytes[i] << 8) | bytes[i + 1]),
      );
    }
    return _cleanString(String.fromCharCodes(units));
  }

  static String _cleanString(String value) {
    return value.replaceAll('\x00', '').trim();
  }

  static String _cleanGenre(String value) {
    final match = RegExp(r'^\((\d+)\)(.*)$').firstMatch(value);
    if (match != null) {
      final rest = match.group(2)?.trim() ?? '';
      if (rest.isNotEmpty) return rest;
      final index = int.tryParse(match.group(1) ?? '');
      if (index != null && index >= 0 && index < _genreNames.length) {
        return _genreNames[index];
      }
    }
    final numeric = int.tryParse(value);
    if (numeric != null && numeric >= 0 && numeric < _genreNames.length) {
      return _genreNames[numeric];
    }
    return value;
  }

  static int _indexOfAscii(Uint8List data, String needle) {
    return _indexOfAsciiFrom(data, needle, 0);
  }

  static int _indexOfAsciiFrom(Uint8List data, String needle, int from) {
    final pattern = latin1.encode(needle);
    outer:
    for (var i = from; i + pattern.length <= data.length; i++) {
      for (var j = 0; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}
