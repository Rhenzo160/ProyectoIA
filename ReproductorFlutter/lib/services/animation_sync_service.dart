import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/song_sync_model.dart';

class AnimationSyncService extends ChangeNotifier {
  SongSync? _currentSyncData;
  String? _currentEmotion;
  String? _currentGenre;
  String _currentSubtitleOriginal = "";
  String _currentSubtitleTranslation = "";
  String _currentBackgroundAsset = "";
  double _backgroundPlaybackSpeed = 1.0;
  int _currentPositionMs = 0;
  StreamSubscription<int>? _positionSubscription;

  SongSync? get syncData => _currentSyncData;
  String? get currentEmotion => _currentEmotion;
  String? get currentGenre => _currentGenre;
  String get currentSubtitleOriginal => _currentSubtitleOriginal;
  String get currentSubtitleTranslation => _currentSubtitleTranslation;
  String get currentBackgroundAsset => _currentBackgroundAsset;
  double get backgroundPlaybackSpeed => _backgroundPlaybackSpeed;

  void loadFromServerResponse(Map<String, dynamic> syncResponse) {
    if (syncResponse.containsKey("data")) {
      _currentSyncData = SongSync.fromJson(syncResponse["data"]);
    }
    if (syncResponse.containsKey("emotion")) {
      _currentEmotion = syncResponse["emotion"]["emotion"];
    }
    if (syncResponse.containsKey("genre")) {
      _currentGenre = syncResponse["genre"]["genre"];
    }
    notifyListeners();
  }

  void startSync(int initialPositionMs, Stream<int> positionStream) {
    _currentPositionMs = initialPositionMs;
    _positionSubscription?.cancel();
    _positionSubscription = positionStream.listen((position) {
      _currentPositionMs = position;
      _updateVisualsAndSubtitles();
    });
  }

  void stopSync() {
    _positionSubscription?.cancel();
    _positionSubscription = null;
  }

  void _updateVisualsAndSubtitles() {
    if (_currentSyncData == null) return;

    final currentSub = _currentSyncData!.subtitles.firstWhere(
      (sub) => _currentPositionMs >= sub.startMs && _currentPositionMs <= sub.endMs,
      orElse: () => SubtitleLine(startMs: 0, endMs: 0, textOriginal: "", textTranslation: ""),
    );
    _currentSubtitleOriginal = currentSub.textOriginal;
    _currentSubtitleTranslation = currentSub.textTranslation;

    final currentTrigger = _currentSyncData!.toneTriggers.lastWhere(
      (trigger) => _currentPositionMs >= trigger.timestampMs,
      orElse: () => _currentSyncData!.toneTriggers.first,
    );

    if (_currentBackgroundAsset != currentTrigger.visualAsset) {
      _currentBackgroundAsset = currentTrigger.visualAsset;
      _backgroundPlaybackSpeed = currentTrigger.intensity == "energetic" ? 2.0 : 1.0;
    }

    notifyListeners();
  }

  @override
  void dispose() {
    stopSync();
    super.dispose();
  }
}
