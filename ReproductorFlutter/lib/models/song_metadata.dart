import 'package:hive/hive.dart';

part 'song_metadata.g.dart';

@HiveType(typeId: 0)
class SongMetadata extends HiveObject {
  @HiveField(0)
  final String songPath;

  @HiveField(1)
  final double bpm;

  @HiveField(2)
  final String emotion;

  @HiveField(3)
  final double valence;

  @HiveField(4)
  final String genre;

  @HiveField(5)
  final String? songId;

  @HiveField(6)
  final String? artworkPath; // Ruta a la imagen de carátula (opcional)

  SongMetadata({
    required this.songPath,
    required this.bpm,
    required this.emotion,
    required this.valence,
    required this.genre,
    this.songId,
    this.artworkPath,
  });
}
