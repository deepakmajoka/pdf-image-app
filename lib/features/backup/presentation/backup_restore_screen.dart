import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/export_settings_provider.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../../reminders/services/expiry_reminder_service.dart';
import '../../settings/providers/app_lock_provider.dart';
import '../services/backup_service.dart';

/// 100% Offline AES-256-GCM Password-Encrypted Full App Backup & Restore UI.
class BackupRestoreScreen extends ConsumerStatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  final _exportPassCtrl = TextEditingController();
  final _exportConfirmCtrl = TextEditingController();
  final _restorePassCtrl = TextEditingController();

  bool _obscureExport = true;
  bool _obscureRestore = true;
  BackupInventorySummary? _inventory;
  String? _selectedBackupPath;
  String? _selectedBackupName;
  BackupRestoreResult? _lastRestore;
  bool _isBusy = false;
  String _busyMessage = 'Encrypting archive...';

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadInventory);
  }

  @override
  void dispose() {
    _exportPassCtrl.dispose();
    _exportConfirmCtrl.dispose();
    _restorePassCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInventory() async {
    try {
      final inv = await ref.read(backupServiceProvider).loadInventory();
      if (!mounted) return;
      setState(() => _inventory = inv);
    } catch (_) {
      // Ignore path errors in unit tests without mocked path_provider
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Encrypted Backup & Restore')),
      body: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                // Inventory & Security Hero Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: AppColors.indigoPrimary.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.enhanced_encryption_rounded,
                                color: AppColors.indigoPrimary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'AES-256 Encrypted Vault (.dfbak)',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    'PBKDF2 key stretching • 100% offline • Zero cloud servers',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.72,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (_inventory != null) ...[
                          const Divider(height: 20),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              _StatChip(
                                label: '${_inventory!.localFilesCount} Files',
                              ),
                              _StatChip(
                                label:
                                    '${_inventory!.historyCount} History Rows',
                              ),
                              _StatChip(
                                label: '${_inventory!.expenseCount} Expenses',
                              ),
                              _StatChip(
                                label:
                                    '${_inventory!.reminderCount} Reminders',
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Export Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '1. Export Encrypted Backup',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Packs all saved PDFs/Images, signatures, expenses, reminders, and SQLite history into one password-locked `.dfbak` archive.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _exportPassCtrl,
                          obscureText: _obscureExport,
                          decoration: InputDecoration(
                            labelText: 'Backup Password (min 4 chars)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscureExport = !_obscureExport,
                              ),
                              icon: Icon(
                                _obscureExport
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _exportConfirmCtrl,
                          obscureText: _obscureExport,
                          decoration: const InputDecoration(
                            labelText: 'Confirm Password',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _exportBackup(shareSheet: false),
                          icon: const Icon(Icons.download_rounded),
                          label: const Text(
                            'Encrypt & Save to Downloads / Files',
                          ),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _exportBackup(shareSheet: true),
                          icon: const Icon(Icons.share_rounded),
                          label: const Text('Encrypt & Share (.dfbak)'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Restore Card
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '2. Restore From Offline Backup',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Pick a `.dfbak` backup from another device or Downloads and enter the password used when exporting.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: _isBusy ? null : _pickBackupFile,
                          icon: const Icon(Icons.folder_open_rounded),
                          label: Text(
                            _selectedBackupName ?? 'Select .dfbak Backup File',
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _restorePassCtrl,
                          obscureText: _obscureRestore,
                          decoration: InputDecoration(
                            labelText: 'Backup Password',
                            border: const OutlineInputBorder(),
                            isDense: true,
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscureRestore = !_obscureRestore,
                              ),
                              icon: Icon(
                                _obscureRestore
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.tonalIcon(
                          onPressed: (_selectedBackupPath != null && !_isBusy)
                              ? _restoreBackup
                              : null,
                          icon: const Icon(Icons.restore_page_rounded),
                          label: const Text('Decrypt & Restore Offline'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_lastRestore != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    color: AppColors.scannerEmerald.withValues(alpha: 0.1),
                    child: ListTile(
                      leading: const Icon(
                        Icons.verified_rounded,
                        color: AppColors.scannerEmerald,
                      ),
                      title: const Text('Backup Restored Successfully'),
                      subtitle: Text(
                        'Restored ${_lastRestore!.restoredFilesCount} files, ${_lastRestore!.historyCount} history entries, ${_lastRestore!.expenseCount} expenses & ${_lastRestore!.reminderCount} reminders.',
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (_isBusy) ProgressOverlay(message: _busyMessage),
          ],
        ),
      ),
    );
  }

  Future<void> _exportBackup({required bool shareSheet}) async {
    final pass = _exportPassCtrl.text;
    final confirm = _exportConfirmCtrl.text;
    if (pass.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a password of at least 4 characters.'),
        ),
      );
      return;
    }
    if (pass != confirm) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passwords do not match.')),
      );
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Zipping & encrypting vault (AES-256-GCM)...';
    });

    try {
      final res = await ref
          .read(backupServiceProvider)
          .createEncryptedBackup(password: pass);
      if (!mounted) return;

      if (shareSheet) {
        final tmp = await getTemporaryDirectory();
        final outFile = File(p.join(tmp.path, res.suggestedFileName));
        await outFile.writeAsBytes(res.encryptedBytes, flush: true);
        if (!mounted) return;
        setState(() => _isBusy = false);
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(outFile.path)],
            text:
                'PDF Scanner Encrypted Backup (${AppFormatters.formatBytes(res.encryptedBytes.length)})',
          ),
        );
      } else {
        final saveRes = await ref
            .read(fileSaveServiceProvider)
            .saveToDownloadsOrFiles(
              bytes: res.encryptedBytes,
              fileName: res.suggestedFileName,
            );
        if (!mounted) return;
        setState(() => _isBusy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saveRes.message ??
                  (saveRes.success
                      ? 'Saved encrypted backup (${AppFormatters.formatBytes(res.encryptedBytes.length)})'
                      : 'Canceled'),
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    }
  }

  Future<void> _pickBackupFile() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    if (res == null || res.files.single.path == null || !mounted) return;
    setState(() {
      _selectedBackupPath = res.files.single.path!;
      _selectedBackupName = p.basename(res.files.single.path!);
    });
  }

  Future<void> _restoreBackup() async {
    final path = _selectedBackupPath;
    final pass = _restorePassCtrl.text;
    if (path == null) return;
    if (pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the backup password.')),
      );
      return;
    }

    setState(() {
      _isBusy = true;
      _busyMessage = 'Decrypting & restoring database + files...';
    });

    try {
      final bytes = await File(path).readAsBytes();
      final result = await ref
          .read(backupServiceProvider)
          .restoreEncryptedBackup(encryptedBytes: bytes, password: pass);

      // Refresh app-wide Riverpod state cleanly after restore
      ref.invalidate(historyListProvider);
      ref.invalidate(appLockProvider);
      ref.invalidate(exportSettingsProvider);
      ref.invalidate(expiryRemindersListProvider);
      ref.invalidate(themeModeProvider);
      await _loadInventory();

      if (!mounted) return;
      setState(() {
        _lastRestore = result;
        _isBusy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Backup decrypted & restored cleanly!')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    }
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}
