import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'services/storage_service.dart';
import 'services/api_service.dart';
import 'services/animation_sync_service.dart';
import 'services/websocket_service.dart';
import 'services/server_config_service.dart';
import 'services/update_service.dart';
import 'services/youtube_service.dart';
import 'screens/server_config_screen.dart';
import 'models/song_metadata.dart';
import 'services/notification_service.dart';
import 'utils/id3_helper.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:media_kit/media_kit.dart' show MediaKit;
import 'screens/equalizer_screen.dart';
import 'screens/video_player_screen.dart';

const Set<String> _videoExtensions = {
  '.mp4',
  '.mkv',
  '.webm',
  '.avi',
  '.mov',
  '.m4v',
  '.flv',
  '.wmv',
  '.ts',
  '.mts',
  '.3gp',
  '.ogv',
};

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

/// Emisoras de respaldo integradas: permiten escuchar streaming aunque el
/// servidor IA no esté disponible. Son enlaces directos (mp3).
const List<Map<String, String>> _builtinRadioStations = [
  {
    'name': 'Radio Paradise (Main Mix)',
    'url': 'https://stream.radioparadise.com/mp3-192',
    'genre': 'Eclectic',
  },
  {
    'name': 'Radio Paradise (Rock Mix)',
    'url': 'https://stream.radioparadise.com/rock-128',
    'genre': 'Rock',
  },
  {
    'name': 'SomaFM Groove Salad',
    'url': 'https://ice1.somafm.com/groovesalad-128-mp3',
    'genre': 'Chillout',
  },
  {
    'name': 'SomaFM Lush',
    'url': 'https://ice1.somafm.com/lush-128-mp3',
    'genre': 'Vocal Chill',
  },
  {
    'name': 'SomaFM Beat Blender',
    'url': 'https://ice1.somafm.com/beatblender-128-mp3',
    'genre': 'Deep House',
  },
  {
    'name': 'SomaFM Drone Zone',
    'url': 'https://ice1.somafm.com/dronezone-128-mp3',
    'genre': 'Ambient',
  },
  {
    'name': 'SomaFM Secret Agent',
    'url': 'https://ice1.somafm.com/secretagent-128-mp3',
    'genre': 'Lounge',
  },
];

class CustomColors {
  static const background = Color(0xFF0D0D0D);
  static const primary = Color(0xFF1565C0);
  static const secondary = Color(0xFF03FD0F);
  static const playAction = Color(0xFFD401FA);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Necesario para vídeo (media_kit) y para audio local en Windows (libmpv).
  MediaKit.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux) {
    // Windows usa el backend libmpv de media_kit: evita el bloqueo de
    // just_audio_windows al cargar archivos locales/rutas con espacios.
    JustAudioMediaKit.ensureInitialized(
      linux: Platform.isLinux,
      windows: Platform.isWindows,
      android: false,
      iOS: false,
      macOS: false,
    );
  }
  FlutterError.onError = (details) {
    debugPrint('🔥 FLUTTER ERROR: ${details.exception}\n${details.stack}');
  };
  await StorageService.init();
  await ServerConfigService.init();
  runApp(const MyMusicPlayer());
}

class MyMusicPlayer extends StatelessWidget {
  const MyMusicPlayer({super.key});

