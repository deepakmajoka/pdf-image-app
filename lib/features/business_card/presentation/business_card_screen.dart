import 'dart:convert';
import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/history_db.dart';
import '../../../core/services/file_save_service.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/ad_banner_footer.dart';
import '../../../core/widgets/progress_overlay.dart';
import '../../home/providers/history_provider.dart';
import '../services/business_card_service.dart';

/// Scans or picks a business card image offline, extracts contact fields via
/// ML Kit OCR + RegEx heuristics, lets the user edit, and saves to Phone Contacts or `.vcf`.
class BusinessCardScreen extends ConsumerStatefulWidget {
  const BusinessCardScreen({super.key});

  @override
  ConsumerState<BusinessCardScreen> createState() => _BusinessCardScreenState();
}

class _BusinessCardScreenState extends ConsumerState<BusinessCardScreen> {
  final ImagePicker _picker = ImagePicker();
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _phonesController = TextEditingController();
  final _emailController = TextEditingController();
  final _websiteController = TextEditingController();
  final _companyController = TextEditingController();
  final _jobTitleController = TextEditingController();

  File? _cardImage;
  String _rawOcrText = '';
  HistoryRecord? _savedVcfRecord;
  bool _isBusy = false;
  String _busyMessage = 'Extracting contact details...';

