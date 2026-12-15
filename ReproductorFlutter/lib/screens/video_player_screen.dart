import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// Reproducción de vídeo multiplataforma.
///
/// Usa `media_kit`: libmpv en Windows/Linux/macOS y ExoPlayer en Android.
/// Los controles (play/pausa, barra de avance, volumen, velocidad y pantalla
/// completa) van **dentro** del vídeo, una sola vez, vía [AdaptiveVideoControls].
class VideoPlayerScreen extends StatefulWidget {
  const VideoPlayerScreen({
    super.key,
    required this.source,
    this.title,
  });

  /// Ruta local o URL `http(s)` del vídeo.
  final String source;

  /// Título visible en la barra superior. Si falta se deduce del origen.
  final String? title;

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  late final Player _player = Player(
    configuration: const PlayerConfiguration(title: 'Reproductor Inteligente'),
  );
  late final VideoController _controller = VideoController(_player);
  String? _error;
  bool _opening = true;

  bool get _isUrl =>
      widget.source.startsWith('http://') ||
      widget.source.startsWith('https://');

  @override
  void initState() {
    super.initState();
    _player.stream.error.listen((message) {
      if (!mounted || message.isEmpty) return;
      setState(() => _error = message);
    });
    _open(widget.source);
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _open(String source) async {
    if (!_isUrl && !File(source).existsSync()) {
      setState(() {
        _error = 'No se encontró el archivo de vídeo.';
        _opening = false;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _error = null;
      _opening = true;
    });
    try {
      await _player.open(Media(source), play: true);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'No se pudo reproducir: $e');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  String get _title {
    if (widget.title != null && widget.title!.trim().isNotEmpty) {
      return widget.title!;
    }
    if (_isUrl) return widget.source;
    final name = widget.source.split(Platform.pathSeparator).last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  Future<void> _copySource() async {
    await Clipboard.setData(ClipboardData(text: widget.source));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Enlace copiado')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF101010),
        title: Text(_title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_isUrl)
            IconButton(
              tooltip: 'Copiar enlace',
              icon: const Icon(Icons.copy),
              onPressed: _copySource,
            ),
          IconButton(
            tooltip: 'Recargar',
            icon: const Icon(Icons.refresh),
            onPressed: () => _open(widget.source),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _error != null
                  ? _buildError()
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        Video(
                          controller: _controller,
                          controls: AdaptiveVideoControls,
                          fit: BoxFit.contain,
                          fill: Colors.black,
                        ),
                        if (_opening)
                          const CircularProgressIndicator(
                            color: Colors.orangeAccent,
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Icon(
                    _isUrl ? Icons.link : Icons.movie_outlined,
                    size: 16,
                    color: Colors.white38,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.orangeAccent),
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _open(widget.source),
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      ),
    );
  }
}
