import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ServerConfigService {
  static const _keyHttpIp = 'server_http_ip';
  static const _keyHttpPort = 'server_http_port';
  static const _keyWsPort = 'server_ws_port';
  static const _keyOffline = 'server_offline_mode';

  static String _httpIp = '192.168.55.6';
  static int _httpPort = 8000;
  static int _wsPort = 8000;
  static bool _isOffline = false;
  static String _updateUrl = ''; // e.g. https://tuservidor.com/app/update.json

  static const _keyUpdateUrl = 'app_update_url';


  static String get httpBaseUrl => 'http://$_httpIp:$_httpPort';
  static String get wsBaseUrl => 'ws://$_httpIp:$_wsPort';
  static bool get isOffline => _isOffline;
  static String get httpIp => _httpIp;
  static int get httpPort => _httpPort;
  static int get wsPort => _wsPort;

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _httpIp = prefs.getString(_keyHttpIp) ?? '192.168.55.6';
    _httpPort = prefs.getInt(_keyHttpPort) ?? 8000;
    _wsPort = prefs.getInt(_keyWsPort) ?? 8000;
    _isOffline = prefs.getBool(_keyOffline) ?? false;
  }

  static Future<void> setServer(String ip, int httpPort, int wsPort) async {
    _httpIp = ip;
    _httpPort = httpPort;
    _wsPort = wsPort;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyHttpIp, ip);
    await prefs.setInt(_keyHttpPort, httpPort);
    await prefs.setInt(_keyWsPort, wsPort);
  }

  static Future<void> setOffline(bool offline) async {
    _isOffline = offline;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyOffline, offline);
  }

  static Future<List<Map<String, dynamic>>> discoverServers() async {
    final results = <Map<String, dynamic>>[];
    try {
      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            final base = addr.address.substring(0, addr.address.lastIndexOf('.'));
            for (int i = 1; i <= 254; i++) {
              final ip = '$base.$i';
              try {
                final socket = await Socket.connect(
                  ip, 8000,
                  timeout: const Duration(milliseconds: 200),
                );
                socket.destroy();
                final wsSocket = await Socket.connect(
                  ip, 8000,
                  timeout: const Duration(milliseconds: 100),
                );
                wsSocket.destroy();
                results.add({'ip': ip, 'httpPort': 8000, 'wsPort': 8000});
              } catch (_) {}
            }
          }
        }
      }
    } catch (e) {
      debugPrint('ServerConfig: discovery error: $e');
    }
    return results;
  }

  static Future<bool> checkServer(String ip, int port) async {
    try {
      final socket = await Socket.connect(
        ip, port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }
}

