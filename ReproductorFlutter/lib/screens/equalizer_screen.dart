import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

class EqualizerScreen extends StatefulWidget {
  final AudioPlayer player;
  final AndroidEqualizer equalizer;
  final int audioSessionId;
  const EqualizerScreen({
    super.key,
    required this.player,
    required this.equalizer,
    this.audioSessionId = 0,
  });

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  static const _nativeChannel =
      MethodChannel('com.example.reproductor_nuevo/metadata');

  AndroidEqualizerParameters? _params;
  List<double> _bandGains = [];
  bool _isLoading = true;
  bool _isEnabled = false;
  bool _usingNative = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('equalizer_enabled') ?? false;
    if (!mounted) return;
    setState(() {
      _isEnabled = enabled;
      _isLoading = true;
    });

    // Intentar ecualizador nativo con session ID real del player
    if (widget.audioSessionId > 0) {
      await _initNative(prefs);
    }

    // Fallback: AndroidEqualizer de just_audio con reintento
    if (!_usingNative) {
      await _initJustAudio();
    }

    if (_params != null && _isEnabled) {
      await widget.equalizer.setEnabled(true);
      final saved = prefs.getString('equalizer_bands');
      if (saved != null) {
        final levels = List<double>.from(json.decode(saved));
        for (int i = 0; i < levels.length && i < _bandGains.length; i++) {
          await _setBand(i, levels[i]);
        }
      }
    }
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _initNative(SharedPreferences prefs) async {
    try {
      final bands = await _nativeChannel
          .invokeMethod<List>('getEqualizerBands', {
            'audioSessionId': widget.audioSessionId,
          })
          .timeout(const Duration(seconds: 3));
      if (bands == null || bands.isEmpty) return;

      _usingNative = true;
      _bandGains = bands.map((b) => (b as Map)['level'] as num).map((n) => n.toDouble()).toList();
      _params = await widget.equalizer.parameters;
      debugPrint(
          'Equalizer nativo: ${bands.length} bandas (session ${widget.audioSessionId})');
    } catch (e) {
      debugPrint('Equalizer nativo falló, usando just_audio: $e');
    }
  }

  Future<void> _initJustAudio() async {
    for (int attempt = 0; attempt < 15; attempt++) {
      try {
        _params = await widget.equalizer.parameters
            .timeout(const Duration(milliseconds: 500));
        _bandGains = _params!.bands.map((b) => b.gain).toList();
        debugPrint('Equalizer just_audio: parámetros OK en intento $attempt');
        return;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }
    debugPrint('Equalizer just_audio: no disponible tras 15 intentos');
  }

  Future<void> _persistSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('equalizer_enabled', _isEnabled);
      await prefs.setString('equalizer_bands', json.encode(_bandGains));
    } catch (_) {}
  }

  Future<void> _toggleEqualizer(bool enabled) async {
    setState(() => _isEnabled = enabled);
    try {
      await widget.equalizer.setEnabled(enabled);
    } catch (e) {
      debugPrint('Equalizer toggle error: $e');
    }
    await _persistSettings();
    if (mounted) setState(() {});
  }

  Future<void> _setBand(int index, double gain) async {
    try {
      _bandGains[index] = gain;
      if (_usingNative && widget.audioSessionId > 0) {
        await _nativeChannel.invokeMethod('setEqualizerBand', {
          'audioSessionId': widget.audioSessionId,
          'band': index,
          'level': gain,
        });
      } else if (_params != null && index < _params!.bands.length) {
        await _params!.bands[index].setGain(gain);
      }
    } catch (e) {
      debugPrint('Equalizer set band error: $e');
    }
  }

  Future<void> _resetAllBands() async {
    if (_bandGains.isEmpty) return;
    for (int i = 0; i < _bandGains.length; i++) {
      await _setBand(i, 0.0);
    }
    await _persistSettings();
    if (mounted) setState(() {});
  }

  String _formatFrequency(double hz) {
    if (hz >= 1000) {
      return '${(hz / 1000).toStringAsFixed(1)} kHz';
    }
    return '${hz.toStringAsFixed(0)} Hz';
  }

  @override
  void dispose() {
    if (_usingNative) {
      try {
        _nativeChannel.invokeMethod('releaseEqualizer');
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      appBar: AppBar(
        title: const Text('Ecualizador'),
        backgroundColor: const Color(0xFF141414),
        actions: [
          TextButton.icon(
            onPressed: _resetAllBands,
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text('Reset'),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _params == null || _params!.bands.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.equalizer, size: 64, color: Colors.white24),
                      SizedBox(height: 16),
                      Text(
                        'Reproduce una canción primero',
                        style: TextStyle(color: Colors.white38, fontSize: 16),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'El ecualizador se activa al iniciar la reproducción',
                        style: TextStyle(color: Colors.white24, fontSize: 12),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    SwitchListTile.adaptive(
                      title: const Text('Ecualizador'),
                      subtitle: Text(
                        _isEnabled ? 'Activado' : 'Desactivado',
                        style: const TextStyle(color: Colors.white54),
                      ),
                      value: _isEnabled,
                      onChanged: _toggleEqualizer,
                      activeTrackColor: const Color(0xFF03FD0F),
                    ),
                    if (_isEnabled)
                      Expanded(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _params!.bands.length,
                          itemBuilder: (ctx, i) {
                            final band = _params!.bands[i];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 64,
                                    child: Text(
                                      _formatFrequency(band.centerFrequency),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Colors.white70,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      children: [
                                        Slider(
                                          min: _params!.minDecibels,
                                          max: _params!.maxDecibels,
                                          value: _bandGains.length > i
                                              ? _bandGains[i]
                                              : band.gain,
                                          activeColor:
                                              const Color(0xFF03FD0F),
                                          inactiveColor: Colors.white12,
                                          divisions: 200,
                                          onChanged: (v) {
                                            _setBand(i, v);
                                            setState(() {});
                                          },
                                          onChangeEnd: (_) =>
                                              _persistSettings(),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                _params!.minDecibels.toStringAsFixed(0),
                                                style: const TextStyle(
                                                  fontSize: 9,
                                                  color: Colors.white24,
                                                ),
                                              ),
                                              Text(
                                                '${(_bandGains.length > i ? _bandGains[i] : band.gain).toStringAsFixed(1)} dB',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: (_bandGains.length > i ? _bandGains[i] : band.gain) > 0
                                                      ? const Color(0xFF03FD0F)
                                                      : (_bandGains.length > i ? _bandGains[i] : band.gain) < 0
                                                          ? const Color(0xFFFF5252)
                                                          : Colors.white38,
                                                ),
                                              ),
                                              Text(
                                                _params!.maxDecibels.toStringAsFixed(0),
                                                style: const TextStyle(
                                                  fontSize: 9,
                                                  color: Colors.white24,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      )
                    else
                      const Expanded(
                        child: Center(
                          child: Text(
                            'Activa el ecualizador para ajustar\ntodas las bandas de frecuencia',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white38),
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}
