import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AppUpdateInfo {
  final String latestVersion; // e.g. "1.0.1+2"
  final String downloadUrl;   // apk/exe/zip url
  final String? notes;
  final bool mandatory;
  final String? sha256;

  const AppUpdateInfo({
    required this.latestVersion,
    required this.downloadUrl,
    this.notes,
    this.mandatory = false,
    this.sha256,
  });

  factory AppUpdateInfo.fromJson(Map<String, dynamic> json) {
    return AppUpdateInfo(
      latestVersion: (json['latestVersion'] ?? json['version'] ?? '').toString(),
      downloadUrl: (json['downloadUrl'] ?? json['url'] ?? '').toString(),
      notes: json['notes']?.toString() ?? json['changelog']?.toString(),
      mandatory: json['mandatory'] == true,
      sha256: json['sha256']?.toString(),
    );
  }
}

class UpdateCheckResult {
  final AppUpdateInfo? info;
  final String? error;
  final bool upToDate;
  const UpdateCheckResult._({this.info, this.error, this.upToDate = false});

  factory UpdateCheckResult.update(AppUpdateInfo info) => UpdateCheckResult._(info: info);
  factory UpdateCheckResult.upToDate() => const UpdateCheckResult._(upToDate: true);
  factory UpdateCheckResult.error(String msg) => UpdateCheckResult._(error: msg);

  bool get hasUpdate => info != null;
}

class UpdateService {
  // Cambia esta URL por tu manifiesto real (GitHub raw, tu servidor, etc.)
  static const String defaultManifestUrl =
      'https://raw.githubusercontent.com/TU_USUARIO/TU_REPO/main/update.json';
  static const String _keyManifestUrl = 'update_manifest_url';
  static const String _keySkippedVersion = 'update_skipped_version';

  // Mantener en sync con pubspec.yaml version:
  static const String currentVersion = '1.0.0';
  static const int currentBuild = 1;

  static Future<String> getManifestUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyManifestUrl) ?? defaultManifestUrl;
  }

  static Future<void> setManifestUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyManifestUrl, url.trim());
  }

  static Future<UpdateCheckResult> checkForUpdate({bool includeSkipped = false}) async {
    final manifestUrl = (await getManifestUrl()).trim();
    if (manifestUrl.isEmpty || manifestUrl.contains('TU_USUARIO')) {
      return UpdateCheckResult.error('URL de manifiesto no configurada.');
    }
    try {
      final uri = Uri.parse(manifestUrl);
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        return UpdateCheckResult.error(
          'No se pudo leer el manifiesto (HTTP ${res.statusCode}). URL: $manifestUrl');
      }
      final decoded = json.decode(res.body);
      if (decoded is! Map<String, dynamic>) {
        return UpdateCheckResult.error('El manifiesto no es un JSON v?lido (objeto).');
      }
      final data = decoded;
      // allow platform-specific keys: {"android": {...}, "windows": {...}}
      Map<String, dynamic> platformData = data;
      if (Platform.isAndroid && data['android'] is Map) {
        platformData = Map<String, dynamic>.from(data['android'] as Map);
      } else if (Platform.isWindows && data['windows'] is Map) {
        platformData = Map<String, dynamic>.from(data['windows'] as Map);
      }
      final info = AppUpdateInfo.fromJson(platformData);
      if (info.latestVersion.isEmpty || info.downloadUrl.isEmpty) {
        return UpdateCheckResult.error('El manifiesto no tiene latestVersion/downloadUrl para esta plataforma.');
      }

      final isNewer = _isNewer(info.latestVersion, currentVersion, currentBuild);
      if (!isNewer) return UpdateCheckResult.upToDate();

      if (!includeSkipped) {
        final prefs = await SharedPreferences.getInstance();
        final skipped = prefs.getString(_keySkippedVersion);
        if (skipped == info.latestVersion && !info.mandatory) {
          return UpdateCheckResult.upToDate();
        }
      }
      return UpdateCheckResult.update(info);
    } catch (e) {
      debugPrint('Update check failed: $e');
      return UpdateCheckResult.error('Error al comprobar actualizaci?n: $e');
    }
  }

  static Future<void> skipVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySkippedVersion, version);
  }

  static bool _isNewer(String latest, String current, int currentBuildNum) {
    // supports "1.2.3" or "1.2.3+4"
    final latestParts = latest.split('+');
    final latestName = latestParts[0].trim();
    final latestBuild = latestParts.length > 1 ? int.tryParse(latestParts[1].trim()) ?? 0 : 0;

    final currentParts = current.split('+');
    final currentName = currentParts[0].trim();
    final currentBuildParsed =
        currentParts.length > 1 ? int.tryParse(currentParts[1].trim()) ?? 0 : currentBuildNum;

    final l = latestName.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final c = currentName.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    while (l.length < 3) { l.add(0); }
    while (c.length < 3) { c.add(0); }
    for (int i = 0; i < 3; i++) {
      if (l[i] > c[i]) return true;
      if (l[i] < c[i]) return false;
    }
    return latestBuild > currentBuildParsed;
  }

  /// Abre la URL de descarga usando el manejador del SO (navegador).
  /// No requiere plugins extra.
  static Future<bool> openDownloadUrl(String url) async {
    try {
      final uri = Uri.parse(url);
      if (Platform.isWindows) {
        final result = await Process.run('cmd', ['/c', 'start', '', uri.toString()]);
        return result.exitCode == 0;
      } else if (Platform.isAndroid) {
        final result = await Process.run('am', [
          'start',
          '-a',
          'android.intent.action.VIEW',
          '-d',
          uri.toString(),
        ]);
        return result.exitCode == 0;
      } else if (Platform.isLinux) {
        final result = await Process.run('xdg-open', [uri.toString()]);
        return result.exitCode == 0;
      } else if (Platform.isMacOS) {
        final result = await Process.run('open', [uri.toString()]);
        return result.exitCode == 0;
      }
      return false;
    } catch (e) {
      debugPrint('openDownloadUrl error: $e');
      return false;
    }
  }
}
