import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../home/providers/history_provider.dart';
import '../services/qr_generator_service.dart';

enum QrToolMode { scan, generate }

/// Offline QR & Barcode Scanner + Offline QR PNG Generator.
class QrBarcodeScreen extends ConsumerStatefulWidget {
  const QrBarcodeScreen({super.key, this.initialMode = QrToolMode.scan});

  final QrToolMode initialMode;

  @override
  ConsumerState<QrBarcodeScreen> createState() => _QrBarcodeScreenState();
}

class _QrBarcodeScreenState extends ConsumerState<QrBarcodeScreen> {
  late QrToolMode _mode;

  // Scanner state
  MobileScannerController? _scannerController;
  bool _cameraReady = false;
  bool _torchOn = false;
  String? _scannedValue;
  String? _scannedFormat;

  // Generator state
  QrTemplateType _templateType = QrTemplateType.textUrl;
  final TextEditingController _qrTextController = TextEditingController(
    text: 'https://docforge.offline',
  );
  // Wi-Fi fields
  final TextEditingController _wifiSsidController = TextEditingController();
  final TextEditingController _wifiPassController = TextEditingController();
  String _wifiSecurity = 'WPA';
  // vCard fields
  final TextEditingController _vcNameController = TextEditingController();
  final TextEditingController _vcPhoneController = TextEditingController();
  final TextEditingController _vcEmailController = TextEditingController();
  // UPI fields
  final TextEditingController _upiIdController = TextEditingController();
  final TextEditingController _upiNameController = TextEditingController();
  final TextEditingController _upiAmountController = TextEditingController();
  final TextEditingController _upiNoteController = TextEditingController();

