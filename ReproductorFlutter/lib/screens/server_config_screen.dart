import 'dart:async';
import 'package:flutter/material.dart';
import '../services/server_config_service.dart';
import '../services/update_service.dart';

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
  final _updateUrlController = TextEditingController();
  bool _isOffline = false;
  bool _isTesting = false;
  bool _isDiscovering = false;
  bool _isCheckingUpdate = false;
  String _testResult = '';
  String _updateStatus = '';

  @override
  void initState() {
    super.initState();
    _ipController.text = ServerConfigService.httpIp;
    _httpPortController.text = ServerConfigService.httpPort.toString();
    _wsPortController.text = ServerConfigService.wsPort.toString();
    _isOffline = ServerConfigService.isOffline;
    _loadUpdateUrl();
  }

  Future<void> _loadUpdateUrl() async {
    final url = await UpdateService.getManifestUrl();
    if (!mounted) return;
    setState(() => _updateUrlController.text = url);
  }

  @override
  void dispose() {
    _ipController.dispose();
    _httpPortController.dispose();
    _wsPortController.dispose();
    _updateUrlController.dispose();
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
          content: Text('ConfiguraciÃ³n guardada'),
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
      _testResult = ok ? 'ConexiÃ³n exitosa' : 'Sin conexiÃ³n';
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

  Future<void> _saveUpdateUrl() async {
    await UpdateService.setManifestUrl(_updateUrlController.text.trim());
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('URL de actualizaci?n guardada'), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _checkForUpdate() async {
    setState(() {
      _isCheckingUpdate = true;
      _updateStatus = 'Buscando actualizaci?n...';
    });
    await _saveUpdateUrl();
    final result = await UpdateService.checkForUpdate(includeSkipped: true);
    if (!mounted) return;
    setState(() => _isCheckingUpdate = false);
    if (result.error != null) {
      setState(() => _updateStatus = result.error!);
      return;
    }
    final info = result.info;
    if (info == null) {
      setState(() => _updateStatus = 'No hay actualizaci?n disponible. (actual: ${UpdateService.currentVersion}+${UpdateService.currentBuild})');
      return;
    }
    setState(() => _updateStatus = 'Nueva versi?n: ${info.latestVersion}');
    _showUpdateDialog(info);
  }

  void _showUpdateDialog(AppUpdateInfo info) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Actualizaci?n disponible'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Versi?n actual: ${UpdateService.currentVersion}+${UpdateService.currentBuild}'),
            const SizedBox(height: 6),
            Text('Nueva versi?n: ${info.latestVersion}', style: const TextStyle(fontWeight: FontWeight.bold)),
            if ((info.notes ?? '').isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(info.notes!, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ],
            const SizedBox(height: 10),
            const Text('Se abrir? el enlace de descarga en el navegador/gestor del sistema.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      appBar: AppBar(
        title: const Text('ConfiguraciÃ³n del Servidor'),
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
                  ? 'Sin conexiÃ³n al servidor'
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
                labelText: 'DirecciÃ³n IP del servidor',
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
                    label: const Text('Probar conexiÃ³n'),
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
          const SizedBox(height: 28),
          const Divider(color: Colors.white12),
          const SizedBox(height: 8),
          const Text('Actualizaciones (por internet)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            'Configura una URL de manifiesto JSON. La app la consultar? y abrir? el enlace de descarga cuando haya una versi?n nueva.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _updateUrlController,
            decoration: const InputDecoration(
              labelText: 'URL del manifiesto de actualizaci?n',
              hintText: 'https://.../update.json',
              prefixIcon: Icon(Icons.system_update),
            ),
            style: const TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saveUpdateUrl,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Guardar URL'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isCheckingUpdate ? null : _checkForUpdate,
                  icon: _isCheckingUpdate
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.cloud_download),
                  label: const Text('Buscar actualizaci?n'),
                ),
              ),
            ],
          ),
          if (_updateStatus.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_updateStatus, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          ],
          const SizedBox(height: 8),
          Text('Versi?n actual: ${UpdateService.currentVersion}+${UpdateService.currentBuild}',
              style: const TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 20),
          const Divider(color: Colors.white12),
          const SizedBox(height: 8),
          const Text('Depuraci?n en Windows', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text(
            'Si "flutter run -d windows" falla por symlinks en esta PC: ejecuta como Administrador el archivo "run_windows_admin.cmd" (en la ra?z del proyecto). '
            'Eso habilita symlinks y lanza la app en Windows para depurar sin tel?fono.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

