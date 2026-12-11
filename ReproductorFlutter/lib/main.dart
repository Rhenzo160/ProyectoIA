import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'services/storage_service.dart';
import 'services/api_service.dart';
import 'services/animation_sync_service.dart';
import 'services/websocket_service.dart';
import 'services/server_config_service.dart';
import 'services/update_service.dart';
import 'screens/server_config_screen.dart';
import 'models/song_metadata.dart';
import 'services/notification_service.dart';
import 'utils/id3_helper.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'screens/equalizer_screen.dart';

const Set<String> _audioExtensions = {
  '.mp3',
  '.wav',
  '.m4a',
  '.flac',
  '.ogg',
  '.aac',
  '.wma',
  '.opus',
};

class CustomColors {
  static const background = Color(0xFF0D0D0D);
  static const primary = Color(0xFF1565C0);
  static const secondary = Color(0xFF03FD0F);
  static const playAction = Color(0xFFD401FA);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    debugPrint('ðŸ”¥ FLUTTER ERROR: ${details.exception}\n${details.stack}');
  };
  await StorageService.init();
  await ServerConfigService.init();
  runApp(const MyMusicPlayer());
}

class MyMusicPlayer extends StatelessWidget {
  const MyMusicPlayer({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: CustomColors.background,
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final AndroidEqualizer? _equalizer =
      Platform.isAndroid ? AndroidEqualizer() : null;
  late final AudioPlayer _player = AudioPlayer(
    handleAudioSessionActivation: false,
    audioPipeline: _equalizer != null
        ? AudioPipeline(androidAudioEffects: [_equalizer as AndroidAudioEffect])
        : AudioPipeline(),
  );
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AnimationSyncService _animationService = AnimationSyncService();

  List<String> _folders = [];
  List<FileSystemEntity> _allSongs = [];
  List<FileSystemEntity> _filteredSongs = [];
  final Set<String> _favorites = {};
  String? _selectedFolder;
  String _currentTitle = "Nada sonando";
  List<Map<String, dynamic>> _lyrics = [];
  int _currentLyricIndex = -1;
  bool _isShuffle = false;
  bool _isSearchVisible = false;
  bool _isEmotionMenuVisible = false;
  int _currentSongIndex = -1;
  final bool _showTranslation = true;
  String? _deviceId;
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final double _minSheetSize = 0.15;
  final double _maxSheetSize = 1.0;
  Timer? _connectionTimer;
  bool _isConnected = false;

  final WebSocketService _wsService = WebSocketService();
  StreamSubscription? _playerPositionSubscription;
  StreamSubscription? _playerStateSubscription;
  StreamSubscription? _wsSubscription;
  VoidCallback? _animationServiceListener;
  bool _isSubtitleLoading = false;

  final NotificationService _notificationService = NotificationService();

  static const Map<String, List<double>> _genreEqPresets = {
    'rock': [-2.0, -1.0, 0.0, 2.0, 3.0, 4.0, 3.0, 2.0, 1.0, 0.0],
    'metal': [3.0, 4.0, 3.0, 1.0, 0.0, 1.0, 2.0, 3.0, 3.0, 2.0],
    'pop': [1.0, 1.0, 2.0, 3.0, 3.0, 2.0, 1.0, 0.0, 0.0, 0.0],
    'jazz': [3.0, 3.0, 2.0, 1.0, 0.0, 0.0, 1.0, 2.0, 2.0, 2.0],
    'classical': [4.0, 3.0, 2.0, 1.0, 0.0, 0.0, 0.0, 1.0, 2.0, 3.0],
    'electronic': [2.0, 3.0, 4.0, 4.0, 3.0, 1.0, 0.0, -1.0, -1.0, 0.0],
    'hip hop': [3.0, 4.0, 4.0, 3.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0],
    'reggae': [4.0, 3.0, 2.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0, 2.0],
    'blues': [3.0, 3.0, 2.0, 1.0, 0.0, 0.0, 1.0, 2.0, 2.0, 2.0],
    'country': [2.0, 2.0, 1.0, 0.0, 2.0, 3.0, 4.0, 3.0, 2.0, 1.0],
    'r&b': [1.0, 2.0, 3.0, 3.0, 2.0, 1.0, 0.0, -1.0, -1.0, 0.0],
    'latin': [3.0, 3.0, 2.0, 1.0, 0.0, 0.0, 0.0, 1.0, 2.0, 3.0],
    'reggaeton': [4.0, 4.0, 3.0, 2.0, 0.0, -1.0, -1.0, 0.0, 1.0, 2.0],
  };
  int _currentTab = 0;
  Map<String, List<String>> _albums = {};
  Map<String, List<String>> _artists = {};
  final Map<String, List<String>> _genrePlaylists = {};
  final Map<String, Map<String, String>> _songTags = {};
  Map<String, int> _playCount = {};
  bool _isSmartShuffle = false;
  bool _isAutoEq = false;
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _searchController = TextEditingController();
  bool _isListening = false;
  bool _hasVoiceSupport = false;

  static final _controlsChannel =
      MethodChannel('com.example.reproductor_nuevo/controls');
  static final _mediaChannel =
      MethodChannel('com.example.reproductor_nuevo/media_session');

  int _audioSessionId = 0;

  Future<int> _getAudioSessionId() async {
    if (_audioSessionId > 0) return _audioSessionId;
    try {
      final id = await _mediaChannel
          .invokeMethod<int>('getAudioSessionId')
          .timeout(const Duration(seconds: 2));
      if (id != null && id > 0) _audioSessionId = id;
    } catch (_) {}
    return _audioSessionId;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initApp());
    _notificationService.init();
    _playerPositionSubscription = _player.positionStream.listen(
      (pos) => _updateLyrics(pos),
    );
    _playerStateSubscription = _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _playNextSong();
      }
      _updateNotification();
    });
    _initVoice();
    _loadGenrePlaylists();
    _loadPlayCount();
    _loadSmartShufflePref();
    _animationServiceListener = () {
      if (mounted) setState(() {});
    };
    _animationService.addListener(_animationServiceListener!);
    _connectionTimer = Timer.periodic(
      const Duration(seconds: 12),
      (timer) => _checkConnection(),
    );
    _controlsChannel.setMethodCallHandler(_handleControlsCall);
  }

  Future<dynamic> _handleControlsCall(MethodCall call) async {
    switch (call.method) {
      case 'volumeTripleClick':
        if (!mounted) return null;
        _showSnackBar('ðŸ”Š Triple clic detectado, activando voz...');
        await _startVoiceSearch();
        return null;
      case 'mediaPlay':
        _player.play();
        _updateNotification();
        return null;
      case 'mediaPause':
        _player.pause();
        _updateNotification();
        return null;
      case 'mediaNext':
        _playNextSong();
        return null;
      case 'mediaPrev':
        _playPreviousSong();
        return null;
      default:
        return null;
    }
  }

  Future<void> _initApp() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _folders = prefs.getStringList('saved_folders') ?? [];
      final savedFavs = prefs.getStringList('favorites') ?? [];
      _favorites.addAll(savedFavs);
      _selectedFolder = _folders.isNotEmpty ? _folders.first : null;
    });
    if (Platform.isAndroid) {
      await [
        Permission.storage,
        Permission.audio,
        Permission.microphone,
        Permission.notification,
      ].request();
    }
    _deviceId = await _getDeviceId();
    if (_deviceId != null) {
      await ApiService.registerUser(_deviceId!);
    }
    if (_folders.isNotEmpty) {
      await _scanAllFolders();
    } else {
      await _loadSavedGenrePlaylists();
    }
    // Comprobar actualizaci?n por internet (no bloquea si no est? configurado)
    unawaited(_checkForAppUpdate());
  }

  Future<void> _checkForAppUpdate({bool manual = false}) async {
    final result = await UpdateService.checkForUpdate(includeSkipped: manual);
    if (!mounted) return;
    if (result.error != null) {
      if (manual) _showSnackBar(result.error!);
      return;
    }
    final info = result.info;
    if (info == null) {
      if (manual) _showSnackBar('No hay actualizaciones disponibles.');
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: !info.mandatory,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Actualizaci?n disponible'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Actual: ${UpdateService.currentVersion}+${UpdateService.currentBuild}'),
            const SizedBox(height: 6),
            Text('Nueva: ${info.latestVersion}', style: const TextStyle(fontWeight: FontWeight.bold)),
            if ((info.notes ?? '').isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(info.notes!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ],
          ],
        ),
        actions: [
          if (!info.mandatory)
            TextButton(
              onPressed: () async {
                await UpdateService.skipVersion(info.latestVersion);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Omitir'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Luego')),
          FilledButton(
            onPressed: () async {
              await UpdateService.openDownloadUrl(info.downloadUrl);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Descargar'),
          ),
        ],
      ),
    );
  }

  Future<String> _getDeviceId() async {
    final deviceInfo = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final androidInfo = await deviceInfo.androidInfo;
      return androidInfo.id;
    } else if (Platform.isIOS) {
      final iosInfo = await deviceInfo.iosInfo;
      return iosInfo.identifierForVendor ?? 'unknown-ios';
    }
    return 'unknown-device';
  }

  Future<void> _checkConnection() async {
    final connected = await ApiService.checkConnection();
    if (!mounted) return;
    setState(() => _isConnected = connected);
  }

  void _updateLyrics(Duration pos) {
    int index = _lyrics.lastIndexWhere((l) => l['time'] <= pos);
    if (index != _currentLyricIndex && index != -1) {
      setState(() => _currentLyricIndex = index);
    }
  }

  Future<void> _scanAllFolders() async {
    final futures = _folders.map((folder) async {
      try {
        final dir = Directory(folder);
        if (await dir.exists()) {
          final entities = await dir.list().toList();
          return entities.where((e) {
            final parts = e.path.toLowerCase().split('.');
            return parts.length > 1 &&
                _audioExtensions.contains('.${parts.last}');
          }).toList();
        }
      } catch (e) {
        debugPrint("Error al escanear carpeta $folder: $e");
      }
      return <FileSystemEntity>[];
    }).toList();
    final results = await Future.wait(futures);
    final allSongs = results.expand((list) => list).toList();
    if (!mounted) return;
    setState(() {
      _allSongs = allSongs;
      _filteredSongs = List.from(_allSongs);
    });
    _extractAllMetadata();
  }

  Future<void> _autoScanDirectories() async {
    try {
      _showSnackBar('ðŸ” Escaneando dispositivo...');
      final dirs = await Id3Helper.scanDirectories();
      for (final dir in dirs) {
        if (!_folders.contains(dir)) {
          _folders.add(dir);
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('saved_folders', _folders);
      if (_folders.isNotEmpty) {
        await _scanAllFolders();
      }
      if (!mounted) return;
      _showSnackBar('âœ… Escaneo completo: ${_folders.length} carpetas');
    } catch (e) {
      debugPrint('Auto-scan error: $e');
      if (!mounted) return;
      _showSnackBar('âŒ Error al escanear: $e');
    }
  }

  Future<void> _scanFolder(String path) async {
    try {
      final dir = Directory(path);
      if (await dir.exists()) {
        final entities = await dir.list().toList();
        if (!mounted) return;
        setState(() {
          _selectedFolder = path;
          _allSongs = entities.where((e) {
            final parts = e.path.toLowerCase().split('.');
            return parts.length > 1 &&
                _audioExtensions.contains('.${parts.last}');
          }).toList();
          _filteredSongs = List.from(_allSongs);
        });
        _extractAllMetadata();
      }
    } catch (e) {
      debugPrint("Error al escanear: $e");
    }
  }

  void _playWeightedRandom() {
    if (_allSongs.isEmpty) return;
    final pool = _isSmartShuffle ? _buildSmartShufflePool() : _allSongs;
    final pick = pool[Random().nextInt(pool.length)];
    _playSong(pick);
  }

  Future<void> _playSong(FileSystemEntity file) async {
    try {
      final index = _allSongs.indexWhere((s) => s.path == file.path);
      if (!mounted) return;
      setState(() {
        _currentSongIndex = index;
        _currentTitle = file.path.split(Platform.pathSeparator).last;
        _currentLyricIndex = -1;
        _lyrics = [];
        _isSubtitleLoading = true;
      });

      await _player.setFilePath(file.path);
      await _player.play();

      _incrementPlayCount(file.path);
      if (_isAutoEq) {
        await _ensureTags(file.path);
        final tags = _songTags[file.path];
        final genre = tags?['genre']?.toLowerCase() ?? '';
        _applyGenreEqPreset(genre);
      }

      var metadata = StorageService.getMetadata(file.path);
      Map<String, dynamic>? httpResponse;
      final filename = file.path.split(Platform.pathSeparator).last;

      _wsSubscription?.cancel();

      Future<Map<String, dynamic>?> fetchHttpFallback() async {
        try {
          return await ApiService.analyzeAudio(File(file.path));
        } catch (e) {
          debugPrint("HTTP fallback error: $e");
          return null;
        }
      }

      final httpFuture = fetchHttpFallback();

      try {
        final wsStream = _wsService.connect(
          filename: filename,
          translate: true,
        );
        final List<Map<String, dynamic>> wsLyrics = [];
        _wsSubscription = wsStream.listen(
          (msg) {
            if (!mounted) return;
            final type = msg['type'] as String?;
            if (type == 'segment') {
              final start = msg['start'];
              if (start == null) return;
              wsLyrics.add({
                'time': Duration(milliseconds: ((start as num) * 1000).toInt()),
                'text': msg['text'] as String? ?? '',
                'translation': msg['translation'] as String?,
              });
            } else if (type == 'complete') {
              _wsSubscription?.cancel();
              if (!mounted) return;
              wsLyrics.sort(
                (a, b) =>
                    (a['time'] as Duration).compareTo(b['time'] as Duration),
              );
              setState(() {
                _lyrics = wsLyrics;
                _isSubtitleLoading = false;
              });
            } else if (type == 'status') {
              debugPrint("WebSocket status: ${msg['message']}");
            } else if (type == 'error') {
              debugPrint("WebSocket error: ${msg['message']}");
              _wsSubscription?.cancel();
            }
          },
          onError: (err) {
            debugPrint("WebSocket stream error: $err");
          },
          onDone: () {},
          cancelOnError: false,
        );
      } catch (e) {
        debugPrint("WebSocket connection error: $e");
      }

      httpResponse = await httpFuture;

      if (httpResponse != null && httpResponse['status'] == 'success') {
        if (metadata == null) {
          final data = httpResponse['data'];
          if (data != null) {
            metadata = SongMetadata(
              songPath: file.path,
              bpm: ((data['bpm'] as num?)?.toDouble() ?? 120.0),
              emotion: data['emotion'] as String? ?? 'neutral',
              valence: ((data['valence'] as num?)?.toDouble() ?? 0.5),
              genre: data['genre'] as String? ?? 'unknown',
              songId: data['songId'] as String?,
            );
            await StorageService.saveMetadata(metadata);
            _addToGenrePlaylist(file.path, metadata.genre);
          }
        }

        if (_deviceId != null) {
          final histData = metadata != null
              ? {
                  'bpm': metadata.bpm,
                  'emotion': metadata.emotion,
                  'genre': metadata.genre,
                  'valence': metadata.valence,
                }
              : (httpResponse['data'] ?? {});
          await ApiService.addHistoryEntry(
            deviceId: _deviceId!,
            songPath: file.path,
            bpm: ((histData['bpm'] as num?)?.toDouble() ?? 120.0),
            emotion: histData['emotion'] as String? ?? 'neutral',
            genre: histData['genre'] as String? ?? 'unknown',
            valence: ((histData['valence'] as num?)?.toDouble() ?? 0.5),
          );
        }

        if (_lyrics.isEmpty) {
          final serverLyricsRaw = httpResponse['lyrics'];
          if (serverLyricsRaw is List) {
            final serverLyrics = serverLyricsRaw.cast<Map<String, dynamic>>();
            if (!mounted) return;
            setState(() {
              _lyrics = serverLyrics.map((l) {
                final start = l['start'];
                return {
                  'time': Duration(
                    milliseconds: (((start is num) ? start : 0.0) * 1000)
                        .toInt(),
                  ),
                  'text': l['text'] as String? ?? '',
                  'translation': l['translation'] as String?,
                };
              }).toList();
              _isSubtitleLoading = false;
            });
            final sync = httpResponse['sync'];
            if (sync != null) {
              _animationService.loadFromServerResponse(
                Map<String, dynamic>.from(sync),
              );
              final positionMsStream = _player.positionStream.map(
                (pos) => pos.inMilliseconds,
              );
              _animationService.startSync(0, positionMsStream);
            }
          }
        }
      }

      if (_lyrics.isEmpty && !mounted) return;
      if (_lyrics.isEmpty) {
        await _parseLrc(file.path);
      }

      if (!mounted) return;
      setState(() {
        _isSubtitleLoading = false;
      });
      _cacheAlbumArt(file.path);
      _updateNotification();
    } catch (e) {
      debugPrint("Error al reproducir: $e");
      if (mounted) setState(() => _isSubtitleLoading = false);
    }
  }

  Future<void> _parseLrc(String audioPath) async {
    final lrcFile = File(audioPath.replaceAll(RegExp(r'\.mp3$'), '.lrc'));
    if (await lrcFile.exists()) {
      final content = await lrcFile.readAsLines();
      final regExp = RegExp(r'\[(\d+):(\d+\.?\d*)\](.*)');
      List<Map<String, dynamic>> temp = [];
      for (var line in content) {
        final match = regExp.firstMatch(line);
        if (match != null) {
          final min = int.parse(match.group(1)!);
          final sec = double.parse(match.group(2)!);
          final duration = Duration(
            milliseconds: (min * 60000 + sec * 1000).toInt(),
          );
          temp.add({'time': duration, 'text': match.group(3)!.trim()});
        }
      }
      if (!mounted) return;
      setState(() {
        _lyrics = temp;
        _isSubtitleLoading = false;
      });
    } else {
      if (!mounted) return;
      setState(() {
        _lyrics = [
          {'time': Duration.zero, 'text': 'Sin subtÃ­tulos disponibles'},
        ];
        _currentLyricIndex = 0;
        _isSubtitleLoading = false;
      });
    }
  }

  void _playNextSong() {
    if (_isShuffle || _isSmartShuffle) {
      _playWeightedRandom();
    } else {
      if (_currentSongIndex < _allSongs.length - 1) {
        _playSong(_allSongs[_currentSongIndex + 1]);
      } else if (_allSongs.isNotEmpty) {
        _playSong(_allSongs[0]);
      }
    }
  }

  Future<void> _applyGenreEqPreset(String genre) async {
    // Ecualizador Android (just_audio) solo en Android.
    final eq = _equalizer;
    if (eq == null) return;
    try {
      final key = _genreEqPresets.keys.firstWhere(
        (k) => genre.contains(k),
        orElse: () => '',
      );
      if (key.isEmpty) return;
      final preset = _genreEqPresets[key]!;
      AndroidEqualizerParameters? params;
      for (int attempt = 0; attempt < 10; attempt++) {
        try {
          params = await eq.parameters.timeout(
            const Duration(milliseconds: 300),
          );
          break;
        } catch (_) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
      if (params == null) return;
      await eq.setEnabled(true);
      for (int i = 0; i < preset.length && i < params.bands.length; i++) {
        await params.bands[i].setGain(preset[i]);
      }
    } catch (_) {}
  }

  Future<void> _ensureTags(String path) async {
    if (!_songTags.containsKey(path)) {
      final tags = await Id3Helper.extractTags(path);
      _songTags[path] = tags;
    }
  }

  Future<void> _filterSimilarSongs() async {
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) return;
    final curPath = _allSongs[_currentSongIndex].path;
    await _ensureTags(curPath);
    final tags = _songTags[curPath];
    final artist = tags?['artist']?.toLowerCase() ?? '';
    final genre = tags?['genre']?.toLowerCase() ?? '';
    final similar = <FileSystemEntity>[];
    for (final s in _allSongs) {
      if (s.path == curPath) continue;
      await _ensureTags(s.path);
      final t = _songTags[s.path];
      if (t == null) continue;
      if (artist.isNotEmpty && t['artist']?.toLowerCase() == artist) {
        similar.add(s);
      } else if (genre.isNotEmpty && t['genre']?.toLowerCase() == genre) {
        similar.add(s);
      }
    }
    if (!mounted) return;
    setState(() {
      _filteredSongs = similar.isNotEmpty ? similar : List.from(_allSongs);
      _isSearchVisible = true;
    });
  }

  void _playPreviousSong() {
    if (_currentSongIndex > 0) {
      _playSong(_allSongs[_currentSongIndex - 1]);
    } else if (_allSongs.isNotEmpty) {
      _playSong(_allSongs[_allSongs.length - 1]);
    }
  }

  Future<void> _updateNotification() async {
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) return;
    final path = _allSongs[_currentSongIndex].path;
    final tags = _songTags[path];
    final title = Id3Helper.formatTitle(path, tags);
    final artist = tags?['artist'] ?? 'Desconocido';
    final artPath = _albumArtCache[path];
    await _notificationService.show(
      title: title,
      artist: artist,
      isPlaying: _player.playing,
      albumArtPath: artPath,
    );
  }

  final Map<String, String> _albumArtCache = {};

  Future<void> _cacheAlbumArt(String songPath) async {
    if (_albumArtCache.containsKey(songPath)) return;
    final artPath = await Id3Helper.getCachedArtPath(songPath);
    if (artPath.isNotEmpty) {
      _albumArtCache[songPath] = artPath;
    }
  }

  Future<void> _loadPlayCount() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('play_count');
    if (raw != null) {
      final decoded = Map<String, dynamic>.from(jsonDecode(raw));
      _playCount = decoded.map((k, v) => MapEntry(k, (v as num).toInt()));
    }
  }

  Future<void> _savePlayCount() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('play_count', jsonEncode(_playCount));
  }

  Future<void> _loadSmartShufflePref() async {
    final prefs = await SharedPreferences.getInstance();
    _isSmartShuffle = prefs.getBool('smart_shuffle') ?? false;
    _isAutoEq = prefs.getBool('auto_eq') ?? false;
  }

  void _incrementPlayCount(String path) {
    _playCount[path] = (_playCount[path] ?? 0) + 1;
    _savePlayCount();
  }

  List<FileSystemEntity> _buildSmartShufflePool() {
    final pool = <FileSystemEntity>[];
    for (final song in _allSongs) {
      final tags = _songTags[song.path];
      final currentTags = _currentSongIndex >= 0 && _currentSongIndex < _allSongs.length
          ? _songTags[_allSongs[_currentSongIndex].path]
          : null;
      var weight = 1;
      if (_favorites.contains(song.path)) weight += 3;
      final count = _playCount[song.path] ?? 0;
      if (count < 3) weight += 3;
      else if (count < 10) weight += 2;
      else weight = (weight + 2) ~/ (count ~/ 5 + 1);
      if (currentTags != null && tags != null) {
        final sameArtist = tags['artist'] != null &&
            currentTags['artist'] != null &&
            tags['artist'] == currentTags['artist'];
        final sameGenre = tags['genre'] != null &&
            currentTags['genre'] != null &&
            tags['genre'] == currentTags['genre'];
        if (sameArtist) weight = (weight + 1) ~/ 2;
        if (sameGenre) weight = (weight + 1) ~/ 2;
      }
      for (int i = 0; i < weight; i++) pool.add(song);
    }
    return pool;
  }

  void _toggleFavorite(String path) async {
    setState(() {
      _favorites.contains(path)
          ? _favorites.remove(path)
          : _favorites.add(path);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('favorites', _favorites.toList());
  }

  Future<void> _extractAllMetadata() async {
    for (final song in _allSongs) {
      if (!mounted) return;
      final path = song.path;
      if (_songTags.containsKey(path)) continue;
      final tags = await Id3Helper.extractTags(path);
      _songTags[path] = tags;
      if (tags['title']?.isNotEmpty ?? false) {
        _allSongs.sort((a, b) {
          final aTitle =
              _songTags[a.path]?['title'] ??
              a.path.split(Platform.pathSeparator).last;
          final bTitle =
              _songTags[b.path]?['title'] ??
              b.path.split(Platform.pathSeparator).last;
          return aTitle.compareTo(bTitle);
        });
      }
      _cacheAlbumArt(path);
    }
    _buildAlbumAndArtistData();
    _reloadGenrePlaylistsFromMetadata();
    if (mounted) setState(() {});
  }

  void _reloadGenrePlaylistsFromMetadata() {
    _genrePlaylists.clear();
    for (final song in _allSongs) {
      final meta = StorageService.getMetadata(song.path);
      if (meta != null && meta.genre.isNotEmpty && meta.genre != 'unknown') {
        _addToGenrePlaylistSync(song.path, meta.genre);
      } else {
        final tags = _songTags[song.path];
        final id3Genre = tags?['genre'];
        if (id3Genre != null && id3Genre.isNotEmpty && id3Genre != 'unknown') {
          _addToGenrePlaylistSync(song.path, id3Genre);
        }
      }
    }
    if (_genrePlaylists.isEmpty) {
      for (final song in _allSongs) {
        final meta = StorageService.getMetadata(song.path);
        final emotion = meta?.emotion;
        if (emotion != null && emotion.isNotEmpty && emotion != 'neutral') {
          _addToGenrePlaylistSync(song.path, emotion);
        }
      }
    }
    _saveGenrePlaylists();
  }

  void _addToGenrePlaylistSync(String songPath, String genre) {
    final key = genre.isNotEmpty && genre != 'unknown' ? genre : 'Sin gÃ©nero';
    _genrePlaylists.putIfAbsent(key, () => []);
    if (!_genrePlaylists[key]!.contains(songPath)) {
      _genrePlaylists[key]!.add(songPath);
    }
  }

  void _buildAlbumAndArtistData() {
    final albums = <String, List<String>>{};
    final artists = <String, List<String>>{};
    for (final song in _allSongs) {
      final tags = _songTags[song.path];
      final album = tags?['album'];
      final artist = tags?['artist'];
      final key = (album != null && album.isNotEmpty) ? album : 'Sin Ã¡lbum';
      albums.putIfAbsent(key, () => []).add(song.path);
      final artistKey = (artist != null && artist.isNotEmpty)
          ? artist
          : 'Desconocido';
      artists.putIfAbsent(artistKey, () => []).add(song.path);
    }
    if (mounted) {
      setState(() {
        _albums = albums;
        _artists = artists;
      });
    }
  }

  void _removeFolder(String path) async {
    if (!mounted) return;
    setState(() {
      _folders.remove(path);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('saved_folders', _folders);
    if (_folders.isNotEmpty) {
      await _scanAllFolders();
    } else {
      if (!mounted) return;
      setState(() {
        _allSongs.clear();
        _filteredSongs.clear();
        _selectedFolder = null;
      });
    }
  }

  void _filterByEmotion(String? emotion) async {
    if (emotion == null) {
      setState(() {
        _filteredSongs = List.from(_allSongs);
        _isEmotionMenuVisible = false;
      });
      return;
    }

    // 1) Prefer server-backed playlist (history per device + emotion)
    Set<String> paths = {};
    if (_isConnected && _deviceId != null) {
      final playlist = await ApiService.getPlaylistByEmotion(_deviceId!, emotion);
      if (playlist != null) {
        for (final item in playlist) {
          final p = item['song_path'] as String?;
          if (p != null && p.isNotEmpty) paths.add(p);
        }
      }
    }

    // 2) Local metadata fallback (tolerant to label variants)
    if (paths.isEmpty) {
      final filtered = StorageService.filterSongs(emotion: emotion);
      paths = filtered.map((m) => m.songPath).toSet();
      if (paths.isEmpty) {
        // tolerate legacy/variant labels (e.g. server "Alegre" vs "Alegre/Positivo")
        final all = StorageService.getAllMetadata();
        final needle = emotion.toLowerCase();
        for (final m in all) {
          final e = m.emotion.toLowerCase();
          if (e == needle || e.contains(needle) || needle.contains(e)) {
            paths.add(m.songPath);
          }
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _filteredSongs = _allSongs.where((s) => paths.contains(s.path)).toList();
      _isEmotionMenuVisible = false;
    });

    if (_filteredSongs.isEmpty && mounted) {
      _showSnackBar('No hay canciones con emoci?n "$emotion" todav?a. Reproduce algunas para entrenar el historial.');
    }
  }

  Future<void> _startRecording() async {
    if (await _audioRecorder.hasPermission()) {
      final appDir = await getTemporaryDirectory();
      final path =
          '${appDir.path}/recording_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _audioRecorder.start(const RecordConfig(), path: path);
    }
  }

  Future<String?> _stopRecording() async {
    final path = await _audioRecorder.stop();
    return path;
  }

  Timer? _initialListenTimer;

  Future<void> _initVoice() async {
    _hasVoiceSupport = await _speech.initialize();
    if (!mounted) return;
    setState(() {});
    if (_hasVoiceSupport) {
      _startInitialListening();
    }
  }

  void _startInitialListening() {
    if (!_hasVoiceSupport || !_speech.isAvailable) return;
    _isListening = true;
    _showSnackBar('ðŸŽ¤ Escuchando... di un comando');
    _speech.listen(
      listenOptions: stt.SpeechListenOptions(partialResults: true),
      onResult: (result) {
        if (!mounted) return;
        if (!result.finalResult) return;
        _initialListenTimer?.cancel();
        _isListening = false;
        _speech.stop();
        _processVoiceCommand(result.recognizedWords.trim());
      },
    );
    _initialListenTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      _isListening = false;
      _speech.stop();
      setState(() {});
    });
  }

  Future<void> _startVoiceSearch() async {
    if (!_hasVoiceSupport || !_speech.isAvailable) {
      if (!mounted) return;
      await _startRecording();
      await Future.delayed(const Duration(seconds: 3));
      final path = await _stopRecording();
      if (!mounted) return;
      if (path != null) {
        final response = await ApiService.searchVoice(File(path));
        if (response != null && response['status'] == 'success') {
          final query = (response['query'] as String? ?? '')
              .replaceAll('.m4a', '')
              .replaceAll('.wav', '');
          if (!mounted) return;
          _processVoiceCommand(query);
        }
      }
      return;
    }
      if (_isListening) {
        _speech.stop();
        _initialListenTimer?.cancel();
      }
      final available = await _speech.initialize();
      if (!mounted) return;
      if (available) {
        setState(() => _isListening = true);
        _speech.listen(
          onResult: (result) {
            if (!mounted) return;
            if (!result.finalResult) return;
            _isListening = false;
            _processVoiceCommand(result.recognizedWords.trim());
          },
        );
      }
  }

  Future<void> _stopVoiceSearch() async {
    _initialListenTimer?.cancel();
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
    }
  }

  void _processVoiceCommand(String text) {
    final lower = text.toLowerCase().trim();
    _searchController.text = text;
    _isSearchVisible = true;

    // â”€â”€ Prioridad 1: Favoritos â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
    if (lower == 'quiero mi favorito' ||
        lower == 'quiero mis favoritos' ||
        lower == 'reproduce mis favoritos' ||
        lower == 'pon mis favoritos' ||
        lower == 'pon favoritos') {
      setState(() {
        _filteredSongs = _allSongs
            .where((s) => _favorites.contains(s.path))
            .toList();
      });
      if (_filteredSongs.isEmpty) {
        _showSnackBar('No tienes canciones favoritas');
      } else {
        _showSnackBar('${_filteredSongs.length} favoritos encontrados');
        _playSong(_filteredSongs.first);
      }
      return;
    }

    // â”€â”€ Prioridad 2: Artista (sujeto "a") â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
    final String? artistName = _extractArtistName(lower, text);
    if (artistName != null && artistName.isNotEmpty) {
      setState(() {
        _filteredSongs = _allSongs.where((s) {
          final tags = _songTags[s.path];
          final artist = tags?['artist'] ?? '';
          return artist.toLowerCase().contains(artistName.toLowerCase());
        }).toList();
      });
      if (_filteredSongs.isNotEmpty) {
        _playSong(_filteredSongs.first);
      } else {
        _showSnackBar('No encontrÃ© al artista "$artistName"');
      }
      return;
    }

    // â”€â”€ Prioridad 3: CanciÃ³n especÃ­fica (sin "a" posterior) â”€
    final String? songQuery = _extractSongQuery(lower, text);
    if (songQuery != null && songQuery.isNotEmpty) {
      setState(() {
        _filteredSongs = _allSongs
            .where((s) =>
                s.path.toLowerCase().contains(songQuery.toLowerCase()))
            .toList();
      });
      if (_filteredSongs.isNotEmpty) {
        _playSong(_filteredSongs.first);
        final title = _songTags[_filteredSongs.first.path]?['title'] ??
            _filteredSongs.first.path.split(Platform.pathSeparator).last;
        _showSnackBar('Reproduciendo: $title');
      } else {
        _showSnackBar('No encontrÃ© "$songQuery"');
      }
      return;
    }

    // â”€â”€ Prioridad 4: Comandos de una sola palabra â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
    if (lower == 'reproduce' ||
        lower == 'reproducir' ||
        lower == 'continuar' ||
        lower == 'reanudar' ||
        lower == 'sigue') {
      _player.play();
      _showSnackBar('Reproduciendo');
      return;
    }
    if (lower == 'pausa' || lower == 'pausar' || lower == 'detente' || lower == 'para') {
      _player.pause();
      _showSnackBar('Pausado');
      return;
    }
    if (lower == 'siguiente' || lower == 'saltar' || lower == 'pasa' || lower == 'adelante') {
      _playNextSong();
      _showSnackBar('Siguiente canciÃ³n');
      return;
    }
    if (lower == 'anterior' || lower == 'atras' || lower == 'atrÃ¡s' ||
        lower == 'regresa' || lower == 'previo' || lower == 'retrocede') {
      _playPreviousSong();
      _showSnackBar('CanciÃ³n anterior');
      return;
    }

    // â”€â”€ Volumen â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
    if (lower.contains('volumen')) {
      _processVolumeCommand(lower, text);
      return;
    }

    // â”€â”€ Fallback: bÃºsqueda textual amplia â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
    setState(() {
      _filteredSongs = _allSongs
          .where((s) => s.path.toLowerCase().contains(lower))
          .toList();
    });
  }

  String? _extractArtistName(String lower, String original) {
    const prefixes = ['reproduce a ', 'pon a '];
    for (final prefix in prefixes) {
      if (lower.startsWith(prefix)) {
        final name = original.substring(prefix.length).trim();
        if (name.isNotEmpty) return name;
      }
    }
    return null;
  }

  String? _extractSongQuery(String lower, String original) {
    const prefixes = ['reproduce ', 'pon ', 'coloca ', 'quiero escuchar '];
    for (final prefix in prefixes) {
      if (lower.startsWith(prefix)) {
        final query = original.substring(prefix.length).trim();
        if (query.isNotEmpty) return query;
      }
    }
    return null;
  }

  bool _processVolumeCommand(String lower, String original) {
    if (!lower.contains('volumen')) return false;
    final regExp = RegExp(r'(\d{1,3})');
    final match = regExp.firstMatch(original);
    if (match != null) {
      final value = int.parse(match.group(1)!).clamp(0, 100);
      final volume = value / 100.0;
      _player.setVolume(volume);
      _showSnackBar('Volumen: $value%');
    } else {
      if (lower.contains('sube') || lower.contains('aumenta') || lower.contains('mas') || lower.contains('mÃ¡s')) {
        final current = _player.volume;
        _player.setVolume((current + 0.1).clamp(0.0, 1.0));
        _showSnackBar('Volumen: ${(_player.volume * 100).toInt()}%');
      } else if (lower.contains('baja') || lower.contains('reduce') || lower.contains('menos')) {
        final current = _player.volume;
        _player.setVolume((current - 0.1).clamp(0.0, 1.0));
        _showSnackBar('Volumen: ${(_player.volume * 100).toInt()}%');
      } else {
        _showSnackBar('DecÃ­ "volumen al 50" por ejemplo');
      }
    }
    return true;
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _loadGenrePlaylists() {
    _reloadGenrePlaylistsFromMetadata();
  }

  Future<void> _addToGenrePlaylist(String songPath, String genre) async {
    _addToGenrePlaylistSync(songPath, genre);
  }

  Future<void> _saveGenrePlaylists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = <String, List<String>>{};
      for (final entry in _genrePlaylists.entries) {
        data[entry.key] = entry.value;
      }
      await prefs.setString(
        'genre_playlists',
        data.entries
            .map((e) => '${e.key}||${e.value.join(",")}')
            .join(";;"),
      );
    } catch (_) {}
  }

  Future<void> _loadSavedGenrePlaylists() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('genre_playlists');
      if (raw == null || raw.isEmpty) return;
      for (final entry in raw.split(";;")) {
        final parts = entry.split("||");
        if (parts.length == 2) {
          final genre = parts[0];
          final songs = parts[1].split(",").where((s) => s.isNotEmpty).toList();
          if (songs.isNotEmpty) {
            _genrePlaylists[genre] = songs;
          }
        }
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      _notificationService.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playerPositionSubscription?.cancel();
    _playerStateSubscription?.cancel();
    _wsSubscription?.cancel();
    _wsService.disconnect();
    if (_animationServiceListener != null) {
      _animationService.removeListener(_animationServiceListener!);
    }
    _searchController.dispose();
    _speech.cancel();
    _initialListenTimer?.cancel();
    _notificationService.cancel();
    _player.dispose();
    _audioRecorder.dispose();
    _connectionTimer?.cancel();
    _animationService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("Reproductor Inteligente"),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () =>
                setState(() => _isSearchVisible = !_isSearchVisible),
          ),
          IconButton(
            icon: Icon(Icons.settings, color: CustomColors.secondary),
            onPressed: () => _showSettingsSheet(),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              if (_isSearchVisible && _currentTab == 0)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: "Buscar canciÃ³n o usa el micrÃ³fono...",
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _isListening ? Icons.mic : Icons.mic_none,
                          color: _isListening
                              ? Colors.red
                              : CustomColors.secondary,
                        ),
                        onPressed: _isListening
                            ? _stopVoiceSearch
                            : _startVoiceSearch,
                      ),
                    ),
                    onChanged: (v) => setState(() {
                      _filteredSongs = _allSongs
                          .where(
                            (s) =>
                                s.path.toLowerCase().contains(v.toLowerCase()),
                          )
                          .toList();
                    }),
                  ),
                ),
              if (_folders.isNotEmpty && _currentTab == 0)
                SizedBox(
                  height: 50,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: ActionChip(
                          label: const Text("Todas"),
                          backgroundColor: _selectedFolder == null
                              ? CustomColors.primary
                              : CustomColors.primary.withValues(alpha: 0.2),
                          onPressed: () async {
                            setState(() => _selectedFolder = null);
                            await _scanAllFolders();
                          },
                        ),
                      ),
                      ..._folders.map(
                        (folder) => Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ActionChip(
                            label: Text(
                              folder.split(Platform.pathSeparator).last,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                            backgroundColor: _selectedFolder == folder
                                ? CustomColors.primary
                                : CustomColors.primary.withValues(alpha: 0.2),
                            onPressed: () => _scanFolder(folder),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: _currentTab == 0
                    ? ListView.builder(
                        padding: const EdgeInsets.only(bottom: 150),
                        itemCount: _filteredSongs.length,
                        itemBuilder: (ctx, i) =>
                            _buildSongTile(_filteredSongs[i]),
                      )
                    : _currentTab == 1
                    ? _buildAlbumsView()
                    : _currentTab == 2
                    ? _buildArtistsView()
                    : _buildGenresView(),
              ),
            ],
          ),
          _buildPlayerPanel(),
        ],
      ),
      bottomNavigationBar: BottomAppBar(
        color: const Color(0xFF141414),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _navItem(Icons.library_music, 'Canciones', 0),
            _navItem(Icons.album, 'Ãlbumes', 1),
            _navItem(Icons.person, 'Artistas', 2),
            _navItem(Icons.category, 'GÃ©neros', 3),
          ],
        ),
      ),
    );
  }

  void _showSettingsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Text(
                    'ConfiguraciÃ³n',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    leading: const Icon(Icons.equalizer, color: Colors.white70),
                    title: const Text('Ecualizador'),
                    subtitle: !Platform.isAndroid
                        ? const Text('Disponible en Android',
                            style: TextStyle(color: Colors.white38, fontSize: 12))
                        : null,
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: Colors.white38,
                    ),
                    onTap: !Platform.isAndroid
                        ? null
                        : () async {
                            Navigator.pop(ctx);
                            final sessionId = await _getAudioSessionId();
                            final eq = _equalizer;
                            if (!context.mounted || eq == null) return;
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => EqualizerScreen(
                                  player: _player,
                                  equalizer: eq,
                                  audioSessionId: sessionId,
                                ),
                              ),
                            );
                          },
                  ),
                  const Divider(color: Colors.white12),
                  ListTile(
                    leading: const Icon(Icons.folder_open, color: Colors.white70),
                    title: const Text('AÃ±adir carpeta'),
                    trailing: const Icon(
                      Icons.add_circle_outline,
                      color: Colors.white38,
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        String? path = await FilePicker.getDirectoryPath();
                        if (path != null && !_folders.contains(path)) {
                          if (!mounted) return;
                          setState(() => _folders.add(path));
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setStringList(
                            'saved_folders',
                            _folders,
                          );
                          await _scanAllFolders();
                        }
                      } catch (_) {}
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.search, color: Colors.white70),
                    title: const Text('Escanear dispositivo'),
                    subtitle: const Text(
                      'Busca carpetas con mÃºsica automÃ¡ticamente',
                      style: TextStyle(fontSize: 11, color: Colors.white38),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _autoScanDirectories();
                    },
                  ),
                  if (_folders.isNotEmpty) ...[
                    const Divider(color: Colors.white12),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Carpetas guardadas',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white54,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    ..._folders.map((f) {
                      return ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.folder,
                          size: 20,
                          color: Colors.white54,
                        ),
                        title: Text(
                          f.split(Platform.pathSeparator).last,
                          style: const TextStyle(fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                        trailing: IconButton(
                          icon: const Icon(
                            Icons.delete_forever,
                            color: Colors.red,
                            size: 20,
                          ),
                          onPressed: () {
                            Navigator.pop(ctx);
                            _removeFolder(f);
                          },
                        ),
                      );
                    }),
                  ],
                  const Divider(color: Colors.white12),
                  ListTile(
                    leading: Icon(
                      _isConnected
                          ? Icons.check_circle
                          : Icons.cancel,
                      size: 20,
                      color: _isConnected
                          ? Colors.green
                          : Colors.red,
                    ),
                    title: Text(
                      _isConnected
                          ? 'Servidor conectado'
                          : 'Servidor desconectado',
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      ServerConfigService.isOffline
                          ? 'Modo offline activo'
                          : ServerConfigService.httpIp,
                      style: const TextStyle(fontSize: 11, color: Colors.white38),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right,
                      color: Colors.white38,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ServerConfigScreen(
                            onChanged: () => _checkConnection(),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPlayerPanel() {
    return DraggableScrollableSheet(
      controller: _sheetController,
      initialChildSize: _minSheetSize,
      minChildSize: _minSheetSize,
      maxChildSize: _maxSheetSize,
      snap: true,
      snapSizes: const [0.15, 1.0],
      builder: (ctx, scrollController) => LayoutBuilder(
        builder: (context, constraints) {
          final currentSize =
              constraints.maxHeight / MediaQuery.of(context).size.height;
          final isExpanded = currentSize > 0.5;

          return Container(
            decoration: BoxDecoration(
              color: const Color(0xFF141414),
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(isExpanded ? 0 : 26),
              ),
              boxShadow: [
                BoxShadow(color: Colors.black.withAlpha(200), blurRadius: 20),
              ],
            ),
            child: isExpanded
                ? _buildExpandedUI(scrollController)
                : _buildMiniPlayerUI(scrollController),
          );
        },
      ),
    );
  }

  Widget _buildMiniPlayerUI(ScrollController scrollController) {
    return SingleChildScrollView(
      controller: scrollController,
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          ListTile(
            onTap: () {
              _sheetController.animateTo(
                1.0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOut,
              );
            },
            leading: _buildMiniArt(),
            title: Text(
              _currentTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: Text(
              _miniSubtitle(),
              style: const TextStyle(fontSize: 12, color: Colors.white54),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StreamBuilder<PlayerState>(
                  stream: _player.playerStateStream,
                  builder: (context, snapshot) {
                    final isPlaying = snapshot.data?.playing ?? false;
                    return IconButton(
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                        color: CustomColors.playAction,
                        size: 32,
                      ),
                      onPressed: () =>
                          isPlaying ? _player.pause() : _player.play(),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next, color: Colors.white),
                  onPressed: _isShuffle ? _playWeightedRandom : _playNextSong,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedUI(ScrollController scrollController) {
    final Size screenSize = MediaQuery.of(context).size;

    return Stack(
      children: [
        SingleChildScrollView(
          controller: scrollController,
          child: SizedBox(
            height: screenSize.height,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24.0,
                  vertical: 8.0,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(
                        Icons.keyboard_arrow_down,
                        size: 36,
                        color: Colors.white70,
                      ),
                      onPressed: () {
                        _sheetController.animateTo(
                          0.15,
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOut,
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildExpandedArt(screenSize),
                    const SizedBox(height: 25),
                    Text(
                      _currentTitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _currentArtist() ?? '',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Colors.white54,
                      ),
                    ),
                    const SizedBox(height: 20),
                      FittedBox(
                        child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.shuffle, size: 28),
                            color: _isShuffle
                                ? CustomColors.secondary
                                : Colors.white38,
                            onPressed: () =>
                                setState(() => _isShuffle = !_isShuffle),
                          ),
                          IconButton(
                            icon: const Icon(Icons.swap_horiz, size: 26),
                            color: _isSmartShuffle
                                ? CustomColors.secondary
                                : Colors.white38,
                            tooltip: 'Smart Shuffle',
                            onPressed: () {
                              setState(() =>
                                  _isSmartShuffle = !_isSmartShuffle);
                              SharedPreferences.getInstance().then(
                                (p) => p.setBool('smart_shuffle', _isSmartShuffle),
                              );
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.skip_previous, size: 44),
                          onPressed: _playPreviousSong,
                        ),
                        StreamBuilder<PlayerState>(
                          stream: _player.playerStateStream,
                          builder: (context, snapshot) {
                            final isPlaying = snapshot.data?.playing ?? false;
                            return IconButton(
                              icon: Icon(
                                isPlaying
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_filled,
                                size: 68,
                                color: CustomColors.playAction,
                              ),
                              onPressed: () =>
                                  isPlaying ? _player.pause() : _player.play(),
                            );
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.skip_next, size: 44),
                          onPressed: _isShuffle
                              ? _playWeightedRandom
                              : _playNextSong,
                        ),
                        IconButton(
                          icon: Icon(
                            _currentSongIndex >= 0 &&
                                    _favorites.contains(
                                      _allSongs[_currentSongIndex].path,
                                    )
                                ? Icons.favorite
                                : Icons.favorite_border,
                            size: 28,
                            color:
                                _currentSongIndex >= 0 &&
                                    _favorites.contains(
                                      _allSongs[_currentSongIndex].path,
                                    )
                                ? Colors.red
                                : Colors.white38,
                          ),
                          onPressed: () {
                            if (_currentSongIndex >= 0 &&
                                _currentSongIndex < _allSongs.length) {
                              _toggleFavorite(
                                _allSongs[_currentSongIndex].path,
                              );
                            }
                          },
                        ),
                      ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          icon: Icon(Icons.auto_awesome, size: 18,
                            color: _isAutoEq ? CustomColors.secondary : Colors.white38),
                          label: Text(
                            _isAutoEq ? 'EQ automÃ¡tico' : 'Auto EQ',
                            style: TextStyle(fontSize: 12,
                              color: _isAutoEq ? CustomColors.secondary : Colors.white38),
                          ),
                          onPressed: () {
                            setState(() => _isAutoEq = !_isAutoEq);
                            SharedPreferences.getInstance().then(
                              (p) => p.setBool('auto_eq', _isAutoEq),
                            );
                          },
                        ),
                        const SizedBox(width: 16),
                        TextButton.icon(
                          icon: const Icon(Icons.category, size: 18, color: Colors.white38),
                          label: const Text('Similares', style: TextStyle(fontSize: 12, color: Colors.white38)),
                          onPressed: _filterSimilarSongs,
                        ),
                      ],
                    ),
                    ),
                    const SizedBox(height: 10),
                    StreamBuilder<Duration>(
                      stream: _player.positionStream,
                      builder: (context, snapshot) {
                        final position = snapshot.data ?? Duration.zero;
                        final duration = _player.duration ?? Duration.zero;
                        return Column(
                          children: [
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 4,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6,
                                ),
                                activeTrackColor: CustomColors.playAction,
                                inactiveTrackColor: Colors.white10,
                                thumbColor: Colors.white,
                              ),
                              child: Slider(
                                value: position.inMilliseconds.toDouble().clamp(
                                  0,
                                  duration.inMilliseconds.toDouble(),
                                ),
                                max: duration.inMilliseconds.toDouble() > 0
                                    ? duration.inMilliseconds.toDouble()
                                    : 1.0,
                                onChanged: (v) => _player.seek(
                                  Duration(milliseconds: v.toInt()),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    "${position.inMinutes}:${(position.inSeconds % 60).toString().padLeft(2, '0')}",
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white54,
                                    ),
                                  ),
                                  Text(
                                    "${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}",
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white54,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 25),
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white10, width: 1),
                        ),
                        child: SingleChildScrollView(
                          child:
                              _animationService
                                  .currentSubtitleOriginal
                                  .isNotEmpty
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      _animationService.currentSubtitleOriginal,
                                      textAlign: TextAlign.center,
                                      softWrap: true,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.bold,
                                        shadows: [
                                          Shadow(
                                            blurRadius: 10,
                                            color: Colors.black,
                                            offset: Offset(2, 2),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    if (_animationService
                                        .currentSubtitleTranslation
                                        .isNotEmpty)
                                      Text(
                                        _animationService
                                            .currentSubtitleTranslation,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white.withValues(
                                            alpha: 0.9,
                                          ),
                                          fontSize: 18,
                                          fontStyle: FontStyle.italic,
                                          fontWeight: FontWeight.w500,
                                          shadows: const [
                                            Shadow(
                                              blurRadius: 10,
                                              color: Colors.black,
                                              offset: Offset(2, 2),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                )
                              : _lyrics.isEmpty
                              ? Center(
                                  child: Text(
                                    _isSubtitleLoading
                                        ? (_isConnected
                                              ? "Procesando subtÃ­tulos en servidor..."
                                              : "Conectando con servidor...")
                                        : "Esperando subtÃ­tulos...",
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  physics: const NeverScrollableScrollPhysics(),
                                  shrinkWrap: true,
                                  itemCount: _lyrics.length,
                                  itemBuilder: (ctx, i) {
                                    final isCurrent = i == _currentLyricIndex;
                                    if (!isCurrent) {
                                      return const SizedBox.shrink();
                                    }
                                    return Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Text(
                                          _lyrics[i]['text'],
                                          textAlign: TextAlign.center,
                                          softWrap: true,
                                          style: const TextStyle(
                                            fontSize: 22,
                                            color: CustomColors.secondary,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        if (_showTranslation &&
                                            _lyrics[i]['translation'] != null)
                                          Text(
                                            _lyrics[i]['translation'],
                                            textAlign: TextAlign.center,
                                            softWrap: true,
                                            style: const TextStyle(
                                              fontSize: 20,
                                              color: Colors.white70,
                                              fontStyle: FontStyle.italic,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                      ],
                                    );
                                  },
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_isEmotionMenuVisible)
          Positioned(bottom: 120, left: 20, child: _buildEmotionMenu()),
      ],
    );
  }

  ListTile _buildSongTile(FileSystemEntity song) {
    final path = song.path;
    final tags = _songTags[path];
    final title = Id3Helper.formatTitle(path, tags);
    final artist = tags?['artist'] ?? '';
    final artPath = _albumArtCache[path];
    return ListTile(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 45,
          height: 45,
          child: artPath != null && artPath.isNotEmpty
              ? Image.file(
                  File(artPath),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => _defaultArtIcon(),
                )
              : _defaultArtIcon(),
        ),
      ),
      title: Text(
        title,
        style: const TextStyle(fontSize: 14),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: artist.isNotEmpty
          ? Text(
              artist,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            )
          : null,
      trailing: IconButton(
        icon: Icon(
          _favorites.contains(path) ? Icons.favorite : Icons.favorite_border,
          color: Colors.red,
        ),
        onPressed: () => _toggleFavorite(path),
      ),
      onTap: () => _playSong(song),
    );
  }

  String _miniSubtitle() {
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) {
      return _isShuffle ? "Modo Inteligente" : "Modo Normal";
    }
    final tags = _songTags[_allSongs[_currentSongIndex].path];
    final artist = tags?['artist'] ?? '';
    if (artist.isNotEmpty) return artist;
    return _isShuffle ? "Modo Inteligente" : "Modo Normal";
  }

  String? _currentArtist() {
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) {
      return null;
    }
    return _songTags[_allSongs[_currentSongIndex].path]?['artist'];
  }

  String? _currentAlbumArt() {
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) {
      return null;
    }
    return _albumArtCache[_allSongs[_currentSongIndex].path];
  }

  Widget _buildMiniArt() {
    final artPath = _currentAlbumArt();
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 45,
        height: 45,
        child: artPath != null && artPath.isNotEmpty
            ? Image.file(
                File(artPath),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _defaultArtIcon(),
              )
            : _defaultArtIcon(),
      ),
    );
  }

  Widget _buildExpandedArt(Size screenSize) {
    final artPath = _currentAlbumArt();
    return Container(
      width: screenSize.width * 0.75,
      height: screenSize.width * 0.75,
      decoration: BoxDecoration(
        color: Colors.grey[900],
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 25,
            offset: Offset(0, 10),
          ),
        ],
        image: (artPath != null && artPath.isNotEmpty)
            ? DecorationImage(
                image: FileImage(File(artPath)),
                fit: BoxFit.cover,
              )
            : null,
      ),
      child: (artPath == null || artPath.isEmpty)
          ? Center(
              child: Icon(
                Icons.music_video,
                size: screenSize.width * 0.35,
                color: CustomColors.primary.withValues(alpha: 0.6),
              ),
            )
          : null,
    );
  }

  Widget _defaultArtIcon() {
    return Container(
      color: CustomColors.primary.withValues(alpha: 0.3),
      child: const Icon(
        Icons.music_note,
        color: CustomColors.primary,
        size: 28,
      ),
    );
  }

  Widget _navItem(IconData icon, String label, int tab) {
    final selected = _currentTab == tab;
    return IconButton(
      icon: Icon(icon, color: selected ? CustomColors.primary : Colors.white38),
      onPressed: () => setState(() => _currentTab = tab),
      tooltip: label,
    );
  }

  Widget _buildAlbumsView() {
    if (_albums.isEmpty) {
      return const Center(
        child: Text('Sin Ã¡lbumes', style: TextStyle(color: Colors.white38)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 150),
      itemCount: _albums.length,
      itemBuilder: (ctx, i) {
        final album = _albums.keys.elementAt(i);
        final songs = _albums[album]!;
        final firstArtPath = _albumArtCache[songs.first];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 52,
              height: 52,
              child: firstArtPath != null && firstArtPath.isNotEmpty
                  ? Image.file(
                      File(firstArtPath),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _defaultArtIcon(),
                    )
                  : _defaultArtIcon(),
            ),
          ),
          title: Text(
            album,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${songs.length} canciones',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          onTap: () {
            _allSongs = songs.map((p) => File(p) as FileSystemEntity).toList();
            _filteredSongs = List.from(_allSongs);
            setState(() => _currentTab = 0);
          },
        );
      },
    );
  }

  Widget _buildArtistsView() {
    if (_artists.isEmpty) {
      return const Center(
        child: Text('Sin artistas', style: TextStyle(color: Colors.white38)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 150),
      itemCount: _artists.length,
      itemBuilder: (ctx, i) {
        final artist = _artists.keys.elementAt(i);
        final songs = _artists[artist]!;
        final firstArtPath = _albumArtCache[songs.first];
        return ListTile(
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: CustomColors.primary.withValues(alpha: 0.3),
            child: firstArtPath != null && firstArtPath.isNotEmpty
                ? ClipOval(
                    child: Image.file(
                      File(firstArtPath),
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.person, color: Colors.white),
                    ),
                  )
                : const Icon(Icons.person, color: Colors.white, size: 28),
          ),
          title: Text(
            artist,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${songs.length} canciones',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          onTap: () {
            _allSongs = songs.map((p) => File(p) as FileSystemEntity).toList();
            _filteredSongs = List.from(_allSongs);
            setState(() => _currentTab = 0);
          },
        );
      },
    );
  }

  Widget _buildGenresView() {
    if (_genrePlaylists.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.category, size: 64, color: Colors.white24),
            SizedBox(height: 16),
            Text(
              'Sin playlists de gÃ©nero',
              style: TextStyle(color: Colors.white38),
            ),
            SizedBox(height: 8),
            Text(
              'Reproduce canciones para generar playlists automÃ¡ticas',
              style: TextStyle(fontSize: 12, color: Colors.white24),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 150),
      itemCount: _genrePlaylists.length,
      itemBuilder: (ctx, i) {
        final genre = _genrePlaylists.keys.elementAt(i);
        final songs = _genrePlaylists[genre]!;
        final firstArtPath = _albumArtCache[songs.first];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 52,
              height: 52,
              child: firstArtPath != null && firstArtPath.isNotEmpty
                  ? Image.file(
                      File(firstArtPath),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _defaultArtIcon(),
                    )
                  : _defaultArtIcon(),
            ),
          ),
          title: Text(
            genre,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${songs.length} canciones',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
          onTap: () {
            _allSongs = songs.map((p) => File(p) as FileSystemEntity).toList();
            _filteredSongs = List.from(_allSongs);
            setState(() => _currentTab = 0);
          },
        );
      },
    );
  }

  Widget _buildEmotionMenu() {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      constraints: const BoxConstraints(maxHeight: 200),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.58),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildEmotionButton("ðŸŽµ", null),
          _buildEmotionButton("ðŸ˜Š", "Alegre/Positivo"),
          _buildEmotionButton("ðŸ˜Œ", "Neutro/Relajado"),
          _buildEmotionButton("ðŸ˜¢", "Triste/Negativo"),
        ],
      ),
    );
  }

  Widget _buildEmotionButton(String emoji, String? emotion) {
    return InkWell(
      onTap: () => _filterByEmotion(emotion),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        child: Text(emoji, style: const TextStyle(fontSize: 28)),
      ),
    );
  }
}

