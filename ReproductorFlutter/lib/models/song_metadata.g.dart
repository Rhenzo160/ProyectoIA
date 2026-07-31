// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'song_metadata.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class SongMetadataAdapter extends TypeAdapter<SongMetadata> {
  @override
  final int typeId = 0;

  @override
  SongMetadata read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return SongMetadata(
      songPath: fields[0] as String,
      bpm: fields[1] as double,
      emotion: fields[2] as String,
      valence: fields[3] as double,
      genre: fields[4] as String,
      songId: fields[5] as String?,
      artworkPath: fields[6] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, SongMetadata obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.songPath)
      ..writeByte(1)
      ..write(obj.bpm)
      ..writeByte(2)
      ..write(obj.emotion)
      ..writeByte(3)
      ..write(obj.valence)
      ..writeByte(4)
      ..write(obj.genre)
      ..writeByte(5)
      ..write(obj.songId)
      ..writeByte(6)
      ..write(obj.artworkPath);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SongMetadataAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
