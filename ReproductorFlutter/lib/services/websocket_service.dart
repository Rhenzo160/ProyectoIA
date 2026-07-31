import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'server_config_service.dart';

class WebSocketService {
  WebSocketChannel? _channel;
  StreamController<Map<String, dynamic>>? _messageController;
  bool _isConnected = false;

  bool get isConnected => _isConnected;

  String _buildWsUrl() {
    return '${ServerConfigService.wsBaseUrl}/ws/transcribe';
  }

  Stream<Map<String, dynamic>> connect({
    required String filename,
    bool translate = false,
  }) {
    disconnect();

    _messageController = StreamController<Map<String, dynamic>>.broadcast();

    if (ServerConfigService.isOffline) {
      _messageController?.addError('Modo offline');
      return _messageController?.stream ?? const Stream.empty();
    }

    try {
      final wsUrl = _buildWsUrl();
      _channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _isConnected = true;

      _channel!.stream.listen(
        (rawMessage) {
          if (_messageController == null || _messageController!.isClosed) return;
          try {
            final data = json.decode(rawMessage as String) as Map<String, dynamic>;
            _messageController!.add(data);
          } catch (e) {
            debugPrint("WebSocket: error parseando mensaje: $e");
          }
        },
        onError: (error) {
          debugPrint("WebSocket: error en conexión: $error");
          _isConnected = false;
          _messageController?.addError(error);
        },
        onDone: () {
          debugPrint("WebSocket: conexión cerrada");
          _isConnected = false;
          _messageController?.close();
        },
        cancelOnError: false,
      );

      final payload = json.encode({
        'filename': filename,
        'translate': translate,
      });
      _channel!.sink.add(payload);

      return _messageController!.stream;
    } catch (e) {
      _isConnected = false;
      debugPrint("WebSocket: error al conectar: $e");
      _messageController?.addError(e);
      return _messageController!.stream;
    }
  }

  void disconnect() {
    _channel?.sink.close();
    _channel = null;
    _isConnected = false;
    if (_messageController != null && !_messageController!.isClosed) {
      _messageController!.close();
    }
    _messageController = null;
  }
}
