import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart' show MediaKit;
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  JustAudioMediaKit.ensureInitialized(linux:false, windows:true, android:false, iOS:false, macOS:false);
  final p = AudioPlayer();
  const f = r'C:\Users\Rhenzo Lopez\Music\Adele - Rolling In The Deep(MP3_160K).mp3';
  try {
    final d = await p.setFilePath(f);
    print('DURATION=$d');
    await p.play();
    await Future.delayed(const Duration(seconds: 2));
    print('STATE=${p.playerState.processingState} ${p.playerState.playing} POS=${p.position}');
  } catch (e) { print('ERROR=$e'); }
  await p.dispose();
}