  @override
  void dispose() {
    _nameController.dispose();
    _phonesController.dispose();
    _emailController.dispose();
    _websiteController.dispose();
    _companyController.dispose();
    _jobTitleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      bottomNavigationBar: const AdBannerFooter(),
      appBar: AppBar(title: const Text('Visiting Card Scanner')),
      body: SafeArea(
        child: Stack(
          children: [
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.contact_page_rounded,
                                  color: AppColors.indigoPrimary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Scan or Pick Business Card',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Extracts Name, Phone Numbers, Email, Website, and Company 100% offline using on-device ML Kit OCR.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.72,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  onPressed: _isBusy ? null : _scanWithScanner,
                                  icon: const Icon(
                                    Icons.document_scanner_rounded,
                                  ),
                                  label: const Text('Scan Card'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _isBusy ? null : _captureCamera,
                                  icon: const Icon(Icons.photo_camera_outlined),
                                  label: const Text('Camera'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _isBusy ? null : _pickGallery,
                                  icon: const Icon(Icons.photo_library_outlined),
                                  label: const Text('Gallery'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_cardImage != null) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 190),
                          child: Container(
                            color: Colors.black12,
                            child: Image.file(
                              _cardImage!,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Contact Details (Editable)',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _nameController,
                              decoration: const InputDecoration(
                                labelText: 'Full Name',
                                prefixIcon: Icon(Icons.person_outline_rounded),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _phonesController,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Phone Number(s) (comma-separated)',
                                prefixIcon: Icon(Icons.phone_outlined),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _emailController,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                labelText: 'Email Address',
                                prefixIcon: Icon(Icons.email_outlined),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _websiteController,
                              keyboardType: TextInputType.url,
                              decoration: const InputDecoration(
                                labelText: 'Website',
                                prefixIcon: Icon(Icons.language_rounded),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _companyController,
                              decoration: const InputDecoration(
                                labelText: 'Company / Organization',
                                prefixIcon: Icon(Icons.business_outlined),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: _jobTitleController,
                              decoration: const InputDecoration(
                                labelText: 'Job Title (Optional)',
                                prefixIcon: Icon(Icons.work_outline_rounded),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _isBusy ? null : _saveToPhoneContacts,
                                icon: const Icon(Icons.person_add_alt_1_rounded),
                                label: const Text('Save to Phone Contacts'),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _isBusy ? null : _saveVcfFile,
                                icon: const Icon(Icons.contact_mail_outlined),
                                label: const Text('Save as vCard (.vcf)'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_savedVcfRecord != null) ...[
                      const SizedBox(height: 12),
                      Card(
                        color: AppColors.scannerEmerald.withValues(alpha: 0.08),
                        child: ListTile(
                          leading: const Icon(
                            Icons.check_circle_rounded,
                            color: AppColors.scannerEmerald,
                          ),
                          title: Text('${_savedVcfRecord!.title}.vcf saved'),
                          subtitle: const Text('Saved to History & offline storage'),
                          trailing: IconButton(
                            tooltip: 'Share vCard',
                            icon: const Icon(Icons.share_rounded),
                            onPressed: () => ref
                                .read(fileSaveServiceProvider)
                                .shareFile(_savedVcfRecord!),
                          ),
                        ),
                      ),
                    ],
                    if (_rawOcrText.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      ExpansionTile(
                        title: const Text('Raw OCR Text'),
                        children: [
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: SelectableText(
                              _rawOcrText,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (_isBusy) ProgressOverlay(message: _busyMessage),
          ],
        ),
      ),
    );
  }

  Future<void> _scanWithScanner() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final res = await CunningDocumentScanner.scanDocuments(
        noOfPages: 1,
        scannerSource: ScannerSource.cameraAndGallery,
        output: ScanOutput.images,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (res == null || res.images.isEmpty) return;
      await _processImage(File(res.images.first));
    } catch (e) {
      if (!mounted) return;
      final handled = await PermissionService.handleCameraError(context, e);
      if (!handled && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Scan failed: $e')));
      }
    }
  }

  Future<void> _captureCamera() async {
    final granted = await PermissionService.ensureCameraPermission(context);
    if (!granted || !mounted) return;
    try {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      if (picked == null) return;
      await _processImage(File(picked.path));
    } catch (e) {
      if (!mounted) return;
      await PermissionService.handleCameraError(context, e);
    }
  }

  Future<void> _pickGallery() async {
    final granted = await PermissionService.ensurePhotosReadPermission(context);
    if (!granted || !mounted) return;
    final picked = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 95,
    );
    if (picked == null) return;
    await _processImage(File(picked.path));
  }

  Future<void> _processImage(File file) async {
    setState(() {
      _cardImage = file;
      _savedVcfRecord = null;
      _isBusy = true;
      _busyMessage = 'Running offline OCR & parsing card fields...';
    });

    try {
      final parsed = await ref
          .read(businessCardServiceProvider)
          .scanAndParseCard(file);
      if (!mounted) return;
      setState(() {
        _nameController.text = parsed.name;
        _phonesController.text = parsed.phones.join(', ');
        _emailController.text = parsed.email;
        _websiteController.text = parsed.website;
        _companyController.text = parsed.company;
        _jobTitleController.text = parsed.jobTitle;
        _rawOcrText = parsed.rawText;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('OCR failed: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Contact? _buildValidatedContact() {
    final fullName = _nameController.text.trim();
    final company = _companyController.text.trim();
    final phones = _phonesController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    if (fullName.isEmpty && company.isEmpty && phones.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter at least a Name, Company, or Phone Number.'),
        ),
      );
      return null;
    }

    return ref.read(businessCardServiceProvider).buildContact(
          fullName: fullName,
          phones: phones,
          email: _emailController.text,
          website: _websiteController.text,
          company: company,
          jobTitle: _jobTitleController.text,
        );
  }

  Future<void> _saveToPhoneContacts() async {
    final contact = _buildValidatedContact();
    if (contact == null) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Saving to phone address book...';
    });

    try {
      await ref.read(businessCardServiceProvider).saveToPhoneContacts(contact);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved contact directly to Phone Contacts!'),
        ),
      );
    } on ContactPermissionException catch (e) {
      if (!mounted) return;
      if (e.isPermanent) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Contacts Permission Required'),
            content: Text(e.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  FlutterContacts.permissions.openSettings();
                },
                child: const Text('Open App Settings'),
              ),
            ],
          ),
        );
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not save contact: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveVcfFile() async {
    final contact = _buildValidatedContact();
    if (contact == null) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Generating .vcf vCard...';
    });

    try {
      final vcf = ref
          .read(businessCardServiceProvider)
          .exportVCardString(contact);
      final titleBase = _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : (_companyController.text.trim().isNotEmpty
                ? _companyController.text.trim()
                : 'BusinessCard');
      final record = await ref
          .read(fileSaveServiceProvider)
          .saveBytes(
            bytes: utf8.encode(vcf),
            title: titleBase,
            extension: 'vcf',
            toolName: 'Visiting Card Scanner',
            subFolder: 'Contacts',
          );
      ref.invalidate(historyListProvider);
      if (!mounted) return;
      setState(() => _savedVcfRecord = record);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Saved ${record.title}.vcf')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not export .vcf: $e')));
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }
}
