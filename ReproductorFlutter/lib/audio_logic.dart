import 'dart:io';
import 'package:just_audio/just_audio.dart';

const Set<String> _audioExtensions = {
  '.mp3', '.wav', '.m4a', '.flac', '.ogg', '.aac', '.wma', '.opus',
};

class AudioLogic {
  final AudioPlayer player = AudioPlayer();

  Future<List<FileSystemEntity>> getMusicFromFolder(String folderPath) async {
    final dir = Directory(folderPath);
    if (await dir.exists()) {
      final List<FileSystemEntity> entities = await dir.list().toList();
      return entities.where((file) {
        final parts = file.path.toLowerCase().split('.');
        return parts.length > 1 && _audioExtensions.contains('.${parts.last}');
      }).toList();
    }
    return [];
  }

  Future<String?> tryLoadLrc(String audioPath) async {
    final lrcPath = audioPath.replaceAll(RegExp(r'\.(mp3|wav|m4a|flac|ogg|aac|wma|opus)$'), '.lrc');
    final file = File(lrcPath);
    if (await file.exists()) {
      return await file.readAsString();
    }
    return null;
  }
}