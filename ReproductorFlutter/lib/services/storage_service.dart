import 'package:hive/hive.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import '../models/song_metadata.dart';

class StorageService {
  static const String boxName = 'song_metadata';

  static Future<void> init() async {
    final appDocDir = await getApplicationDocumentsDirectory();
    Hive.init(appDocDir.path);
    Hive.registerAdapter(SongMetadataAdapter());
    await Hive.openBox<SongMetadata>(boxName);
  }

  static Box<SongMetadata> get box => Hive.box<SongMetadata>(boxName);

  static Future<void> saveMetadata(SongMetadata metadata) async {
    await box.put(metadata.songPath, metadata);
  }

  static SongMetadata? getMetadata(String songPath) {
    return box.get(songPath);
  }

  static List<SongMetadata> getAllMetadata() {
    return box.values.toList();
  }

  static List<SongMetadata> filterSongs({
    String? emotion,
    double? minBpm,
    double? maxBpm,
    String? genre,
  }) {
    return box.values.where((song) {
      bool matches = true;
      if (emotion != null && song.emotion != emotion) {
        matches = false;
      }
      if (minBpm != null && song.bpm < minBpm) {
        matches = false;
      }
      if (maxBpm != null && song.bpm > maxBpm) {
        matches = false;
      }
      if (genre != null && song.genre != genre) {
        matches = false;
      }
      return matches;
    }).toList();
  }
}