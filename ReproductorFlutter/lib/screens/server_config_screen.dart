import 'dart:async';
import 'package:flutter/material.dart';
import '../services/server_config_service.dart';

class ServerConfigScreen extends StatefulWidget {
  final VoidCallback? onChanged;

  const ServerConfigScreen({super.key, this.onChanged});

  @override
  State<ServerConfigScreen> createState() => _ServerConfigScreenState();
}

class _ServerConfigScreenState extends State<ServerConfigScreen> {
  final _ipController = TextEditingController();
  final _httpPortController = TextEditingController();
  final _wsPortController = TextEditingController();
  bool _isOffline = false;
  bool _isTesting = false;
  bool _isDiscovering = false;
  String _testResult = '';

  @override
  void initState() {
    super.initState();
    _ipController.text = ServerConfigService.httpIp;
    _httpPortController.text = ServerConfigService.httpPort.toString();
    _wsPortController.text = ServerConfigService.wsPort.toString();
    _isOffline = ServerConfigService.isOffline;
  }

  @override
  void dispose() {
    _ipController.dispose();
    _httpPortController.dispose();
    _wsPortController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ip = _ipController.text.trim();
    final httpPort = int.tryParse(_httpPortController.text.trim()) ?? 8000;
    final wsPort = int.tryParse(_wsPortController.text.trim()) ?? 8000;
    await ServerConfigService.setServer(ip, httpPort, wsPort);
    widget.onChanged?.call();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configuración guardada'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _testConnection() async {
    setState(() {
      _isTesting = true;
      _testResult = '';
    });
    final ip = _ipController.text.trim();
    final port = int.tryParse(_httpPortController.text.trim()) ?? 8000;
    final ok = await ServerConfigService.checkServer(ip, port);
    if (!mounted) return;
    setState(() {
      _isTesting = false;
      _testResult = ok ? 'Conexión exitosa' : 'Sin conexión';
    });
  }

  Future<void> _discover() async {
    setState(() {
      _isDiscovering = true;
      _testResult = 'Escaneando red...';
    });
    final servers = await ServerConfigService.discoverServers();
    if (!mounted) return;
    setState(() => _isDiscovering = false);
    if (servers.isEmpty) {
      _testResult = 'No se encontraron servidores';
      return;
    }
    final server = servers.first;
    _ipController.text = server['ip'] as String;
    _httpPortController.text = '${server['httpPort']}';
    _wsPortController.text = '${server['wsPort']}';
    _testResult = 'Servidor encontrado: ${server['ip']}';
  }

  Future<void> _toggleOffline(bool value) async {
    await ServerConfigService.setOffline(value);
    setState(() => _isOffline = value);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      appBar: AppBar(
        title: const Text('Configuración del Servidor'),
        backgroundColor: const Color(0xFF141414),
        actions: [
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save, size: 18),
            label: const Text('Guardar'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile.adaptive(
            title: const Text('Modo offline'),
            subtitle: Text(
              _isOffline
                  ? 'Sin conexión al servidor'
                  : 'Conectado al servidor IA',
              style: const TextStyle(color: Colors.white54),
            ),
            value: _isOffline,
            onChanged: _toggleOffline,
            activeTrackColor: const Color(0xFF03FD0F),
          ),
          const SizedBox(height: 16),
          if (!_isOffline) ...[
            TextField(
              controller: _ipController,
              decoration: const InputDecoration(
                labelText: 'Dirección IP del servidor',
                hintText: '192.168.55.6',
                prefixIcon: Icon(Icons.computer),
              ),
              keyboardType: TextInputType.number,
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _httpPortController,
                    decoration: const InputDecoration(
                      labelText: 'Puerto HTTP',
                      hintText: '8000',
                      prefixIcon: Icon(Icons.http),
                    ),
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _wsPortController,
                    decoration: const InputDecoration(
                      labelText: 'Puerto WebSocket',
                      hintText: '8000',
                      prefixIcon: Icon(Icons.web),
                    ),
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isTesting ? null : _testConnection,
                    icon: _isTesting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_find),
                    label: const Text('Probar conexión'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isDiscovering ? null : _discover,
                    icon: _isDiscovering
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search),
                    label: const Text('Auto-descubrir'),
                  ),
                ),
              ],
            ),
            if (_testResult.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _testResult.contains('exitosa') || _testResult.contains('encontrado')
                      ? Colors.green.withValues(alpha: 0.15)
                      : _testResult.contains('No')
                          ? Colors.red.withValues(alpha: 0.15)
                          : Colors.white10,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      _testResult.contains('exitosa') || _testResult.contains('encontrado')
                          ? Icons.check_circle
                          : _testResult.contains('No')
                              ? Icons.error
                              : Icons.info,
                      size: 18,
                      color: _testResult.contains('exitosa') || _testResult.contains('encontrado')
                          ? Colors.green
                          : _testResult.contains('No')
                              ? Colors.red
                              : Colors.white54,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _testResult,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
