class SongSync {
  final List<SubtitleLine> subtitles;
  final List<ToneTrigger> toneTriggers;

  SongSync({required this.subtitles, required this.toneTriggers});

  factory SongSync.fromJson(Map<String, dynamic> json) {
    return SongSync(
      subtitles: (json['subtitles'] as List)
          .map((item) => SubtitleLine.fromJson(item))
          .toList(),
      toneTriggers: (json['tone_triggers'] as List)
          .map((item) => ToneTrigger.fromJson(item))
          .toList(),
    );
  }
}

class SubtitleLine {
  final int startMs;
  final int endMs;
  final String textOriginal;
  final String textTranslation;

  SubtitleLine({
    required this.startMs,
    required this.endMs,
    required this.textOriginal,
    required this.textTranslation,
  });

  factory SubtitleLine.fromJson(Map<String, dynamic> json) {
    return SubtitleLine(
      startMs: json['start_ms'],
      endMs: json['end_ms'],
      textOriginal: json['text_original'],
      textTranslation: json['text_translation'],
    );
  }
}

class ToneTrigger {
  final int timestampMs;
  final String intensity;
  final String visualAsset;

  ToneTrigger({
    required this.timestampMs,
    required this.intensity,
    required this.visualAsset,
  });

  factory ToneTrigger.fromJson(Map<String, dynamic> json) {
    return ToneTrigger(
      timestampMs: json['timestamp_ms'],
      intensity: json['intensity'],
      visualAsset: json['visual_asset'],
    );
  }
}
