import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'server_config_service.dart';

class ApiService {
  static bool isConnected = false;

  static String get baseUrl =>
      ServerConfigService.isOffline ? '' : ServerConfigService.httpBaseUrl;

  static Future<bool> checkConnection() async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) {
      isConnected = false;
      return false;
    }
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/status'))
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => throw _TimeoutException(),
          );
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['status'] == 'ok') {
          isConnected = true;
          return true;
        }
      }
      isConnected = false;
      return false;
    } catch (e) {
      isConnected = false;
      return false;
    }
  }

  static Future<Map<String, dynamic>?> analyzeAudio(File audioFile) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return null;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/analyze');
      final request = http.MultipartRequest('POST', uri)
        ..files.add(await http.MultipartFile.fromPath('file', audioFile.path));
      // Whisper en CPU puede tardar varios minutos con canciones largas.
      final response = await request.send().timeout(
        const Duration(seconds: 240),
        onTimeout: () => throw _TimeoutException(),
      );
      final responseBody = await response.stream.bytesToString();
      isConnected = response.statusCode == 200;
      if (response.statusCode == 200) return json.decode(responseBody);
      return null;
    } catch (e) {
      isConnected = false;
      return null;
    }
  }

  static Future<Map<String, dynamic>?> searchVoice(File audioFile) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return null;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/search-voice');
      final request = http.MultipartRequest('POST', uri)
        ..files.add(await http.MultipartFile.fromPath('file', audioFile.path));
      final response = await request.send().timeout(
        const Duration(seconds: 120),
        onTimeout: () => throw _TimeoutException(),
      );
      final responseBody = await response.stream.bytesToString();
      isConnected = response.statusCode == 200;
      if (response.statusCode == 200) return json.decode(responseBody);
      return null;
    } catch (e) {
      isConnected = false;
      return null;
    }
  }

  static Future<void> registerUser(String deviceId) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/user')
          .replace(queryParameters: {'device_id': deviceId});
      final response = await http.post(uri).timeout(const Duration(seconds: 10));
      isConnected = response.statusCode == 200;
    } catch (e) {
      isConnected = false;
    }
  }

  static Future<void> addHistoryEntry({
    required String deviceId,
    required String songPath,
    required double bpm,
    required String emotion,
    required String genre,
    required double valence,
  }) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/history').replace(
        queryParameters: {
          'device_id': deviceId,
          'song_path': songPath,
          'bpm': bpm.toString(),
          'emotion': emotion,
          'genre': genre,
          'valence': valence.toString(),
        },
      );
      final response = await http.post(uri).timeout(const Duration(seconds: 10));
      isConnected = response.statusCode == 200;
    } catch (e) {
      isConnected = false;
    }
  }

  /// Historial de reproducción guardado en el servidor para este dispositivo.
  static Future<List<Map<String, dynamic>>?> getHistory(
    String deviceId, {
    int limit = 50,
  }) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return null;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/history/$deviceId')
          .replace(queryParameters: {'limit': limit.toString()});
      final response = await http.get(uri).timeout(const Duration(seconds: 10));
      isConnected = response.statusCode == 200;
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['status'] == 'success') {
          return List<Map<String, dynamic>>.from(data['history']);
        }
      }
      return null;
    } catch (e) {
      isConnected = false;
      return null;
    }
  }

  /// Borra el historial remoto de este dispositivo. Devuelve cuántos eliminó.
  static Future<int> clearHistory(String deviceId) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return 0;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/history/$deviceId');
      final response = await http.delete(uri).timeout(const Duration(seconds: 10));
      isConnected = response.statusCode == 200;
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return (data['deleted'] as num?)?.toInt() ?? 0;
      }
      return 0;
    } catch (e) {
      isConnected = false;
      return 0;
    }
  }

  static Future<List<Map<String, dynamic>>?> getPlaylistByEmotion(
    String deviceId,
    String emotion,
  ) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return null;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/playlist/$deviceId/$emotion');
      final response = await http.get(uri).timeout(const Duration(seconds: 10));
      isConnected = response.statusCode == 200;
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['status'] == 'success') {
          return List<Map<String, dynamic>>.from(data['playlist']);
        }
      }
      return null;
    } catch (e) {
      isConnected = false;
      return null;
    }
  }

  /// Emisoras públicas sugeridas por el servidor (streaming en línea).
  static Future<List<Map<String, dynamic>>?> getRadioStations() async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return null;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/radio');
      final response = await http.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['status'] == 'success') {
          return List<Map<String, dynamic>>.from(data['stations']);
        }
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Verifica que un enlace de audio/radio responde antes de reproducirlo.
  static Future<bool> checkStreamUrl(String url) async {
    if (ServerConfigService.isOffline || baseUrl.isEmpty) return false;
    try {
      final uri = Uri.parse('$baseUrl/api/v1/radio/check')
          .replace(queryParameters: {'url': url});
      final response = await http.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        return data['ok'] == true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }
}

class _TimeoutException implements Exception {}
