import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/pdf_security_service.dart';

enum PdfSecurityMode { lock, unlock }

/// 100% offline PDF Password Protector & Unlocker screen.
class PdfSecurityScreen extends ConsumerStatefulWidget {
  const PdfSecurityScreen({super.key});

  @override
  ConsumerState<PdfSecurityScreen> createState() => _PdfSecurityScreenState();
}

class _PdfSecurityScreenState extends ConsumerState<PdfSecurityScreen> {
  PdfSecurityMode _mode = PdfSecurityMode.lock;
  PdfEncryptionStrength _strength = PdfEncryptionStrength.aes256;

  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  bool _obscurePassword = true;
  String? _pdfPath;
  Uint8List? _pdfBytes;
  bool _sourceIsLocked = false;

  bool _isProcessing = false;
  String _progressMessage = 'Processing PDF security...';

  Uint8List? _outputPdfBytes;
  HistoryRecord? _savedRecord;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pickPdf() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final path = result?.files.single.path;
      if (path == null || !mounted) return;

      setState(() {
        _isProcessing = true;
        _progressMessage = 'Inspecting PDF encryption status...';
        _outputPdfBytes = null;
        _savedRecord = null;
      });

      final bytes = await File(path).readAsBytes();
      final isLocked = await ref
          .read(pdfSecurityServiceProvider)
          .isPdfLocked(bytes);

