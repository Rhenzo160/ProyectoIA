import 'package:flutter/services.dart';

class NotificationService {
  static const _mediaChannel =
      MethodChannel('com.example.reproductor_nuevo/media_session');

  Future<void> init() async {
    try {
      await _mediaChannel.invokeMethod('initMediaSession');
    } catch (_) {}
  }

  Future<void> show({
    required String title,
    required String artist,
    bool isPlaying = true,
    String? albumArtPath,
  }) async {
    try {
      await _mediaChannel.invokeMethod('updateMetadata', {
        'title': title,
        'artist': artist,
        'artPath': albumArtPath,
      });
      await _mediaChannel.invokeMethod('updatePlaybackState', {
        'isPlaying': isPlaying,
      });
    } catch (_) {}
  }

  Future<void> cancel() async {
    try {
      await _mediaChannel.invokeMethod('disposeMediaSession');
    } catch (_) {}
  }
}
