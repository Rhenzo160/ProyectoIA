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

class UpdateService {
  // Manifiesto de actualizaci?n (GitHub raw). Cambiar si se mueve el repo/ruta.
  static const String defaultManifestUrl =
      'https://raw.githubusercontent.com/Rhenzo160/ProyectoIA/main/ReproductorFlutter/update.json';
  static const String _keyManifestUrl = 'update_manifest_url';
  static const String _keySkippedVersion = 'update_skipped_version';

  // Mantener en sync con pubspec.yaml version:
  static const String currentVersion = '1.0.2';
  static const int currentBuild = 3;

  static Future<String> getManifestUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyManifestUrl) ?? defaultManifestUrl;
  }

  static Future<void> setManifestUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyManifestUrl, url.trim());
  }

  static String _normalizeManifestUrl(String url) {
    var u = url.trim();
    // Convert GitHub web URLs to raw URLs.
    // https://github.com/USER/REPO/blob/BRANCH/path -> https://raw.githubusercontent.com/USER/REPO/BRANCH/path
    final blob = RegExp(r'^https://github\.com/([^/]+)/([^/]+)/blob/(.+)$');
    final m1 = blob.firstMatch(u);
    if (m1 != null) return 'https://raw.githubusercontent.com/${m1.group(1)}/${m1.group(2)}/${m1.group(3)}';
    // https://github.com/USER/REPO/tree/BRANCH/path (sometimes used for files) -> raw
    final tree = RegExp(r'^https://github\.com/([^/]+)/([^/]+)/tree/(.+)$');
    final m2 = tree.firstMatch(u);
    if (m2 != null) return 'https://raw.githubusercontent.com/${m2.group(1)}/${m2.group(2)}/${m2.group(3)}';
    // https://raw.github.com/... -> raw.githubusercontent.com/...
    if (u.startsWith('https://raw.github.com/')) {
      u = u.replaceFirst('https://raw.github.com/', 'https://raw.githubusercontent.com/');
    }
    return u;
  }

  static Future<AppUpdateInfo?> checkForUpdate({bool includeSkipped = false}) async {
    final manifestUrl = _normalizeManifestUrl(await getManifestUrl());
    if (manifestUrl.isEmpty || manifestUrl.contains('TU_USUARIO')) {
      return null; // not configured
    }
    try {
      final res = await http.get(Uri.parse(manifestUrl)).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final data = json.decode(res.body) as Map<String, dynamic>;
      // allow platform-specific keys: {"android": {...}, "windows": {...}}
      Map<String, dynamic> platformData = data;
      if (Platform.isAndroid && data['android'] is Map) {
        platformData = Map<String, dynamic>.from(data['android'] as Map);
      } else if (Platform.isWindows && data['windows'] is Map) {
        platformData = Map<String, dynamic>.from(data['windows'] as Map);
      }
      final info = AppUpdateInfo.fromJson(platformData);
      if (info.latestVersion.isEmpty || info.downloadUrl.isEmpty) return null;

      final isNewer = _isNewer(info.latestVersion, currentVersion, currentBuild);
      if (!isNewer) return null;

      if (!includeSkipped) {
        final prefs = await SharedPreferences.getInstance();
        final skipped = prefs.getString(_keySkippedVersion);
        if (skipped == info.latestVersion && !info.mandatory) return null;
      }
      return info;
    } catch (e) {
      debugPrint('Update check failed: $e');
      return null;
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
    final currentBuildParsed = currentParts.length > 1 ? int.tryParse(currentParts[1].trim()) ?? 0 : currentBuildNum;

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
        final result = await Process.run('am', ['start', '-a', 'android.intent.action.VIEW', '-d', uri.toString()]);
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
