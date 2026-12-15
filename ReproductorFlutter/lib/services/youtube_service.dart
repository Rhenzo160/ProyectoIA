import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// Resuelve enlaces de YouTube (incluidos `youtu.be` y `watch?v=`) a una URL
/// directa que libmpv/ExoPlayer pueda reproducir.
class YoutubeService {
  static final YoutubeExplode _yt = YoutubeExplode();

  static bool isYoutubeUrl(String url) {
    final u = url.toLowerCase();
    return u.contains('youtube.com/') || u.contains('youtu.be/');
  }

  static String? _videoId(String url) {
    try {
      final uri = Uri.parse(url);
      final host = uri.host.toLowerCase().replaceFirst('www.', '');
      if (host == 'youtu.be') {
        final id = uri.pathSegments.firstOrNull;
        return (id != null && id.length >= 10) ? id : null;
      }
      if (host == 'youtube.com' || host == 'm.youtube.com') {
        final id = uri.queryParameters['v'];
        if (id != null && id.length >= 10) return id;
        final parts = uri.pathSegments;
        final i = parts.indexWhere((p) => p == 'shorts' || p == 'embed');
        if (i >= 0 && parts.length > i + 1) return parts[i + 1];
      }
    } catch (_) {}
    return null;
  }

  /// Devuelve `(url reproducible, título)` o `null` si no se pudo resolver.
  static Future<({String url, String title})?> resolve(String rawUrl) async {
    final id = _videoId(rawUrl.trim());
    if (id == null) return null;

    final video = await _yt.videos.get(id);
    final manifest = await _yt.videos.streams.getManifest(id);

    // muxed = vídeo + audio en un solo archivo (mp4). Es lo más compatible.
    // La extensión del paquete expone `withHighestBitrate()`.
    if (manifest.muxed.isEmpty) return null;
    final stream = manifest.muxed.withHighestBitrate();

    return (url: stream.url.toString(), title: video.title);
  }

  static void close() => _yt.close();
}