  late final TextEditingController _fileNameController;
  Color _qrColor = const Color(0xFF0F172A);
  int _exportSizePx = 1024;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _fileNameController = TextEditingController(text: _defaultQrName());
  }

  @override
  void dispose() {
    _scannerController?.dispose();
    _qrTextController.dispose();
    _wifiSsidController.dispose();
    _wifiPassController.dispose();
    _vcNameController.dispose();
    _vcPhoneController.dispose();
    _vcEmailController.dispose();
    _upiIdController.dispose();
    _upiNameController.dispose();
    _upiAmountController.dispose();
    _upiNoteController.dispose();
    _fileNameController.dispose();
    super.dispose();
  }

  String _defaultQrName() {
    final now = DateTime.now();
    return 'QR_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('QR & Barcode Tool')),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<QrToolMode>(
                    segments: const [
                      ButtonSegment(
                        value: QrToolMode.scan,
                        icon: Icon(Icons.qr_code_scanner_rounded, size: 18),
                        label: Text('Scan Code'),
                      ),
                      ButtonSegment(
                        value: QrToolMode.generate,
                        icon: Icon(Icons.qr_code_2_rounded, size: 18),
                        label: Text('Generate QR'),
                      ),
                    ],
                    selected: <QrToolMode>{_mode},
                    onSelectionChanged: (sel) {
                      setState(() => _mode = sel.first);
                    },
                  ),
                  const SizedBox(height: 14),
                  if (_mode == QrToolMode.scan)
                    _buildScannerSection(theme, colorScheme)
                  else
                    _buildGeneratorSection(theme, colorScheme),
                ],
              ),
            ),
            if (_isBusy)
              Container(
                color: Colors.black.withValues(alpha: 0.4),
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildScannerSection(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_cameraReady)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: AppColors.indigoPrimary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 36,
                      color: AppColors.indigoPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Offline QR & Barcode Scanner',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Start the camera to scan QR codes, EAN, UPC, Code128, or decode from an existing photo.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _startCameraScanner,
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          label: const Text('Start Camera'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _scanFromGalleryImage,
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 18,
                          ),
                          label: const Text('From Image'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SizedBox(
                  height: 300,
                  child: Stack(
                    children: [
                      MobileScanner(
                        controller: _scannerController,
                        onDetect: (capture) {
                          if (capture.barcodes.isEmpty) return;
                          final first = capture.barcodes.first;
                          final val = first.rawValue;
                          if (val == null || val.isEmpty) return;
                          if (_scannedValue != val) {
                            setState(() {
                              _scannedValue = val;
                              _scannedFormat = first.format.name.toUpperCase();
                            });
                          }
                        },
                      ),
                      Center(
                        child: Container(
                          width: 200,
                          height: 200,
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.85),
                              width: 2,
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton.filledTonal(
                        tooltip: 'Toggle Flash',
                        onPressed: () async {
                          await _scannerController?.toggleTorch();
                          if (!mounted) return;
                          setState(() => _torchOn = !_torchOn);
                        },
                        icon: Icon(
                          _torchOn
                              ? Icons.flash_on_rounded
                              : Icons.flash_off_rounded,
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Switch Camera',
                        onPressed: () => _scannerController?.switchCamera(),
                        icon: const Icon(Icons.cameraswitch_rounded),
                      ),
                      OutlinedButton.icon(
                        onPressed: _scanFromGalleryImage,
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: const Text('Image'),
                      ),
                      TextButton(
                        onPressed: () {
                          _scannerController?.dispose();
                          _scannerController = null;
                          setState(() => _cameraReady = false);
                        },
                        child: const Text('Stop'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (_scannedValue != null) ...[
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Scanned Result',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Chip(
                        label: Text(_scannedFormat ?? 'CODE'),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    _scannedValue!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: _scannedValue!),
                            );
                            if (!mounted) return;
                            _showSnack('Copied scanned value to clipboard.');
                          },
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          label: const Text('Copy'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await SharePlus.instance.share(
                              ShareParams(text: _scannedValue!),
                            );
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: const Text('Open / Share'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: _saveScannedText,
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: const Text('Save .TXT'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGeneratorSection(ThemeData theme, ColorScheme colorScheme) {
    final text = _qrTextController.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: text.isEmpty
                      ? const SizedBox(
                          width: 200,
                          height: 200,
                          child: Center(
                            child: Text(
                              'Enter text below',
                              style: TextStyle(color: Colors.black54),
                            ),
                          ),
                        )
                      : QrImageView(
                          data: text,
                          version: QrVersions.auto,
                          size: 200,
                          backgroundColor: Colors.white,
                          eyeStyle: QrEyeStyle(
                            eyeShape: QrEyeShape.square,
                            color: _qrColor,
                          ),
                          dataModuleStyle: QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.square,
                            color: _qrColor,
                          ),
                        ),
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'QR Type',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in QrTemplateType.values)
                      ChoiceChip(
                        label: Text(type.label),
                        selected: _templateType == type,
                        onSelected: (selected) {
                          if (!selected) return;
                          setState(() {
                            _templateType = type;
                            _syncStructuredTemplate();
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_templateType == QrTemplateType.textUrl) ...[
                  TextField(
                    controller: _qrTextController,
                    maxLines: 3,
                    minLines: 1,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Plain Text or URL',
                      hintText: 'Enter text or URL to encode offline',
                    ),
                  ),
                ] else if (_templateType == QrTemplateType.wifi) ...[
                  TextField(
                    controller: _wifiSsidController,
                    onChanged: (_) => _syncStructuredTemplate(),
                    decoration: const InputDecoration(
                      labelText: 'Wi-Fi Network Name (SSID)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _wifiPassController,
                          onChanged: (_) => _syncStructuredTemplate(),
                          decoration: const InputDecoration(
                            labelText: 'Password',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DropdownButton<String>(
                        value: _wifiSecurity,
                        items: const [
                          DropdownMenuItem(value: 'WPA', child: Text('WPA/2')),
                          DropdownMenuItem(value: 'WEP', child: Text('WEP')),
                          DropdownMenuItem(
                            value: 'nopass',
                            child: Text('Open'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          _wifiSecurity = v;
                          _syncStructuredTemplate();
                        },
                      ),
                    ],
                  ),
                ] else if (_templateType == QrTemplateType.vCard) ...[
                  TextField(
                    controller: _vcNameController,
                    onChanged: (_) => _syncStructuredTemplate(),
                    decoration: const InputDecoration(
                      labelText: 'Full Name',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _vcPhoneController,
                          keyboardType: TextInputType.phone,
                          onChanged: (_) => _syncStructuredTemplate(),
                          decoration: const InputDecoration(
                            labelText: 'Phone Number',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _vcEmailController,
                          keyboardType: TextInputType.emailAddress,
                          onChanged: (_) => _syncStructuredTemplate(),
                          decoration: const InputDecoration(
                            labelText: 'Email (Optional)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (_templateType == QrTemplateType.upi) ...[
                  TextField(
                    controller: _upiIdController,
                    onChanged: (_) => _syncStructuredTemplate(),
                    decoration: const InputDecoration(
                      labelText: 'UPI ID (pa)',
                      hintText: 'name@bank or 98XXXXXXXX@upi',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _upiNameController,
                          onChanged: (_) => _syncStructuredTemplate(),
                          decoration: const InputDecoration(
                            labelText: 'Payee Name (pn)',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _upiAmountController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => _syncStructuredTemplate(),
                          decoration: const InputDecoration(
                            labelText: 'Amount ₹ (Optional)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _upiNoteController,
                    onChanged: (_) => _syncStructuredTemplate(),
                    decoration: const InputDecoration(
                      labelText: 'Payment Note (Optional)',
                      isDense: true,
                    ),
                  ),
                ],
                if (_templateType != QrTemplateType.textUrl &&
                    text.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Encoded URI: $text',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('Color: '),
                    const SizedBox(width: 6),
                    for (final c in const [
                      Color(0xFF0F172A),
                      Color(0xFF4F46E5),
                      Color(0xFF0D9488),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          onTap: () => setState(() => _qrColor = c),
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: c,
                            child: _qrColor == c
                                ? const Icon(
                                    Icons.check,
                                    size: 14,
                                    color: Colors.white,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    const Spacer(),
                    DropdownButton<int>(
                      value: _exportSizePx,
                      items: const [
                        DropdownMenuItem(value: 512, child: Text('512 px')),
                        DropdownMenuItem(value: 1024, child: Text('1024 px')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _exportSizePx = v);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _fileNameController,
                  decoration: const InputDecoration(
                    labelText: 'PNG File Name',
                    suffixText: '.png',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _isBusy || text.isEmpty ? null : () => _exportQrPng(),
          icon: const Icon(Icons.save_alt_rounded),
          label: const Text('Save QR PNG to History'),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _isBusy || text.isEmpty
                    ? null
                    : () => _exportQrPng(saveToGallery: true),
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Photos'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isBusy || text.isEmpty
                    ? null
                    : () => _exportQrPng(saveToDownloads: true),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Downloads'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isBusy || text.isEmpty ? null : _shareQrPng,
                icon: const Icon(Icons.share_outlined, size: 18),
                label: const Text('Share'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _startCameraScanner() async {
    final allowed = await PermissionService.ensureCameraPermission(context);
    if (!allowed || !mounted) return;
    _scannerController?.dispose();
    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
    );
    setState(() {
      _cameraReady = true;
      _torchOn = false;
    });
  }

  Future<void> _scanFromGalleryImage() async {
    final allowed = await PermissionService.ensurePhotosReadPermission(context);
    if (!allowed || !mounted) return;

    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (!mounted || picked == null) return;

    final tempController = _scannerController ?? MobileScannerController();
    final createdTemp = _scannerController == null;
    try {
      final capture = await tempController.analyzeImage(picked.path);
      if (!mounted) return;
      if (capture == null || capture.barcodes.isEmpty) {
        _showSnack('No QR code or barcode detected in that image.');
        return;
      }
      final first = capture.barcodes.first;
      setState(() {
        _scannedValue = first.rawValue;
        _scannedFormat = first.format.name.toUpperCase();
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack('Could not scan image: $e');
    } finally {
      if (createdTemp) {
        await tempController.dispose();
      }
    }
  }

  Future<void> _saveScannedText() async {
    if (_scannedValue == null || _scannedValue!.trim().isEmpty) return;
    final title = _defaultQrName().replaceFirst('QR_', 'ScanCode_');
    final record = await ref
        .read(fileSaveServiceProvider)
        .saveBytes(
          bytes: Uint8List.fromList(utf8.encode(_scannedValue!)),
          title: title,
          extension: 'txt',
          toolName: 'QR & Barcode',
          subFolder: 'QR',
        );
    await ref.read(historyListProvider.notifier).refresh();
    if (!mounted) return;
    _showSnack('Saved "${record.title}.txt" to history.');
  }

  Future<void> _exportQrPng({
    bool saveToGallery = false,
    bool saveToDownloads = false,
  }) async {
    final text = _qrTextController.text.trim();
    if (text.isEmpty) return;
    if (saveToGallery) {
      final allowed = await PermissionService.ensureGalleryWritePermission(
        context,
      );
      if (!allowed || !mounted) return;
    }

    final title = _fileNameController.text.trim().isEmpty
        ? _defaultQrName()
        : _fileNameController.text.trim();

    setState(() => _isBusy = true);
    try {
      final pngBytes = await ref
          .read(qrGeneratorServiceProvider)
          .generateQrPngBytes(
            data: text,
            sizePx: _exportSizePx,
            foregroundColor: _qrColor,
          );
      final fileService = ref.read(fileSaveServiceProvider);
      final record = await fileService.saveBytes(
        bytes: pngBytes,
        title: title,
        extension: 'png',
        toolName: 'QR Generator',
        subFolder: 'QR',
      );
      await ref.read(historyListProvider.notifier).refresh();

      if (saveToGallery) {
        await fileService.saveImageToGallery(bytes: pngBytes, name: title);
      }
      if (saveToDownloads) {
        await fileService.saveToDownloadsOrFiles(
          bytes: pngBytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.png',
        );
      }

      if (!mounted) return;
      _showSnack(
        saveToGallery
            ? 'Saved QR PNG to Photos Gallery & History.'
            : saveToDownloads
            ? 'Exported QR PNG & logged to History.'
            : 'Saved "${record.title}.png" (${AppFormatters.formatBytes(record.sizeBytes)}) to History.',
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack('Failed to generate QR PNG: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _syncStructuredTemplate() {
    setState(() {
      switch (_templateType) {
        case QrTemplateType.textUrl:
          if (_qrTextController.text.isEmpty) {
            _qrTextController.text = 'https://docforge.offline';
          }
        case QrTemplateType.wifi:
          _qrTextController.text = QrGeneratorService.buildWifiPayload(
            ssid: _wifiSsidController.text,
            password: _wifiPassController.text,
            security: _wifiSecurity,
          );
        case QrTemplateType.vCard:
          _qrTextController.text = QrGeneratorService.buildVCardPayload(
            fullName: _vcNameController.text,
            phone: _vcPhoneController.text,
            email: _vcEmailController.text,
          );
        case QrTemplateType.upi:
          _qrTextController.text = QrGeneratorService.buildUpiPaymentUri(
            upiId: _upiIdController.text,
            payeeName: _upiNameController.text,
            amount: _upiAmountController.text,
            note: _upiNoteController.text,
          );
      }
    });
  }

  Future<void> _shareQrPng() async {
    final text = _qrTextController.text.trim();
    if (text.isEmpty) return;
    final title = AppFormatters.sanitizeFileName(
      _fileNameController.text.trim().isEmpty
          ? _defaultQrName()
          : _fileNameController.text.trim(),
    );

    final pngBytes = await ref
        .read(qrGeneratorServiceProvider)
        .generateQrPngBytes(
          data: text,
          sizePx: _exportSizePx,
          foregroundColor: _qrColor,
        );
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(pngBytes, name: '$title.png', mimeType: 'image/png'),
        ],
        text: text,
      ),
    );
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