  /// Tema oscuro unificado para que toda la app se vea coherente.
  ThemeData _buildTheme() {
    final scheme = ColorScheme.fromSeed(
      seedColor: CustomColors.primary,
      brightness: Brightness.dark,
      surface: const Color(0xFF141414),
    );
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: CustomColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF101010),
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Color(0xFF232323),
        contentTextStyle: TextStyle(color: Colors.white),
      ),
      dividerTheme: const DividerThemeData(color: Colors.white12, space: 1),
      listTileTheme: const ListTileThemeData(
        iconColor: Colors.white70,
        textColor: Colors.white,
      ),
      bottomAppBarTheme: const BottomAppBarThemeData(
        color: Color(0xFF141414),
        elevation: 8,
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: CustomColors.playAction,
        inactiveTrackColor: Colors.white10,
        thumbColor: Colors.white,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Reproductor Inteligente',
      theme: _buildTheme(),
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
    handleAudioSessionActivation: !Platform.isWindows,
    audioPipeline: _equalizer != null
        ? AudioPipeline(androidAudioEffects: [_equalizer as AndroidAudioEffect])
        : AudioPipeline(),
  );
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AnimationSyncService _animationService = AnimationSyncService();

  List<String> _folders = [];
  List<FileSystemEntity> _allSongs = [];
  List<FileSystemEntity> _filteredSongs = [];
  List<FileSystemEntity> _allVideos = [];
  final Set<String> _favorites = {};
  String? _selectedFolder;
  String _currentTitle = "Nada sonando";
  List<Map<String, dynamic>> _lyrics = [];
  int _currentLyricIndex = -1;
  bool _isShuffle = false;
  bool _isSearchVisible = false;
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

  // Reproducción por streaming (URL directa / radio online).
  bool _isStream = false;
  String? _streamUrl;
  String? _streamTitle;
  final List<Map<String, String>> _radioStations = [];

  // Repetición (0 = off, 1 = toda la lista, 2 = una canción).
  int _repeatMode = 0;
  double _volume = 1.0;
  double _speed = 1.0;
  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;

  // Orden de la biblioteca: title | artist | album.
  String _sortMode = 'title';

  // Token para descartar resultados de reproducciones ya reemplazadas.
  int _playToken = 0;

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
        if (_isStream) {
          // Un stream en vivo no debe saltar a la biblioteca local.
          _player.pause();
        } else if (_repeatMode == 2) {
          _player.seek(Duration.zero);
          _player.play();
        } else if (_repeatMode == 1 || _currentSongIndex < _allSongs.length - 1) {
          _playNextSong();
        } else {
          _player.pause();
          _player.seek(Duration.zero);
        }
      }
      _updateNotification();
    });
    _initVoice();
    _loadGenrePlaylists();
    _loadPlayCount();
    _loadSmartShufflePref();
    _loadRadioStations();
    _loadPlaybackPrefs();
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
        _showSnackBar('🔊 Triple clic detectado, activando voz...');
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
      await _restoreLastSong();
    } else {
      await _loadSavedGenrePlaylists();
    }
    // Comprobar actualización por internet (no bloquea si no está configurado)
    unawaited(_checkForAppUpdate());
  }

  Future<void> _checkForAppUpdate({bool manual = false}) async {
    final info = await UpdateService.checkForUpdate(includeSkipped: manual);
    if (!mounted || info == null) {
      if (manual && mounted) _showSnackBar('No hay actualizaciones disponibles.');
      return;
    }
    showDialog(
      context: context,
      barrierDismissible: !info.mandatory,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Actualización disponible'),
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

  Future<void> _addFolder() async {
    try {
      String? path = await FilePicker.getDirectoryPath();
      if (path != null && !_folders.contains(path)) {
        if (!mounted) return;
        setState(() => _folders.add(path));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList('saved_folders', _folders);
        await _scanAllFolders();
      }
    } catch (_) {}
  }

  /// Recorre una carpeta (y sus subcarpetas) recogiendo archivos con las
  /// extensiones pedidas. Es lo que permite encontrar discos completos:
  /// descargas sueltas y álbumes organizados en subcarpetas.
  Future<List<FileSystemEntity>> _collectFiles(
    String folder,
    Set<String> extensions, {
    int depth = 0,
  }) async {
    final result = <FileSystemEntity>[];
    if (depth > 4) return result;
    // Límite defensivo: una carpeta enorme (Descargas, unidades externas) no
    // debe congelar la interfaz.
    const maxFiles = 20000;
    try {
      final dir = Directory(folder);
      if (!await dir.exists()) return result;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final lower = entity.path.toLowerCase();
          final dot = lower.lastIndexOf('.');
          if (dot > 0 && extensions.contains(lower.substring(dot))) {
            result.add(entity);
          }
        } else if (entity is Directory) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (name.startsWith('.') ||
              const {'node_modules', 'venv', '.git', 'AppData', 'Windows'}
                  .contains(name)) {
            continue;
          }
          result.addAll(
            await _collectFiles(entity.path, extensions, depth: depth + 1),
          );
        }
        if (result.length >= maxFiles) return result;
      }
    } catch (e) {
      debugPrint("Error al escanear carpeta $folder: $e");
    }
    return result;
  }

  Future<void> _scanAllFolders() async {
    final songLists = await Future.wait(
      _folders.map((folder) => _collectFiles(folder, _audioExtensions)),
    );
    final videoLists = await Future.wait(
      _folders.map((folder) => _collectFiles(folder, _videoExtensions)),
    );
    final allSongs = songLists.expand((list) => list).toList();
    final allVideos = videoLists.expand((list) => list).toList();
    if (!mounted) return;
    setState(() {
      _allSongs = allSongs;
      _filteredSongs = List.from(_allSongs);
      _allVideos = allVideos;
    });
    _extractAllMetadata();
  }

  Future<void> _autoScanDirectories() async {
    try {
      _showSnackBar('🔍 Escaneando dispositivo...');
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
      _showSnackBar('✅ Escaneo completo: ${_folders.length} carpetas');
    } catch (e) {
      debugPrint('Auto-scan error: $e');
      if (!mounted) return;
      _showSnackBar('❌ Error al escanear: $e');
    }
  }

  Future<void> _scanFolder(String path) async {
    try {
      final dir = Directory(path);
      if (await dir.exists()) {
        final songs = await _collectFiles(path, _audioExtensions);
        final videos = await _collectFiles(path, _videoExtensions);
        if (!mounted) return;
        setState(() {
          _selectedFolder = path;
          _allSongs = songs;
          _filteredSongs = List.from(_allSongs);
          _allVideos = videos;
        });
        _extractAllMetadata();
      }
    } catch (e) {
      debugPrint("Error al escanear: $e");
    }
  }

  void _playWeightedRandom() {
    if (_allSongs.isEmpty) return;
    var pool = _isSmartShuffle ? _buildSmartShufflePool() : _allSongs;
    if (_currentSongIndex >= 0 &&
        _currentSongIndex < _allSongs.length &&
        pool.length > 1) {
      final currentPath = _allSongs[_currentSongIndex].path;
      final filtered = pool.where((s) => s.path != currentPath).toList();
      if (filtered.isNotEmpty) pool = filtered;
    }
    final pick = pool[Random().nextInt(pool.length)];
    _playSong(pick);
  }

  Future<void> _playSong(FileSystemEntity file) async {
    final token = ++_playToken;
    try {
      final index = _allSongs.indexWhere((s) => s.path == file.path);
      if (!mounted) return;
      setState(() {
        _currentSongIndex = index;
        _currentTitle = Id3Helper.formatTitle(file.path, _songTags[file.path]);
        _currentLyricIndex = -1;
        _lyrics = [];
        _isSubtitleLoading = true;
        _isStream = false;
        _streamUrl = null;
        _streamTitle = null;
      });

      if (!await File(file.path).exists()) {
        if (!mounted) return;
        _showSnackBar('El archivo ya no existe: ${file.path.split(Platform.pathSeparator).last}');
        setState(() => _isSubtitleLoading = false);
        return;
      }
      if (token != _playToken) return;
      try {
        await _player.setFilePath(file.path);
      } catch (e1) {
        try {
          // Fallback: URI file explícito (más robusto en rutas con espacios/caracteres).
          await _player.setAudioSource(AudioSource.uri(Uri.file(file.path)));
        } catch (e2) {
          if (!mounted || token != _playToken) return;
          setState(() => _isSubtitleLoading = false);
          _showSnackBar('No se pudo reproducir el archivo local: $e2');
          debugPrint('Error reproduciendo local ($e1 / $e2): ${file.path}');
          return;
        }
      }
      if (token != _playToken) return;
      await _player.setVolume(_volume);
      await _player.setSpeed(_speed);
      try {
        await _player.play();
      } catch (e) {
        if (!mounted || token != _playToken) return;
        setState(() => _isSubtitleLoading = false);
        _showSnackBar('No se pudo iniciar la reproducción: $e');
        return;
      }
      if (token != _playToken) return;
      _savePlaybackPrefs();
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

      if (!mounted || token != _playToken) return;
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
          {'time': Duration.zero, 'text': 'Sin subtítulos disponibles'},
        ];
        _currentLyricIndex = 0;
        _isSubtitleLoading = false;
      });
    }
  }

  /// Siguiente emisora guardada (cuando se está en streaming).
  void _playNextRadio() {
    if (_radioStations.isEmpty) {
      _showSnackBar('Guarda emisoras para cambiar entre ellas.');
      return;
    }
    final i = _radioStations.indexWhere((s) => s['url'] == _streamUrl);
    final next = _radioStations[(i + 1) % _radioStations.length];
    _playStreamUrl(next['url'] ?? '', title: next['name']);
  }

  void _playPreviousRadio() {
    if (_radioStations.isEmpty) {
      _showSnackBar('Guarda emisoras para cambiar entre ellas.');
      return;
    }
    final i = _radioStations.indexWhere((s) => s['url'] == _streamUrl);
    final prev = i <= 0
        ? _radioStations.last
        : _radioStations[i - 1];
    _playStreamUrl(prev['url'] ?? '', title: prev['name']);
  }

  void _playNextSong() {
    if (_isStream) {
      _playNextRadio();
      return;
    }
    if (_allSongs.isEmpty) return;
    if (_currentSongIndex < 0) {
      _playWeightedRandom();
      return;
    }
    if (_isShuffle || _isSmartShuffle) {
      _playWeightedRandom();
    } else {
      if (_currentSongIndex < _allSongs.length - 1) {
        _playSong(_allSongs[_currentSongIndex + 1]);
      } else {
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
    if (_isStream) {
      _playPreviousRadio();
      return;
    }
    if (_allSongs.isEmpty) return;
    if (_currentSongIndex > 0) {
      _playSong(_allSongs[_currentSongIndex - 1]);
    } else {
      _playSong(_allSongs[_allSongs.length - 1]);
    }
  }

  Future<void> _updateNotification() async {
    if (_isStream) {
      await _notificationService.show(
        title: _streamTitle ?? 'En línea',
        artist: 'Streaming',
        isPlaying: _player.playing,
      );
      return;
    }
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
    // 1) Intentar extraer carátula embebida (Android / canal nativo)
    String artPath = await Id3Helper.getCachedArtPath(songPath);
    // 2) Fallback Windows/desktop: buscar imagen en la carpeta de la canción
    if (artPath.isEmpty) {
      try {
        final dir = File(songPath).parent;
        const names = ['cover.jpg', 'cover.png', 'folder.jpg', 'folder.png', 'front.jpg', 'front.png', 'AlbumArt.jpg', 'albumart.jpg'];
        for (final n in names) {
          final f = File('${dir.path}${Platform.pathSeparator}$n');
          if (await f.exists()) { artPath = f.path; break; }
        }
        // también aceptar cualquier jpg/png pequeño llamado *cover*/ *folder*
        if (artPath.isEmpty && await dir.exists()) {
          await for (final ent in dir.list(followLinks: false)) {
            if (ent is File) {
              final name = ent.path.split(Platform.pathSeparator).last.toLowerCase();
              if ((name.contains('cover') || name.contains('folder') || name.contains('front')) &&
                  (name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.png'))) {
                artPath = ent.path;
                break;
              }
            }
          }
        }
      } catch (_) {}
    }
    if (artPath.isNotEmpty) {
      if (mounted) {
        setState(() => _albumArtCache[songPath] = artPath);
      } else {
        _albumArtCache[songPath] = artPath;
      }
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

  // ───────────────────────── Preferencias de reproducción ─────────────────────────
  Future<void> _loadPlaybackPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _volume = prefs.getDouble('volume') ?? 1.0;
    _speed = prefs.getDouble('speed') ?? 1.0;
    _repeatMode = prefs.getInt('repeat_mode') ?? 0;
    _sortMode = prefs.getString('sort_mode') ?? 'title';
    try {
      await _player.setVolume(_volume);
      await _player.setSpeed(_speed);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _savePlaybackPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_isStream &&
          _currentSongIndex >= 0 &&
          _currentSongIndex < _allSongs.length) {
        await prefs.setString('last_song', _allSongs[_currentSongIndex].path);
        await prefs.setInt('last_position_ms', _player.position.inMilliseconds);
      }
      await prefs.setDouble('volume', _volume);
      await prefs.setDouble('speed', _speed);
      await prefs.setInt('repeat_mode', _repeatMode);
      await prefs.setString('sort_mode', _sortMode);
    } catch (_) {}
  }

  /// Restaura la última canción (pausada) y su posición al volver a abrir.
  Future<void> _restoreLastSong() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final path = prefs.getString('last_song');
      if (path == null || path.isEmpty) return;
      if (!await File(path).exists()) return;
      final idx = _allSongs.indexWhere((s) => s.path == path);
      if (idx < 0) return;
      final posMs = prefs.getInt('last_position_ms') ?? 0;
      await _player.setFilePath(path);
      if (posMs > 0) await _player.seek(Duration(milliseconds: posMs));
      if (!mounted) return;
      setState(() {
        _currentSongIndex = idx;
        _currentTitle = Id3Helper.formatTitle(path, _songTags[path]);
        _isStream = false;
        _streamUrl = null;
        _streamTitle = null;
      });
    } catch (e) {
      debugPrint('No se pudo restaurar la última canción: $e');
    }
  }

  // ───────────────────────── Radios / streaming ─────────────────────────
  Future<void> _loadRadioStations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('radio_stations');
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List;
      _radioStations
        ..clear()
        ..addAll(list.map((e) => Map<String, String>.from(e as Map)));
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _saveRadioStations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('radio_stations', jsonEncode(_radioStations));
    } catch (_) {}
  }

  void _addRadioStation(String name, String url) {
    if (url.trim().isEmpty) return;
    if (_radioStations.any((s) => s['url'] == url.trim())) {
      _showSnackBar('Esa emisora ya está guardada.');
      return;
    }
    setState(() {
      _radioStations.add({
        'name': name.trim().isEmpty ? _prettyUrl(url) : name.trim(),
        'url': url.trim(),
      });
    });
    _saveRadioStations();
    _showSnackBar('Emisora guardada.');
  }

  /// Emisoras sugeridas: combina el catálogo del servidor IA con las
  /// emisoras integradas para que el streaming funcione sin conexión.
  Future<void> _showRadioStations() async {
    final remote = await ApiService.getRadioStations();
    if (!mounted) return;
    final stations = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final s in [...?remote, ..._builtinRadioStations]) {
      final url = (s['url'] ?? '').toString();
      if (url.isEmpty || !seen.add(url)) continue;
      stations.add(Map<String, dynamic>.from(s));
    }
    final usingFallback = remote == null || remote.isEmpty;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Emisoras sugeridas',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Reproducir enlace manual',
                      icon: const Icon(Icons.add_link, color: Colors.white54),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showStreamDialog();
                      },
                    ),
                  ],
                ),
              ),
              if (usingFallback)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Radios integradas · el servidor IA no está conectado.',
                    style: TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: stations.length,
                  itemBuilder: (_, i) {
                    final s = stations[i];
                    final name = (s['name'] ?? 'Emisora').toString();
                    final url = (s['url'] ?? '').toString();
                    final genre = (s['genre'] ?? '').toString();
                    final saved = _radioStations.any((r) => r['url'] == url);
                    return ListTile(
                      leading: const Icon(Icons.radio,
                          color: CustomColors.secondary),
                      title: Text(name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: genre.isEmpty
                          ? null
                          : Text(genre,
                              style: const TextStyle(
                                  color: Colors.white38, fontSize: 12)),
                      trailing: IconButton(
                        icon: Icon(
                          saved ? Icons.bookmark : Icons.bookmark_add_outlined,
                          color: saved
                              ? CustomColors.secondary
                              : Colors.white38,
                        ),
                        tooltip: saved ? 'Ya guardada' : 'Guardar',
                        onPressed: saved
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _addRadioStation(name, url);
                              },
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _playStreamUrl(url, title: name);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Historial de reproducción guardado por el servidor IA.
  Future<void> _showHistorySheet() async {
    final deviceId = _deviceId;
    if (deviceId == null) {
      _showSnackBar('Dispositivo no registrado aún.');
      return;
    }
    final history = await ApiService.getHistory(deviceId);
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.6,
          ),
          child: history == null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off, size: 40, color: Colors.white38),
                      const SizedBox(height: 12),
                      const Text(
                        'No se pudo cargar el historial.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Conecta el servidor IA en Ajustes.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38, fontSize: 12),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Historial de reproducción',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (history.isNotEmpty)
                            IconButton(
                              tooltip: 'Borrar historial',
                              icon: const Icon(Icons.delete_sweep,
                                  color: Colors.white54),
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: ctx,
                                  builder: (d) => AlertDialog(
                                    backgroundColor: const Color(0xFF1A1A1A),
                                    title: const Text('¿Borrar historial?'),
                                    content: const Text(
                                      'Se eliminarán los registros guardados en el servidor.',
                                      style: TextStyle(color: Colors.white70),
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(d, false),
                                        child: const Text('Cancelar'),
                                      ),
                                      FilledButton(
                                        onPressed: () => Navigator.pop(d, true),
                                        child: const Text('Borrar'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm != true) return;
                                await ApiService.clearHistory(deviceId);
                                if (!ctx.mounted) return;
                                Navigator.pop(ctx);
                                _showSnackBar('Historial borrado.');
                              },
                            ),
                        ],
                      ),
                    ),
                    if (history.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Todavía no hay canciones reproducidas.',
                          style: TextStyle(color: Colors.white54),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: history.length,
                          itemBuilder: (_, i) {
                            final h = history[i];
                            final path = (h['song_path'] ?? '').toString();
                            final name = path
                                .split(Platform.pathSeparator)
                                .last;
                            final emotion = (h['emotion'] ?? '').toString();
                            final bpm = h['bpm'];
                            final playedAt =
                                (h['played_at'] ?? '').toString();
                            final when = playedAt.length >= 16
                                ? playedAt
                                    .substring(0, 16)
                                    .replaceFirst('T', ' ')
                                : playedAt;
                            return ListTile(
                              leading: const Icon(Icons.history,
                                  color: CustomColors.secondary),
                              title: Text(
                                name.isEmpty ? 'Canción' : name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  if (when.isNotEmpty) when,
                                  if (emotion.isNotEmpty) emotion,
                                  if (bpm != null) '$bpm BPM',
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white38, fontSize: 11),
                              ),
                              onTap: () {
                                final idx = _allSongs
                                    .indexWhere((s) => s.path == path);
                                if (idx < 0) {
                                  _showSnackBar(
                                      'Esa canción ya no está en tu biblioteca.');
                                  return;
                                }
                                Navigator.pop(ctx);
                                _playSong(_allSongs[idx]);
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  String _sortLabel() {
    const labels = {'title': 'título', 'artist': 'artista', 'album': 'álbum'};
    return labels[_sortMode] ?? 'título';
  }

  /// Selector de filtro por emoción (usa el clasificador del servidor IA).
  void _showEmotionSheet() {
    const emotions = <String?, String>{
      null: '🎵 Todas las canciones',
      'Alegre/Positivo': '😊 Alegre / Positivo',
      'Neutro/Relajado': '😌 Neutro / Relajado',
      'Triste/Negativo': '😢 Triste / Negativo',
    };
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Filtrar por emoción',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final entry in emotions.entries)
              ListTile(
                title: Text(entry.value),
                onTap: () {
                  Navigator.pop(ctx);
                  _filterByEmotion(entry.key);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  String _prettyUrl(String url) {
    try {
      final uri = Uri.parse(url);
      final last =
          uri.pathSegments.isNotEmpty ? uri.pathSegments.last : uri.host;
      final name = Uri.decodeComponent(last).replaceAll(
        RegExp(r'\.(mp3|aac|ogg|m4a|flac|m3u8?)$', caseSensitive: false),
        '',
      );
      return name.isEmpty ? url : name;
    } catch (_) {
      return url;
    }
  }

  /// Reproduce una URL directa de audio (mp3/aac/ogg) o una radio en línea.
  Future<void> _playStreamUrl(String rawUrl, {String? title}) async {
    final url = rawUrl.trim();
    final uri = Uri.tryParse(url);
    if (url.isEmpty ||
        uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https')) {
      _showSnackBar('Enlace inválido. Usa una URL http(s) de audio o radio.');
      return;
    }
    final token = ++_playToken;
    try {
      _wsSubscription?.cancel();
      _animationService.stopSync();
      final name = (title == null || title.trim().isEmpty)
          ? _prettyUrl(url)
          : title.trim();
      if (mounted) {
        setState(() {
          _isStream = true;
          _streamUrl = url;
          _streamTitle = name;
          _currentTitle = name;
          _currentSongIndex = -1;
          _lyrics = [];
          _currentLyricIndex = -1;
          _isSubtitleLoading = false;
        });
      }
      await _player.setUrl(url);
      if (token != _playToken) return;
      await _player.setVolume(_volume);
      await _player.play();
      _updateNotification();
      _showSnackBar('Reproduciendo en línea: $name');
    } catch (e) {
      debugPrint('Stream error: $e');
      if (!mounted) return;
      setState(() => _isStream = false);
      _showSnackBar(
        'No se pudo reproducir el enlace. Verifica que sea audio directo '
        '(mp3/aac/ogg) o una radio compatible.',
      );
    }
  }

  Future<void> _showStreamDialog() async {
    final urlCtrl = TextEditingController();
    final titleCtrl = TextEditingController();
    bool saveStation = false;
    bool testing = false;
    String testMsg = '';
    final play = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF1A1A1A),
          title: const Text('Reproducir enlace / radio'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pega una URL directa de audio (mp3, aac, ogg) o una radio en línea.',
                  style: TextStyle(fontSize: 12, color: Colors.white54),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'URL del audio',
                    hintText: 'https://.../stream.mp3',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Título (opcional)',
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Checkbox(
                      value: saveStation,
                      onChanged: (v) =>
                          setLocal(() => saveStation = v ?? false),
                    ),
                    const Expanded(
                      child: Text(
                        'Guardar en mis emisoras',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
                if (testMsg.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      testMsg,
                      style: TextStyle(
                        fontSize: 12,
                        color: testMsg.startsWith('El enlace')
                            ? Colors.greenAccent
                            : Colors.orangeAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      final url = urlCtrl.text.trim();
                      if (url.isEmpty) {
                        setLocal(() => testMsg = 'Escribe una URL primero.');
                        return;
                      }
                      setLocal(() {
                        testing = true;
                        testMsg = 'Comprobando enlace…';
                      });
                      final ok = await ApiService.checkStreamUrl(url);
                      if (!ctx.mounted) return;
                      setLocal(() {
                        testing = false;
                        testMsg = ok
                            ? 'El enlace responde ✓'
                            : 'No se pudo confirmar el enlace.';
                      });
                    },
              child: Text(testing ? 'Probando…' : 'Probar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Reproducir'),
            ),
          ],
        ),
      ),
    );
    final url = urlCtrl.text.trim();
    final title = titleCtrl.text.trim();
    urlCtrl.dispose();
    titleCtrl.dispose();
    if (play == true && url.isNotEmpty) {
      if (saveStation) _addRadioStation(title, url);
      await _playStreamUrl(url, title: title);
    }
  }

  /// Carga una playlist local `.m3u` / `.m3u8` y reproduce su primera pista.
  Future<void> _openPlaylistFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['m3u', 'm3u8'],
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      String content;
      if (file.path != null) {
        content = await File(file.path!).readAsString();
      } else {
        return;
      }
      final baseDir = file.path != null ? File(file.path!).parent : null;
      final entries = <String>[];
      for (final raw in const LineSplitter().convert(content)) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        if (line.startsWith('http://') || line.startsWith('https://')) {
          entries.add(line);
        } else if (baseDir != null) {
          final p = line.startsWith(Platform.pathSeparator)
              ? line
              : '${baseDir.path}${Platform.pathSeparator}$line';
          entries.add(p);
        }
      }
      if (entries.isEmpty) {
        _showSnackBar('La playlist no contiene pistas válidas.');
        return;
      }
      // Importar a la biblioteca las pistas locales que existan.
      var added = 0;
      String? firstLocal;
      for (final entry in entries) {
        if (entry.startsWith('http')) continue;
        final f = File(entry);
        if (!await f.exists()) continue;
        firstLocal ??= entry;
        if (_allSongs.any((s) => s.path == entry)) continue;
        if (mounted) {
          setState(() {
            _allSongs.add(f);
            _filteredSongs.add(f);
            added++;
          });
        }
      }
      final first = entries.first;
      if (first.startsWith('http')) {
        await _playStreamUrl(first);
      } else if (firstLocal != null) {
        await _playSong(File(firstLocal));
      }
      _showSnackBar(
        'Playlist cargada: ${entries.length} pista(s)'
        '${added > 0 ? ' · $added añadida(s)' : ''}',
      );
    } catch (e) {
      _showSnackBar('No se pudo abrir la playlist: $e');
    }
  }

  // ───────────────────────── Temporizador / controles ─────────────────────────
  void _showSleepTimerDialog() {
    final options = [0, 15, 30, 45, 60, 90];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Temporizador de apagado',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final m in options)
              ListTile(
                leading: Icon(m == 0 ? Icons.timer_off : Icons.timer,
                    color: m == 0 ? Colors.red : CustomColors.secondary),
                title: Text(m == 0 ? 'Desactivar' : '$m minutos'),
                onTap: () {
                  Navigator.pop(ctx);
                  _setSleepTimer(m);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  String _sleepTimerLabel() {
    final end = _sleepEndsAt;
    if (end == null) return 'Desactivado';
    final hh = end.hour.toString().padLeft(2, '0');
    final mm = end.minute.toString().padLeft(2, '0');
    return 'Activo · se pausa a las $hh:$mm';
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      setState(() {
        _sleepTimer = null;
        _sleepEndsAt = null;
      });
      _showSnackBar('Temporizador desactivado');
      return;
    }
    _sleepEndsAt = DateTime.now().add(Duration(minutes: minutes));
    _sleepTimer = Timer(Duration(minutes: minutes), () async {
      await _player.pause();
      if (!mounted) return;
      setState(() {
        _sleepTimer = null;
        _sleepEndsAt = null;
      });
      _showSnackBar('Temporizador: reproducción pausada');
    });
    setState(() {});
    _showSnackBar('Se pausará en $minutes min');
  }

  void _cycleRepeat() {
    setState(() => _repeatMode = (_repeatMode + 1) % 3);
    SharedPreferences.getInstance()
        .then((p) => p.setInt('repeat_mode', _repeatMode));
    const labels = [
      'Repetición desactivada',
      'Repetir toda la lista',
      'Repetir una canción',
    ];
    _showSnackBar(labels[_repeatMode]);
  }

  void _cycleSpeed() {
    const speeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    final i = speeds.indexOf(_speed);
    _speed = speeds[(i + 1) % speeds.length];
    _player.setSpeed(_speed);
    _savePlaybackPrefs();
    if (mounted) setState(() {});
    _showSnackBar('Velocidad ${_speed}x');
  }

  void _cycleSort() {
    const modes = ['title', 'artist', 'album'];
    _sortMode = modes[(modes.indexOf(_sortMode) + 1) % modes.length];
    _sortLibrary();
    _savePlaybackPrefs();
    const labels = {'title': 'título', 'artist': 'artista', 'album': 'álbum'};
    _showSnackBar('Ordenado por ${labels[_sortMode]}');
  }

  void _sortLibrary() {
    final sorted = List<FileSystemEntity>.from(_allSongs);
    sorted.sort((a, b) {
      final ta = _songTags[a.path] ?? const <String, String>{};
      final tb = _songTags[b.path] ?? const <String, String>{};
      String key(Map<String, String> t, FileSystemEntity e) {
        switch (_sortMode) {
          case 'artist':
            return (t['artist']?.isNotEmpty ?? false)
                ? t['artist']!
                : 'Desconocido';
          case 'album':
            return (t['album']?.isNotEmpty ?? false) ? t['album']! : 'Sin álbum';
          default:
            return Id3Helper.formatTitle(e.path, t);
        }
      }

      final cmp = key(ta, a).toLowerCase().compareTo(key(tb, b).toLowerCase());
      return cmp != 0 ? cmp : a.path.compareTo(b.path);
    });
    setState(() {
      _allSongs = sorted;
      _filteredSongs = List.from(sorted);
    });
  }

  Future<void> _togglePlayPause() async {
    if (_player.playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
    _updateNotification();
  }

  void _seekRelative(Duration delta) {
    final total = _player.duration;
    if (total == null) return;
    final target = _player.position + delta;
    final clampedMs = target.inMilliseconds.clamp(0, total.inMilliseconds);
    _player.seek(Duration(milliseconds: clampedMs));
  }

  /// Atajos de teclado para Windows/desktop (espacio, flechas, teclas multimedia).
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final typing =
        FocusManager.instance.primaryFocus?.context?.widget is EditableText;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space && !typing) {
      _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekRelative(const Duration(seconds: 5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekRelative(const Duration(seconds: -5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      _togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      _playNextSong();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      _playPreviousSong();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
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
      if (_favorites.contains(song.path)) {
        weight += 3;
      }
      final count = _playCount[song.path] ?? 0;
      if (count < 3) {
        weight += 3;
      } else if (count < 10) {
        weight += 2;
      } else {
        weight = (weight + 2) ~/ (count ~/ 5 + 1);
      }
      if (currentTags != null && tags != null) {
        final sameArtist = tags['artist'] != null &&
            currentTags['artist'] != null &&
            tags['artist'] == currentTags['artist'];
        final sameGenre = tags['genre'] != null &&
            currentTags['genre'] != null &&
            tags['genre'] == currentTags['genre'];
        if (sameArtist) {
          weight = (weight + 1) ~/ 2;
        }
        if (sameGenre) {
          weight = (weight + 1) ~/ 2;
        }
      }
      for (int i = 0; i < weight; i++) {
        pool.add(song);
      }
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
    final key = genre.isNotEmpty && genre != 'unknown' ? genre : 'Sin género';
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
      final key = (album != null && album.isNotEmpty) ? album : 'Sin álbum';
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
      if (!mounted) return;
      setState(() {
        _filteredSongs = List.from(_allSongs);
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
      _currentTab = 0;
    });

    if (_filteredSongs.isEmpty && mounted) {
      _showSnackBar('No hay canciones con emoción "$emotion" todavía. Reproduce algunas para entrenar el historial.');
    }
  }

  Timer? _initialListenTimer;

  Future<void> _initVoice() async {
    try {
      _hasVoiceSupport = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'notListening' || status == 'done') {
            setState(() => _isListening = false);
          }
        },
        onError: (e) {
          if (!mounted) return;
          setState(() => _isListening = false);
        },
      );
    } catch (_) {
      _hasVoiceSupport = false;
    }
    if (!mounted) return;
    setState(() {});
    // No auto-escuchar al iniciar: en Windows se activa solo y confunde.
  }

  Future<void> _toggleVoiceSearch() async {
    if (_isListening) {
      _initialListenTimer?.cancel();
      try { await _speech.stop(); } catch (_) {}
      if (mounted) setState(() => _isListening = false);
      return;
    }
    if (!_hasVoiceSupport) {
      try { _hasVoiceSupport = await _speech.initialize(); } catch (_) { _hasVoiceSupport = false; }
      if (mounted) setState(() {});
    }
    await _startVoiceSearch();
  }

  Future<void> _startVoiceSearch() async {
    if (!_hasVoiceSupport) {
      _showSnackBar('Micrófono/reconocimiento de voz no disponible en este dispositivo.');
      return;
    }
    if (!_speech.isAvailable) {
      try {
        _hasVoiceSupport = await _speech.initialize();
      } catch (_) {
        _hasVoiceSupport = false;
      }
      if (!_hasVoiceSupport) {
        _showSnackBar('No se pudo iniciar el reconocimiento de voz.');
        return;
      }
    }

    _initialListenTimer?.cancel();
    setState(() {
      _isListening = true;
      _isSearchVisible = true;
    });
    _showSnackBar('Escuchando... di: "reproduce ...", "pausa", "siguiente", "favoritos"');

    await _speech.listen(
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        listenMode: stt.ListenMode.search,
        localeId: 'es_ES',
        listenFor: const Duration(seconds: 10),
        pauseFor: const Duration(seconds: 2),
      ),
      onResult: (result) {
        if (!mounted) return;
        if (result.recognizedWords.isNotEmpty) {
          _searchController.text = result.recognizedWords.trim();
          _searchController.selection = TextSelection.fromPosition(
            TextPosition(offset: _searchController.text.length),
          );
          setState(() => _isSearchVisible = true);
        }
        if (!result.finalResult) return;
        _initialListenTimer?.cancel();
        _isListening = false;
        _speech.stop();
        final text = result.recognizedWords.trim();
        if (text.isNotEmpty) {
          _processVoiceCommand(text);
        } else {
          setState(() {});
        }
      },
    );

    _initialListenTimer = Timer(const Duration(seconds: 9), () async {
      if (!mounted) return;
      if (_isListening) {
        try { await _speech.stop(); } catch (_) {}
        setState(() => _isListening = false);
      }
    });
  }

  void _processVoiceCommand(String text) {
    final lower = text.toLowerCase().trim();
    if (lower.isEmpty) return;
    _searchController.text = text;
    _isSearchVisible = true;

    // Controles de reproducción
    if (RegExp(r'^(pausa|pausar|detener|para|stop)$').hasMatch(lower)) { _player.pause(); _showSnackBar('Pausado'); return; }
    if (RegExp(r'^(reproducir|play|continuar|reanudar|sigue|resume)$').hasMatch(lower)) { _player.play(); _showSnackBar('Reproduciendo'); return; }
    if (RegExp(r'^(siguiente|next|salta|saltar|otra)$').hasMatch(lower)) { _playNextSong(); _showSnackBar('Siguiente'); return; }
    if (RegExp(r'^(anterior|atras|atrás|previa|previous)$').hasMatch(lower)) { _playPreviousSong(); _showSnackBar('Anterior'); return; }
    if (lower.contains('aleatorio') || lower.contains('shuffle')) { setState(() => _isShuffle = !_isShuffle); _showSnackBar(_isShuffle ? 'Aleatorio activado' : 'Aleatorio desactivado'); return; }
    if (lower == 'favoritos' || lower.contains('mis favoritos')) {
      setState(() { _filteredSongs = _allSongs.where((s) => _favorites.contains(s.path)).toList(); });
      if (_filteredSongs.isEmpty) { _showSnackBar('No tienes canciones favoritas'); }
      else { _showSnackBar('${_filteredSongs.length} favoritos'); _playSong(_filteredSongs.first); }
      return;
    }

    // ── Prioridad 1: Favoritos ──────────────────────────────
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

    // ── Prioridad 2: Artista (sujeto "a") ──────────────────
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
        _showSnackBar('No encontré al artista "$artistName"');
      }
      return;
    }

    // ── Prioridad 3: Canción específica (sin "a" posterior) ─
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
        _showSnackBar('No encontré "$songQuery"');
      }
      return;
    }

    // ── Prioridad 4: Comandos de una sola palabra ──────────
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
      _showSnackBar('Siguiente canción');
      return;
    }
    if (lower == 'anterior' || lower == 'atras' || lower == 'atrás' ||
        lower == 'regresa' || lower == 'previo' || lower == 'retrocede') {
      _playPreviousSong();
      _showSnackBar('Canción anterior');
      return;
    }

    // ── Volumen ────────────────────────────────────────────
    if (lower.contains('volumen')) {
      _processVolumeCommand(lower, text);
      return;
    }

    // ── Fallback: búsqueda textual amplia ──────────────────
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
      if (lower.contains('sube') || lower.contains('aumenta') || lower.contains('mas') || lower.contains('más')) {
        final current = _player.volume;
        _player.setVolume((current + 0.1).clamp(0.0, 1.0));
        _showSnackBar('Volumen: ${(_player.volume * 100).toInt()}%');
      } else if (lower.contains('baja') || lower.contains('reduce') || lower.contains('menos')) {
        final current = _player.volume;
        _player.setVolume((current - 0.1).clamp(0.0, 1.0));
        _showSnackBar('Volumen: ${(_player.volume * 100).toInt()}%');
      } else {
        _showSnackBar('Decí "volumen al 50" por ejemplo');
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
    _savePlaybackPrefs();
    _sleepTimer?.cancel();
    _sheetController.dispose();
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
        title: const Text(
          "Reproductor Inteligente v1.0.2",
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Buscar',
            onPressed: () => setState(() => _isSearchVisible = !_isSearchVisible),
          ),
          IconButton(
            icon: Icon(_isListening ? Icons.mic : Icons.mic_none,
                color: _isListening ? Colors.redAccent : CustomColors.secondary),
            tooltip: _isListening ? 'Detener voz' : 'Comando de voz',
            onPressed: _toggleVoiceSearch,
          ),
          IconButton(
            icon: const Icon(Icons.settings, color: CustomColors.secondary),
            tooltip: 'Ajustes',
            onPressed: () => _showSettingsSheet(),
          ),
        ],
      ),
      drawer: Drawer(
        backgroundColor: const Color(0xFF141414),
        child: SafeArea(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              const DrawerHeader(
                decoration: BoxDecoration(color: Color(0xFF1A1A1A)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      backgroundColor: CustomColors.primary,
                      child: Icon(Icons.person, color: Colors.white),
                    ),
                    SizedBox(height: 10),
                    Text("Reproductor Inteligente",
                        style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text("v1.0.2 · Windows + Android",
                        style: TextStyle(color: Colors.greenAccent, fontSize: 12)),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.create_new_folder, color: CustomColors.secondary),
                title: const Text('Añadir carpeta'),
                onTap: () { Navigator.pop(context); _addFolder(); },
              ),
              ListTile(
                leading: const Icon(Icons.refresh, color: Colors.orange),
                title: const Text('Escanear dispositivo / recargar'),
                subtitle: const Text('Busca música en carpetas guardadas', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _scanAllFolders(); },
              ),
              const Divider(color: Colors.white12),
              ListTile(
                leading: const Icon(Icons.podcasts, color: CustomColors.playAction),
                title: const Text('Radio / enlace en línea'),
                subtitle: const Text('Reproduce una URL de audio o radio', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showStreamDialog(); },
              ),
              ListTile(
                leading: const Icon(Icons.explore, color: CustomColors.secondary),
                title: const Text('Emisoras sugeridas'),
                subtitle: const Text('Radios públicas listas para escuchar', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showRadioStations(); },
              ),
              ListTile(
                leading: const Icon(Icons.movie_outlined, color: Colors.amberAccent),
                title: const Text('Vídeos'),
                subtitle: const Text('Películas y clips de tus carpetas', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); setState(() => _currentTab = 4); },
              ),
              ListTile(
                leading: const Icon(Icons.link, color: Colors.amberAccent),
                title: const Text('Abrir vídeo por URL'),
                subtitle: const Text('Pega o escribe un enlace http(s)', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showVideoUrlDialog(); },
              ),
              ListTile(
                leading: const Icon(Icons.history, color: Colors.white70),
                title: const Text('Historial de reproducción'),
                subtitle: const Text('Canciones escuchadas recientemente', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showHistorySheet(); },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_play, color: Colors.tealAccent),
                title: const Text('Abrir playlist (.m3u)'),
                subtitle: const Text('Carga una lista de reproducción', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _openPlaylistFile(); },
              ),
              ListTile(
                leading: Icon(Icons.timer, color: _sleepEndsAt != null ? CustomColors.secondary : Colors.white54),
                title: const Text('Temporizador de apagado'),
                subtitle: Text(_sleepTimerLabel(),
                    style: TextStyle(color: _sleepEndsAt != null ? CustomColors.secondary : Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showSleepTimerDialog(); },
              ),
              ListTile(
                leading: const Icon(Icons.sort, color: Colors.white70),
                title: const Text('Ordenar biblioteca'),
                subtitle: Text('Por ${_sortLabel()}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _cycleSort(); },
              ),
              ListTile(
                leading: const Icon(Icons.mood, color: Colors.white70),
                title: const Text('Filtrar por emoción'),
                subtitle: const Text('Canciones alegres, neutras o tristes', style: TextStyle(color: Colors.white54, fontSize: 12)),
                onTap: () { Navigator.pop(context); _showEmotionSheet(); },
              ),
              if (_isStream && _streamUrl != null)
                ListTile(
                  leading: const Icon(Icons.bookmark_add, color: Colors.amberAccent),
                  title: const Text('Guardar emisora actual'),
                  subtitle: Text(_streamTitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  onTap: () {
                    Navigator.pop(context);
                    _addRadioStation(_streamTitle ?? _prettyUrl(_streamUrl!), _streamUrl!);
                  },
                ),
              if (_radioStations.isNotEmpty) ...[
                const Divider(color: Colors.white12),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('RADIOS GUARDADAS', style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold)),
                ),
                ..._radioStations.map((station) => ListTile(
                      leading: const Icon(Icons.radio, color: CustomColors.secondary),
                      title: Text(station['name'] ?? 'Radio', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(station['url'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, color: Colors.white38),
                        onPressed: () {
                          setState(() => _radioStations.remove(station));
                          _saveRadioStations();
                        },
                      ),
                      onTap: () {
                        Navigator.pop(context);
                        _playStreamUrl(station['url'] ?? '', title: station['name']);
                      },
                    )),
              ],
              const Divider(color: Colors.white12),
              ListTile(
                leading: Icon(Icons.wifi, color: _isConnected ? Colors.green : Colors.grey),
                title: const Text('Servidor IA'),
                subtitle: Text(_isConnected ? 'Conectado' : 'Desconectado (toca para reintentar)',
                    style: TextStyle(color: _isConnected ? Colors.green : Colors.white54, fontSize: 12)),
                trailing: IconButton(
                  icon: const Icon(Icons.refresh, color: Colors.white70),
                  onPressed: () { _checkConnection(); },
                ),
                onTap: () { Navigator.pop(context); _checkConnection(); },
              ),
              ListTile(
                leading: const Icon(Icons.dns, color: Colors.blueAccent),
                title: const Text('Configurar servidor / actualizaciones'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => ServerConfigScreen(onChanged: () { _checkConnection(); })));
                },
              ),
              const Divider(color: Colors.white12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text('CARPETAS', style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.bold)),
              ),
              if (_folders.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('No hay carpetas. Añade una para ver tu música.', style: TextStyle(color: Colors.white54)),
                ),
              ..._folders.map((folder) => ListTile(
                    leading: const Icon(Icons.folder, color: Colors.white70),
                    title: Text(folder.split(Platform.pathSeparator).last, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.white38),
                      onPressed: () async { _removeFolder(folder); if (mounted) setState(() {}); },
                    ),
                    onTap: () { Navigator.pop(context); _scanFolder(folder); },
                  )),
            ],
          ),
        ),
      ),
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKeyEvent,
        child: Stack(
          children: [
            Column(
              children: [
                              if (_isSearchVisible && _currentTab == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: "Buscar canción o comando de voz...",
                      filled: true,
                      fillColor: Colors.white10,
                      prefixIcon: const Icon(Icons.search, color: Colors.white70),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _isListening ? Icons.mic : Icons.mic_none,
                          color: _isListening ? Colors.redAccent : CustomColors.secondary,
                        ),
                        onPressed: _toggleVoiceSearch,
                        tooltip: _isListening ? 'Detener escucha' : 'Buscar por voz',
                      ),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                    onChanged: (v) => setState(() {
                      final q = v.toLowerCase();
                      _filteredSongs = _allSongs
                          .where((s) {
                            final name = s.path.split(Platform.pathSeparator).last.toLowerCase();
                            final tags = _songTags[s.path];
                            final title = (tags?['title'] ?? '').toLowerCase();
                            final artist = (tags?['artist'] ?? '').toLowerCase();
                            final album = (tags?['album'] ?? '').toLowerCase();
                            return name.contains(q) || title.contains(q) || artist.contains(q) || album.contains(q);
                          })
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
                child: _currentTab == 1
                    ? _buildAlbumsView()
                    : _currentTab == 2
                        ? _buildArtistsView()
                        : _currentTab == 3
                            ? _buildGenresView()
                            : _currentTab == 4
                                ? _buildVideosView()
                                : _filteredSongs.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.library_music_outlined, size: 56, color: Colors.white24),
                                          const SizedBox(height: 12),
                                          Text(_folders.isEmpty ? "Añade una carpeta para empezar" : "No se encontraron canciones"),
                                          const SizedBox(height: 8),
                                          const Text(
                                            "En Windows usa el menú (☰) → Añadir carpeta / Escanear dispositivo.",
                                            textAlign: TextAlign.center,
                                            style: TextStyle(color: Colors.white54, fontSize: 12),
                                          ),
                                          const SizedBox(height: 16),
                                          if (_folders.isEmpty)
                                            FilledButton.icon(
                                              onPressed: _addFolder,
                                              icon: const Icon(Icons.create_new_folder),
                                              label: const Text('Añadir carpeta'),
                                            )
                                          else
                                            FilledButton.icon(
                                              onPressed: _scanAllFolders,
                                              icon: const Icon(Icons.refresh),
                                              label: const Text('Volver a escanear'),
                                            ),
                                          const SizedBox(height: 4),
                                          TextButton.icon(
                                            onPressed: _showStreamDialog,
                                            icon: const Icon(Icons.podcasts, size: 18),
                                            label: const Text('Escuchar radio en línea'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.only(bottom: 150),
                                    itemCount: _filteredSongs.length,
                                    itemBuilder: (ctx, i) => _buildSongTile(_filteredSongs[i]),
                                  ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _buildPlayerPanel(),
          ),
        ],
        ),
      ),
      bottomNavigationBar: BottomAppBar(
        color: const Color(0xFF141414),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _navItem(Icons.library_music, 'Canciones', 0),
            _navItem(Icons.album, 'Álbumes', 1),
            _navItem(Icons.person, 'Artistas', 2),
            _navItem(Icons.category, 'Géneros', 3),
            _navItem(Icons.movie, 'Vídeos', 4),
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
                    'Configuración',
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
                            if (!mounted || eq == null) return;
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
                    title: const Text('Añadir carpeta'),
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
                      'Busca carpetas con música automáticamente',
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
                  const Divider(color: Colors.white12),
                  ListTile(
                    leading: const Icon(Icons.system_update, color: Colors.white70),
                    title: const Text('Buscar actualización'),
                    subtitle: const Text(
                      'Comprueba si hay una versión nueva disponible',
                      style: TextStyle(fontSize: 11, color: Colors.white38),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _checkForAppUpdate(manual: true);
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





  String? _currentArtist() {
    if (_isStream) return 'Streaming en línea';
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) {
      return null;
    }
    return _songTags[_allSongs[_currentSongIndex].path]?['artist'];
  }

  String _miniSubtitle() {
    if (_isStream) {
      final name = _streamTitle;
      return (name == null || name.isEmpty)
          ? 'Streaming en línea'
          : 'En vivo · $name';
    }
    if (_currentSongIndex < 0 || _currentSongIndex >= _allSongs.length) {
      return _isShuffle ? "Modo Inteligente" : "Modo Normal";
    }
    final tags = _songTags[_allSongs[_currentSongIndex].path];
    final artist = tags?['artist'] ?? '';
    if (artist.isNotEmpty) return artist;
    return _isShuffle ? "Modo Inteligente" : "Modo Normal";
  }

  String? _currentAlbumArt() {
    if (_isStream) return null;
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
            width: 56,
            height: 5,
            decoration: BoxDecoration(
              color: Colors.white38,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(height: 4),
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
                    final state = snapshot.data;
                    final isPlaying = state?.playing ?? false;
                    final loading = state?.processingState == ProcessingState.loading ||
                        state?.processingState == ProcessingState.buffering;
                    if (loading) {
                      return const Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: CustomColors.playAction,
                          ),
                        ),
                      );
                    }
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
    final double artSize = (screenSize.width * 0.55).clamp(160.0, 320.0).toDouble();

    return SingleChildScrollView(
      controller: scrollController,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 56,
                  height: 5,
                  margin: const EdgeInsets.only(top: 6, bottom: 6),
                  decoration: BoxDecoration(color: Colors.white38, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.keyboard_arrow_down, size: 36, color: Colors.white70),
                onPressed: () {
                  _sheetController.animateTo(0.15, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
                },
              ),
              const SizedBox(height: 6),
              _buildExpandedArt(artSize),
              const SizedBox(height: 16),
              Text(
                _currentTitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                _currentArtist() ?? 'Artista desconocido',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, color: Colors.white54),
              ),
              const SizedBox(height: 16),
              FittedBox(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.shuffle, size: 28),
                      color: _isShuffle ? CustomColors.secondary : Colors.white38,
                      onPressed: () => setState(() => _isShuffle = !_isShuffle),
                    ),
                    IconButton(
                      icon: const Icon(Icons.swap_horiz, size: 26),
                      color: _isSmartShuffle ? CustomColors.secondary : Colors.white38,
                      tooltip: 'Smart Shuffle',
                      onPressed: () {
                        setState(() => _isSmartShuffle = !_isSmartShuffle);
                        SharedPreferences.getInstance().then((p) => p.setBool('smart_shuffle', _isSmartShuffle));
                      },
                    ),
                    IconButton(icon: const Icon(Icons.skip_previous, size: 44), onPressed: _playPreviousSong),
                    StreamBuilder<PlayerState>(
                      stream: _player.playerStateStream,
                      builder: (context, snapshot) {
                        final state = snapshot.data;
                        final isPlaying = state?.playing ?? false;
                        final loading = state?.processingState == ProcessingState.loading ||
                            state?.processingState == ProcessingState.buffering;
                        if (loading) {
                          return const SizedBox(
                            width: 68,
                            height: 68,
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: CustomColors.playAction,
                              ),
                            ),
                          );
                        }
                        return IconButton(
                          icon: Icon(isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 68, color: CustomColors.playAction),
                          onPressed: () => isPlaying ? _player.pause() : _player.play(),
                        );
                      },
                    ),
                    IconButton(icon: const Icon(Icons.skip_next, size: 44), onPressed: _isShuffle ? _playWeightedRandom : _playNextSong),
                    IconButton(
                      icon: Icon(
                        _currentSongIndex >= 0 && _favorites.contains(_allSongs[_currentSongIndex].path) ? Icons.favorite : Icons.favorite_border,
                        size: 28,
                        color: _currentSongIndex >= 0 && _favorites.contains(_allSongs[_currentSongIndex].path) ? Colors.red : Colors.white38,
                      ),
                      onPressed: () {
                        if (_currentSongIndex >= 0 && _currentSongIndex < _allSongs.length) {
                          _toggleFavorite(_allSongs[_currentSongIndex].path);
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
                    IconButton(
                      icon: Icon(
                        _repeatMode == 2
                            ? Icons.repeat_one
                            : Icons.repeat,
                        size: 22,
                      ),
                      color: _repeatMode > 0 ? CustomColors.secondary : Colors.white38,
                      tooltip: 'Repetir',
                      onPressed: _cycleRepeat,
                    ),
                    TextButton(
                      onPressed: _cycleSpeed,
                      child: Text(
                        '${_speed.toStringAsFixed(_speed == _speed.roundToDouble() ? 0 : 2)}x',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: _speed != 1.0 ? CustomColors.secondary : Colors.white38,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.timer, size: 20),
                      color: _sleepEndsAt != null ? CustomColors.secondary : Colors.white38,
                      tooltip: 'Temporizador',
                      onPressed: _showSleepTimerDialog,
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      icon: Icon(Icons.auto_awesome, size: 18, color: _isAutoEq ? CustomColors.secondary : Colors.white38),
                      label: Text(_isAutoEq ? 'EQ automático' : 'Auto EQ', style: TextStyle(fontSize: 12, color: _isAutoEq ? CustomColors.secondary : Colors.white38)),
                      onPressed: () {
                        setState(() => _isAutoEq = !_isAutoEq);
                        SharedPreferences.getInstance().then((p) => p.setBool('auto_eq', _isAutoEq));
                      },
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      icon: const Icon(Icons.category, size: 18, color: Colors.white38),
                      label: const Text('Similares', style: TextStyle(fontSize: 12, color: Colors.white38)),
                      onPressed: _filterSimilarSongs,
                    ),
                  ],
                ),
              ),
              // Control de volumen discreto (Windows/desktop y móvil).
              Row(
                children: [
                  Icon(
                    _volume == 0
                        ? Icons.volume_off
                        : _volume < 0.5
                            ? Icons.volume_down
                            : Icons.volume_up,
                    size: 18,
                    color: Colors.white54,
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                        activeTrackColor: CustomColors.secondary,
                        inactiveTrackColor: Colors.white10,
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        value: _volume.clamp(0.0, 1.0),
                        onChanged: (v) {
                          setState(() => _volume = v);
                          _player.setVolume(v);
                        },
                        onChangeEnd: (_) => _savePlaybackPrefs(),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 38,
                    child: Text(
                      '${(_volume * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_isStream)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Colors.redAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'EN VIVO · streaming',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                )
              else
                StreamBuilder<Duration>(
                  stream: _player.positionStream,
                  builder: (context, snapshot) {
                    final position = snapshot.data ?? Duration.zero;
                    final duration = _player.duration ?? Duration.zero;
                    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
                    final valueMs = position.inMilliseconds.toDouble().clamp(0.0, maxMs);
                    return Column(
                      children: [
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 4,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                            activeTrackColor: CustomColors.playAction,
                            inactiveTrackColor: Colors.white10,
                            thumbColor: Colors.white,
                          ),
                          child: Slider(
                            value: valueMs,
                            max: maxMs,
                            onChanged: (v) => _player.seek(Duration(milliseconds: v.toInt())),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text("${position.inMinutes}:${(position.inSeconds % 60).toString().padLeft(2, '0')}", style: const TextStyle(fontSize: 12, color: Colors.white54)),
                              Text("${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}", style: const TextStyle(fontSize: 12, color: Colors.white54)),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(Icons.lyrics_outlined, color: CustomColors.secondary, size: 18),
                  const SizedBox(width: 8),
                  const Text('Subtítulos', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  if (_isSubtitleLoading)
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 140, maxHeight: 320),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white10, width: 1),
                ),
                child: SingleChildScrollView(
                  child: _animationService.currentSubtitleOriginal.isNotEmpty
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _animationService.currentSubtitleOriginal,
                              textAlign: TextAlign.center,
                              softWrap: true,
                              style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 10),
                            if (_animationService.currentSubtitleTranslation.isNotEmpty)
                              Text(
                                _animationService.currentSubtitleTranslation,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 18, fontStyle: FontStyle.italic),
                              ),
                          ],
                        )
                      : _lyrics.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  _isSubtitleLoading
                                      ? (_isConnected ? "Procesando subtítulos en servidor..." : "Conectando con servidor...")
                                      : "No hay subtítulos para esta canción.\nReproduce una canción y el servidor IA generará subtítulos si está conectado.",
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white54, fontStyle: FontStyle.italic),
                                ),
                              ),
                            )
                          : Builder(
                              builder: (ctx) {
                                final idx = (_currentLyricIndex >= 0 && _currentLyricIndex < _lyrics.length) ? _currentLyricIndex : 0;
                                final line = _lyrics[idx];
                                return Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      (line['text'] ?? '').toString(),
                                      textAlign: TextAlign.center,
                                      softWrap: true,
                                      style: const TextStyle(fontSize: 22, color: CustomColors.secondary, fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(height: 12),
                                    if (_showTranslation && line['translation'] != null)
                                      Text(
                                        line['translation'].toString(),
                                        textAlign: TextAlign.center,
                                        softWrap: true,
                                        style: const TextStyle(fontSize: 18, color: Colors.white70, fontStyle: FontStyle.italic),
                                      ),
                                  ],
                                );
                              },
                            ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedArt(double size) {
    final artPath = _currentAlbumArt();
    final hasArt = artPath != null && artPath.isNotEmpty && File(artPath).existsSync();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.grey[900],
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 25, offset: Offset(0, 10))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: hasArt
            ? Image.file(
                File(artPath),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(Icons.music_note, size: size * 0.45, color: Colors.white24),
                ),
              )
            : Center(child: Icon(Icons.music_note, size: size * 0.45, color: Colors.white24)),
      ),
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

  // ───────────────────────── Vídeos ─────────────────────────

  Widget _buildVideosView() {
    if (_allVideos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.video_library_outlined,
                  size: 56, color: Colors.white24),
              const SizedBox(height: 12),
              const Text('No se encontraron vídeos', textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                'Añade una carpeta con vídeos o abre un enlace directo.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _addFolder,
                icon: const Icon(Icons.create_new_folder),
                label: const Text('Añadir carpeta'),
              ),
              const SizedBox(height: 4),
              TextButton.icon(
                onPressed: _scanAllFolders,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Volver a escanear'),
              ),
              TextButton.icon(
                onPressed: _showVideoUrlDialog,
                icon: const Icon(Icons.link, size: 18),
                label: const Text('Abrir URL de vídeo'),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${_allVideos.length} vídeo${_allVideos.length == 1 ? '' : 's'}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: _showVideoUrlDialog,
                icon: const Icon(Icons.link, size: 18),
                label: const Text('URL'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 150),
            itemCount: _allVideos.length,
            itemBuilder: (ctx, i) => _buildVideoTile(_allVideos[i]),
          ),
        ),
      ],
    );
  }

  Widget _buildVideoTile(FileSystemEntity video) {
    final path = video.path;
    final name = path.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    final title = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot + 1).toUpperCase() : 'VÍDEO';
    final folder = File(path).parent.path.split(Platform.pathSeparator).last;
    return ListTile(
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(Icons.movie_creation_outlined, color: Colors.white70),
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '$ext · $folder',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Colors.white54),
      ),
      trailing: const Icon(Icons.play_circle_fill, color: CustomColors.playAction),
      onTap: () => _openVideo(path, title: title),
    );
  }

  Future<void> _openVideo(String source, {String? title}) async {
    // Pausar la música: no tiene sentido que suenen dos pistas a la vez.
    try {
      await _player.pause();
    } catch (_) {}
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VideoPlayerScreen(source: source, title: title),
      ),
    );
  }

  Future<void> _showVideoUrlDialog() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Abrir video por URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              maxLines: 2,
              decoration: const InputDecoration(
                hintText: 'https://.../video.mp4',
                helperText: 'Pega un enlace directo (.mp4, .mkv, .webm, HLS...).',
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  final text = data?.text?.trim() ?? '';
                  if (text.isEmpty) return;
                  controller.text = text;
                  controller.selection = TextSelection.fromPosition(
                    TextPosition(offset: text.length),
                  );
                },
                icon: const Icon(Icons.content_paste, size: 18),
                label: const Text('Pegar enlace'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Abrir'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty) return;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _showSnackBar('El enlace debe empezar por http:// o https://');
      return;
    }

    var source = url;
    var title = _prettyUrl(url);
    if (YoutubeService.isYoutubeUrl(url)) {
      _showSnackBar('Resolviendo vídeo de YouTube...');
      try {
        final resolved = await YoutubeService.resolve(url);
        if (resolved == null) {
          _showSnackBar('No se pudo resolver el vídeo de YouTube.');
          return;
        }
        source = resolved.url;
        title = resolved.title;
      } catch (e) {
        _showSnackBar('Error al abrir YouTube: $e');
        return;
      }
    }

    await _openVideo(source, title: title);
  }

  Widget _buildAlbumsView() {
    if (_albums.isEmpty) {
      return const Center(
        child: Text('Sin álbumes', style: TextStyle(color: Colors.white38)),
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
              'Sin playlists de género',
              style: TextStyle(color: Colors.white38),
            ),
            SizedBox(height: 8),
            Text(
              'Reproduce canciones para generar playlists automáticas',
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
}

