import 'dart:convert';
import 'package:flutter/services.dart';

class IntentResult {
  final String intent;
  final double confidence;
  final String? entity;
  final String original;

  IntentResult({
    required this.intent,
    required this.confidence,
    this.entity,
    required this.original,
  });
}

class IntentMatcher {
  static const _assetPath = 'assets/intents.json';
  List<_IntentPattern> _patterns = [];
  bool _ready = false;

  bool get isReady => _ready;

  Future<void> init() async {
    try {
      final jsonStr = await rootBundle.loadString(_assetPath);
      final data = json.decode(jsonStr) as List;
      _patterns = data.map((e) => _IntentPattern.fromJson(e)).toList();
    } catch (e) {
      _patterns = _builtinPatterns();
    }
    _ready = true;
  }

  List<_IntentPattern> _builtinPatterns() {
    return [
      _IntentPattern('PLAY_PAUSE', [
        'pausa', 'pausar', 'detente', 'para', 'reproduce', 'continuar',
        'reanudar', 'sigue',
      ]),
      _IntentPattern('NEXT_TRACK', [
        'siguiente', 'cambia cancion', 'adelante', 'próximo', 'proximo',
        'saltar', 'pasa',
      ]),
      _IntentPattern('PREV_TRACK', [
        'anterior', 'atras', 'atrás', 'regresa', 'previo', 'retrocede',
        'devuelve',
      ]),
      _IntentPattern('VOLUME', [
        'volumen', 'sube el volumen', 'baja el volumen', 'más alto',
        'más bajo', 'mas alto', 'mas bajo',
      ]),
      _IntentPattern('PLAY_ARTIST', [
        'reproduce a', 'pon a', 'coloca a', 'quiero escuchar a',
        'ponme a', 'busca a',
      ]),
      _IntentPattern('PLAY_SONG', [
        'reproduce', 'pon la cancion', 'pon la canción', 'pon el tema',
        'pon la musica', 'pon la música', 'pon', 'coloca',
        'quiero escuchar', 'búscame', 'buscame', 'busca', 'ponme',
      ]),
      _IntentPattern('FAVORITES', [
        'favoritos', 'favoritas', 'favorito', 'favorita', 'mis favoritos',
        'mis favoritas', 'canciones favoritas',
      ]),
    ];
  }

  IntentResult classify(String text) {
    final lower = text.toLowerCase().trim();

    for (final pattern in _patterns) {
      for (final keyword in pattern.keywords) {
        if (lower.startsWith(keyword) || lower.contains(keyword)) {
          String? entity;
          if (pattern.intent == 'PLAY_ARTIST' || pattern.intent == 'PLAY_SONG') {
            for (final prefix in pattern.keywords) {
              if (lower.startsWith(prefix)) {
                entity = lower.substring(prefix.length).trim();
                if (entity.isNotEmpty) break;
              }
            }
          }
          return IntentResult(
            intent: pattern.intent,
            confidence: 0.9,
            entity: entity,
            original: text,
          );
        }
      }
    }

    if (lower.contains('favoritos') || lower.contains('favoritas')) {
      return IntentResult(
        intent: 'FAVORITES',
        confidence: 0.8,
        original: text,
      );
    }
    if (lower.contains('volumen')) {
      return IntentResult(
        intent: 'VOLUME',
        confidence: 0.8,
        original: text,
      );
    }

    return IntentResult(
      intent: 'UNKNOWN',
      confidence: 0.0,
      original: text,
    );
  }
}

class _IntentPattern {
  final String intent;
  final List<String> keywords;

  _IntentPattern(this.intent, this.keywords);

  factory _IntentPattern.fromJson(Map<String, dynamic> json) {
    return _IntentPattern(
      json['intent'] as String,
      List<String>.from(json['patterns'] as List),
    );
  }
}