      if (!mounted) return;
      final base = p.basenameWithoutExtension(path);
      setState(() {
        _pdfPath = path;
        _pdfBytes = bytes;
        _sourceIsLocked = isLocked;
        _mode = isLocked ? PdfSecurityMode.unlock : PdfSecurityMode.lock;
        _nameController.text = isLocked ? '${base}_unlocked' : '${base}_locked';
        _passwordController.clear();
        _confirmPasswordController.clear();
      });
    } catch (error) {
      if (mounted) _showSnack(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _runSecurityAction() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;

    final pwd = _passwordController.text;
    if (pwd.trim().isEmpty) {
      _showSnack('Please enter a password.', isError: true);
      return;
    }
    if (_mode == PdfSecurityMode.lock &&
        pwd != _confirmPasswordController.text) {
      _showSnack('Passwords do not match.', isError: true);
      return;
    }

    setState(() {
      _isProcessing = true;
      _progressMessage = _mode == PdfSecurityMode.lock
          ? 'Encrypting PDF with ${_strength.label}...'
          : 'Decrypting and saving password-free PDF...';
      _savedRecord = null;
    });

    try {
      final service = ref.read(pdfSecurityServiceProvider);
      final outBytes = _mode == PdfSecurityMode.lock
          ? await service.protectPdf(
              pdfBytes: bytes,
              openPassword: pwd,
              strength: _strength,
            )
          : await service.unlockPdf(
              pdfBytes: bytes,
              currentPassword: pwd,
            );

      final title = _nameController.text.trim().isEmpty
          ? (_mode == PdfSecurityMode.lock ? 'protected_pdf' : 'unlocked_pdf')
          : _nameController.text.trim();

      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: outBytes,
            title: title,
            extension: 'pdf',
            toolName: _mode == PdfSecurityMode.lock
                ? 'PDF Password Lock'
                : 'PDF Password Unlock',
            subFolder: 'ProtectedPDFs',
          );

      ref.invalidate(historyListProvider);
      ref.invalidate(totalStorageBytesProvider);

      if (!mounted) return;
      setState(() {
        _outputPdfBytes = outBytes;
        _savedRecord = record;
      });
      _showSnack(
        _mode == PdfSecurityMode.lock
            ? 'Encrypted & saved ${record.title}.pdf (${AppFormatters.formatBytes(outBytes.length)})'
            : 'Unlocked & saved password-free ${record.title}.pdf',
      );
    } catch (error) {
      if (mounted) _showSnack(error.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _saveToDownloads() async {
    final bytes = _outputPdfBytes;
    if (bytes == null) return;
    final title = _nameController.text.trim().isEmpty
        ? 'pdf_security_output'
        : _nameController.text.trim();
    final res = await ref
        .read(fileSaveServiceProvider)
        .saveToDownloadsOrFiles(
          bytes: bytes,
          fileName: '${AppFormatters.sanitizeFileName(title)}.pdf',
        );
    if (!mounted) return;
    _showSnack(
      res.message ?? (res.success ? 'Exported.' : 'Export cancelled.'),
      isError: !res.success && res.message != null,
    );
  }

  Future<void> _sharePdf() async {
    if (_savedRecord != null) {
      await ref.read(fileSaveServiceProvider).shareFile(_savedRecord!);
      return;
    }
    final bytes = _outputPdfBytes;
    if (bytes == null) return;
    final tempDir = await getTemporaryDirectory();
    final file = File(
      p.join(
        tempDir.path,
        'pdf_sec_${DateTime.now().millisecondsSinceEpoch}.pdf',
      ),
    );
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
  }

  void _showSnack(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Stack(
      children: [
        Scaffold(
          bottomNavigationBar: const AdBannerFooter(),
          appBar: AppBar(title: const Text('Lock / Unlock PDF')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              SegmentedButton<PdfSecurityMode>(
                segments: const [
                  ButtonSegment(
                    value: PdfSecurityMode.lock,
                    icon: Icon(Icons.lock_rounded),
                    label: Text('Lock PDF'),
                  ),
                  ButtonSegment(
                    value: PdfSecurityMode.unlock,
                    icon: Icon(Icons.lock_open_rounded),
                    label: Text('Unlock PDF'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (sel) {
                  setState(() {
                    _mode = sel.first;
                    _outputPdfBytes = null;
                    _savedRecord = null;
                  });
                },
              ),
              const SizedBox(height: 14),

              FilledButton.icon(
                onPressed: _isProcessing ? null : _pickPdf,
                icon: const Icon(Icons.picture_as_pdf_rounded),
                label: Text(_pdfPath == null ? 'Pick Local PDF' : 'Change PDF'),
              ),
              const SizedBox(height: 14),

              if (_pdfPath == null)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 280),
                  child: Card(
                    child: EmptyStateView(
                      icon: Icons.enhanced_encryption_rounded,
                      badgeIcon: Icons.vpn_key_rounded,
                      accentColor: AppColors.securityAmber,
                      title: '100% Offline PDF Encryption',
                      subtitle:
                          'Add AES-256 open password protection to any PDF, or unlock a password-protected PDF cleanly into a permanent password-free copy.',
                      actionLabel: 'Choose PDF',
                      actionIcon: Icons.folder_open_rounded,
                      onAction: _pickPdf,
                    ),
                  ),
                )
              else ...[
                Card(
                  child: ListTile(
                    leading: Icon(
                      _sourceIsLocked
                          ? Icons.lock_rounded
                          : Icons.lock_open_rounded,
                      color: _sourceIsLocked
                          ? AppColors.securityAmber
                          : AppColors.scannerEmerald,
                    ),
                    title: Text(
                      p.basename(_pdfPath!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      _sourceIsLocked
                          ? 'Currently password-protected • Ready to unlock'
                          : 'Unencrypted PDF • Ready to protect with password',
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _passwordController,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: _mode == PdfSecurityMode.lock
                                ? 'Set Open Password'
                                : 'Enter Current PDF Password',
                            prefixIcon: const Icon(Icons.password_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_rounded
                                    : Icons.visibility_off_rounded,
                              ),
                            ),
                          ),
                        ),
                        if (_mode == PdfSecurityMode.lock) ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _confirmPasswordController,
                            obscureText: _obscurePassword,
                            decoration: const InputDecoration(
                              labelText: 'Confirm Password',
                              prefixIcon: Icon(Icons.check_circle_outline),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Encryption Standard',
                            style: theme.textTheme.labelLarge,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final s in PdfEncryptionStrength.values)
                                ChoiceChip(
                                  label: Text(s.label),
                                  selected: _strength == s,
                                  onSelected: (sel) {
                                    if (sel) setState(() => _strength = s);
                                  },
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            labelText: 'Output File Name',
                            prefixIcon: Icon(Icons.edit_rounded),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                FilledButton.icon(
                  onPressed: _isProcessing ? null : _runSecurityAction,
                  icon: Icon(
                    _mode == PdfSecurityMode.lock
                        ? Icons.lock_rounded
                        : Icons.lock_open_rounded,
                  ),
                  label: Text(
                    _mode == PdfSecurityMode.lock
                        ? 'Encrypt & Save Locked PDF'
                        : 'Unlock & Save Password-Free PDF',
                  ),
                ),

                if (_outputPdfBytes != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _saveToDownloads,
                          icon: const Icon(Icons.download_rounded),
                          label: const Text('Downloads'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _sharePdf,
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('Share'),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_savedRecord != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_rounded, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Saved to History: ${_savedRecord!.title}.pdf',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        if (_isProcessing) ProgressOverlay(message: _progressMessage),
      ],
    );
  }
}
