import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../home/providers/history_provider.dart';
import '../services/wifi_transfer_service.dart';

/// 100% Offline Local Wi-Fi / Hotspot File Transfer screen powered by an
/// embedded Shelf HTTP server (`http://<device-ip>:<port>`).
class WifiTransferScreen extends ConsumerStatefulWidget {
  const WifiTransferScreen({super.key, this.autoStart = true});

  final bool autoStart;

  @override
  ConsumerState<WifiTransferScreen> createState() => _WifiTransferScreenState();
}

class _WifiTransferScreenState extends ConsumerState<WifiTransferScreen> {
  late final WifiTransferService _service;
  StreamSubscription<WifiTransferEvent>? _eventsSub;

  final List<WifiTransferEvent> _events = <WifiTransferEvent>[];
  bool _isRunning = false;
  bool _isTransitioning = false;
  String? _serverUrl;
  String? _deviceIp;
  int? _port;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _service = ref.read(wifiTransferServiceProvider);
    _eventsSub = _service.events.listen((event) {
      if (event.direction == WifiTransferDirection.uploadFromPc && mounted) {
        ref.invalidate(historyListProvider);
      }
      if (!mounted) return;
      setState(() {
        _events.insert(0, event);
        if (_events.length > 30) {
          _events.removeLast();
        }
      });
    });

    if (widget.autoStart) {
      unawaited(_startServer());
    }
  }

  @override
  void dispose() {
    unawaited(_eventsSub?.cancel());
    unawaited(_service.stop());
    super.dispose();
  }

  Future<void> _startServer() async {
    if (_isTransitioning) return;
    setState(() {
      _isTransitioning = true;
      _errorMessage = null;
    });
    try {
      final started = await _service.start();
      if (!mounted) return;
      setState(() {
        _isRunning = true;
        _serverUrl = started.url;
        _deviceIp = started.ip;
        _port = started.port;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRunning = false;
        _errorMessage = '$e';
      });
    } finally {
      if (mounted) {
        setState(() => _isTransitioning = false);
      }
    }
  }

  Future<void> _stopServer() async {
    if (_isTransitioning) return;
    setState(() => _isTransitioning = true);
    try {
      await _service.stop();
      if (!mounted) return;
      setState(() {
        _isRunning = false;
        _serverUrl = null;
        _port = null;
      });
    } finally {
      if (mounted) {
        setState(() => _isTransitioning = false);
      }
    }
  }

  Future<void> _refreshIp() async {
    final ip = await _service.detectLocalIp();
    if (!mounted) return;
    if (_isRunning) {
      await _startServer();
    } else {
      setState(() => _deviceIp = ip);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isLoopback = _deviceIp == '127.0.0.1';

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(
        title: const Text('Wi-Fi File Transfer'),
        actions: [
          IconButton(
            tooltip: 'Refresh Wi-Fi IP',
            onPressed: _isTransitioning ? null : _refreshIp,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            // 1. Server Status & Switch Card
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    secondary: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color:
                            (_isRunning
                                    ? AppColors.scannerEmerald
                                    : AppColors.slateSecondary)
                                .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _isRunning
                            ? Icons.wifi_tethering_rounded
                            : Icons.wifi_tethering_off_rounded,
                        color: _isRunning
                            ? AppColors.scannerEmerald
                            : AppColors.slateSecondary,
                      ),
                    ),
                    title: Text(
                      _isRunning
                          ? 'Local Server Active (Port ${_port ?? 8080})'
                          : 'Local Server Stopped',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    subtitle: Text(
                      _isRunning
                          ? 'Open the URL below on any browser on the same Wi-Fi or hotspot'
                          : 'Turn on to share PDFs & images with your PC offline',
                    ),
                    value: _isRunning,
                    onChanged: _isTransitioning
                        ? null
                        : (val) => val ? _startServer() : _stopServer(),
                  ),
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Text(
                        _errorMessage!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // 2. Active URL + Scannable QR Code Card
            if (_isRunning && _serverUrl != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    children: [
                      Text(
                        'Open in PC / Laptop Browser',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colorScheme.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: SelectableText(
                          _serverUrl!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (isLoopback) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.securityAmber.withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                color: AppColors.securityAmber,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'No Wi-Fi/Hotspot LAN IP detected yet. Connect both devices to the same Wi-Fi or Mobile Hotspot, then tap Refresh IP.',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.black12),
                        ),
                        child: QrImageView(
                          data: _serverUrl!,
                          size: 184,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: _serverUrl!),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Copied $_serverUrl'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: const Text('Copy URL'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => SharePlus.instance.share(
                              ShareParams(text: _serverUrl!),
                            ),
                            icon: const Icon(Icons.share_rounded),
                            label: const Text('Share Link'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),

            // 3. Live Transfer Activity Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.swap_vert_circle_outlined,
                          size: 20,
                          color: AppColors.tealAccent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Live Session Transfers (${_events.length})',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (_events.isEmpty)
                      Text(
                        'Waiting for browser activity. You can view & download saved PDFs/Images on PC, or drag & drop files from your PC straight into PDF Scanner History.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.72),
                        ),
                      )
                    else
                      for (var i = 0; i < _events.length; i++) ...[
                        _TransferEventTile(event: _events[i]),
                        if (i < _events.length - 1) const Divider(height: 12),
                      ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 4. Offline Privacy Guarantee Note
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.shield_outlined, color: colorScheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '100% Offline LAN Transfer: Traffic stays strictly between your phone and computer on your local Wi-Fi or Mobile Hotspot. The embedded server stops automatically when you close this screen.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.72),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferEventTile extends StatelessWidget {
  const _TransferEventTile({required this.event});

  final WifiTransferEvent event;

  @override
  Widget build(BuildContext context) {
    final isUpload = event.direction == WifiTransferDirection.uploadFromPc;
    final color = isUpload ? AppColors.scannerEmerald : AppColors.indigoPrimary;
    return Row(
      children: [
        Icon(
          isUpload ? Icons.upload_file_rounded : Icons.download_rounded,
          color: color,
          size: 20,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(
                '${isUpload ? "Received from PC" : "Downloaded to PC"} • ${AppFormatters.formatBytes(event.sizeBytes)} • ${AppFormatters.formatTimestamp(event.timestamp)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
