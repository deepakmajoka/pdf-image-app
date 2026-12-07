import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../tools/domain/tool_definition.dart';

/// Settings subpage detailing DocForge Offline's privacy architecture,
/// 100% on-device offline tools vs. opt-in internet-guarded tools, and permissions.
class AboutPrivacyScreen extends StatelessWidget {
  const AboutPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final offlineTools = ToolCatalog.all
        .where((t) => t.isReady && t.category != ToolCategory.onlineTools)
        .toList(growable: false);
    final onlineTools = ToolCatalog.all
        .where((t) => t.isReady && t.category == ToolCategory.onlineTools)
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('About & Privacy'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // 1. Brand Hero Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Image.asset(
                        'assets/branding/splash_logo.png',
                        width: 58,
                        height: 58,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            color: AppColors.indigoPrimary,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            Icons.verified_user_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PDF Scanner, Word & Editor',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Version 1.0.0+1 • Android & iOS Release',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Privacy-first document & photo workbench. Zero telemetry, zero accounts, zero cloud lock-in.',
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
              ),
            ),
            const SizedBox(height: 16),

            // 2. Offline Guarantee Section
            _SectionHeader(
              icon: Icons.verified_user_outlined,
              title: 'Offline Guarantee & Privacy',
              color: AppColors.scannerEmerald,
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    _GuaranteeRow(
                      icon: Icons.analytics_outlined,
                      title: 'Zero Telemetry or Cloud Tracking',
                      subtitle:
                          'No Firebase Analytics, Crashlytics, Mixpanel, ad SDKs, or user accounts are included in this binary.',
                    ),
                    Divider(height: 20),
                    _GuaranteeRow(
                      icon: Icons.storage_rounded,
                      title: '100% Local SQLite & Document Vault',
                      subtitle:
                          'Recent history, expiry reminders, and generated outputs stay inside your device storage (with optional Phone Gallery / Downloads export controlled by you).',
                    ),
                    Divider(height: 20),
                    _GuaranteeRow(
                      icon: Icons.memory_rounded,
                      title: 'On-Device AI Models (ML Kit & ONNX)',
                      subtitle:
                          'Text OCR, document corner scanning, barcode scanning, and photo background removal execute strictly on your device CPU/NPU.',
                    ),
                    Divider(height: 20),
                    _GuaranteeRow(
                      icon: Icons.fingerprint_rounded,
                      title: 'Hardware Biometric & PDF Security',
                      subtitle:
                          'App Lock relies on Android BiometricPrompt / Keystore and iOS Face ID / Touch ID. PDF passwords use local AES-256/128 encryption.',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),

            // 3. 100% Offline Tools List
            _SectionHeader(
              icon: Icons.airplanemode_active_rounded,
              title: '100% Offline On-Device Tools (${offlineTools.length})',
              color: AppColors.scannerEmerald,
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'These tools work completely offline — even in Airplane Mode — and never transmit files or metadata over the network:',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.72),
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < offlineTools.length; i++) ...[
                    _ToolModeTile(
                      tool: offlineTools[i],
                      badgeLabel: '100% OFFLINE',
                      badgeColor: AppColors.scannerEmerald,
                    ),
                    if (i < offlineTools.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // 4. Optional Internet Tools Section
            _SectionHeader(
              icon: Icons.public_rounded,
              title: 'Optional Internet-Guarded Tools (${onlineTools.length})',
              color: AppColors.securityAmber,
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'These Phase 11 tools are opt-in and protected by requireInternet(). They stay idle until you explicitly open them and tap an action while Wi-Fi or Mobile Data is enabled:',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.72),
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < onlineTools.length; i++) ...[
                    _ToolModeTile(
                      tool: onlineTools[i],
                      badgeLabel: 'OPT-IN ONLINE',
                      badgeColor: AppColors.securityAmber,
                      extraNote: _onlineReason(onlineTools[i].id),
                    ),
                    if (i < onlineTools.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),

            // 5. Permissions Transparency Card
            _SectionHeader(
              icon: Icons.admin_panel_settings_outlined,
              title: 'Why Permissions Are Requested',
              color: colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    _PermissionRow(
                      label: 'Camera',
                      reason:
                          'Used on-demand for Document Scanner, ID Card capture, Offline OCR, and QR/Barcode scanning.',
                    ),
                    SizedBox(height: 10),
                    _PermissionRow(
                      label: 'Photos / Storage',
                      reason:
                          'Lets you pick images/PDFs locally and optionally mirror exported images to your Phone Gallery.',
                    ),
                    SizedBox(height: 10),
                    _PermissionRow(
                      label: 'Biometrics / Device PIN',
                      reason:
                          'Powers optional App Lock via native OS authentication prompts.',
                    ),
                    SizedBox(height: 10),
                    _PermissionRow(
                      label: 'Local Notifications',
                      reason:
                          'Triggers offline 15-day & 1-day document expiry alerts you schedule yourself.',
                    ),
                    SizedBox(height: 10),
                    _PermissionRow(
                      label: 'Network (Optional)',
                      reason:
                          'Strictly reserved for user-triggered Phase 11 Online Tools (Webpage to PDF, Translator, Office API).',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  static String _onlineReason(String id) {
    return switch (id) {
      'webpage_pdf' =>
        'Fetches only the public URL you paste when converting an article to PDF.',
      'ocr_translator' =>
        'Sends text only when you tap Translate via Google Translate or your own LibreTranslate/REST endpoint.',
      'office_converter' =>
        'Sends DOCX/XLSX/PPTX only to the Gotenberg, CloudConvert, or custom REST endpoint you configure.',
      _ => 'Requires active internet only when explicitly triggered.',
    };
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.color,
  });

  final IconData icon;
  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

class _GuaranteeRow extends StatelessWidget {
  const _GuaranteeRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: AppColors.scannerEmerald.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: AppColors.scannerEmerald),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ToolModeTile extends StatelessWidget {
  const _ToolModeTile({
    required this.tool,
    required this.badgeLabel,
    required this.badgeColor,
    this.extraNote,
  });

  final ToolDefinition tool;
  final String badgeLabel;
  final Color badgeColor;
  final String? extraNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ListTile(
      dense: true,
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: tool.accentColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(tool.icon, size: 20, color: tool.accentColor),
      ),
      title: Text(
        tool.title,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        extraNote ?? tool.subtitle,
        style: theme.textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: 0.7),
        ),
      ),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
        ),
        child: Text(
          badgeLabel,
          style: theme.textTheme.labelSmall?.copyWith(
            color: badgeColor,
            fontWeight: FontWeight.w800,
            fontSize: 10,
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.label, required this.reason});

  final String label;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return RichText(
      text: TextSpan(
        style: theme.textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurface.withValues(alpha: 0.78),
          height: 1.4,
        ),
        children: [
          TextSpan(
            text: '$label: ',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: colorScheme.onSurface,
            ),
          ),
          TextSpan(text: reason),
        ],
      ),
    );
  }
}
