import 'package:flutter/material.dart';

import '../../features/batch_compressor/presentation/batch_compressor_screen.dart';
import '../../features/backup/presentation/backup_restore_screen.dart';
import '../../features/bg_remover/presentation/bg_remover_screen.dart';
import '../../features/business_card/presentation/business_card_screen.dart';
import '../../features/converters/presentation/doc_to_pdf_screen.dart';
import '../../features/converters/presentation/image_to_pdf_screen.dart';
import '../../features/converters/presentation/pdf_to_image_screen.dart';
import '../../features/exif_cleaner/presentation/exif_cleaner_screen.dart';
import '../../features/expense_scanner/presentation/expense_tracker_screen.dart';
import '../../features/header_footer_editor/presentation/header_footer_editor_screen.dart';
import '../../features/home/presentation/main_shell_screen.dart';
import '../../features/pdf_to_word/presentation/pdf_to_word_screen.dart';
import '../../features/id_card/presentation/id_card_maker_screen.dart';
import '../../features/ocr/presentation/offline_ocr_screen.dart';
import '../../features/online_tools/presentation/ocr_translator_screen.dart';
import '../../features/online_tools/presentation/office_converter_screen.dart';
import '../../features/online_tools/presentation/webpage_pdf_screen.dart';
import '../../features/passport_maker/presentation/passport_maker_screen.dart';
import '../../features/pdf_advanced/presentation/booklet_nup_screen.dart';
import '../../features/pdf_advanced/presentation/pdf_header_footer_screen.dart';
import '../../features/pdf_advanced/presentation/pdf_organizer_screen.dart';
import '../../features/pdf_advanced/presentation/sensitive_redact_screen.dart';
import '../../features/pdf_annotator/presentation/pdf_annotator_screen.dart';
import '../../features/pdf_compare/presentation/pdf_compare_screen.dart';
import '../../features/pdf_security/presentation/pdf_security_screen.dart';
import '../../features/pdf_toolkit/presentation/pdf_merge_screen.dart';
import '../../features/pdf_toolkit/presentation/pdf_sign_watermark_screen.dart';
import '../../features/pdf_toolkit/presentation/pdf_split_screen.dart';
import '../../features/photo_resizer/presentation/batch_photo_compressor_screen.dart';
import '../../features/photo_resizer/presentation/photo_resizer_screen.dart';
import '../../features/qr_tool/presentation/qr_barcode_screen.dart';
import '../../features/reminders/presentation/expiry_reminders_screen.dart';
import '../../features/scanner/presentation/document_scanner_screen.dart';
import '../../features/settings/presentation/about_privacy_screen.dart';
import '../../features/settings/presentation/app_lock_settings_screen.dart';
import '../../features/smart_scan_modes/presentation/book_split_screen.dart';
import '../../features/smart_scan_modes/presentation/searchable_pdf_screen.dart';
import '../../features/smart_scan_modes/presentation/whiteboard_filter_screen.dart';
import '../../features/templates/presentation/templates_hub_screen.dart';
import '../../features/tools/domain/tool_definition.dart';
import '../../features/tools/presentation/tool_placeholder_screen.dart';
import '../../features/tools/presentation/tools_screen.dart';
import '../../features/wifi_transfer/presentation/wifi_transfer_screen.dart';
import 'app_routes.dart';

/// Centralized route generator for DocForge Offline.
abstract final class AppRouter {
  static Route<dynamic> onGenerateRoute(RouteSettings settings) {
    final routeName = settings.name ?? AppRoutes.home;

    switch (routeName) {
      case AppRoutes.home:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const MainShellScreen(),
        );
      case AppRoutes.tools:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ToolsScreen(),
        );
      case AppRoutes.documentScanner:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const DocumentScannerScreen(),
        );
      case AppRoutes.idCardMaker:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const IdCardMakerScreen(),
        );
      case AppRoutes.photoResizer:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PhotoResizerScreen(),
        );
      case AppRoutes.imageToPdf:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ImageToPdfScreen(),
        );
      case AppRoutes.pdfToImage:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfToImageScreen(),
        );
      case AppRoutes.docToPdf:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const DocToPdfScreen(),
        );
      case AppRoutes.pdfMerge:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfMergeScreen(),
        );
      case AppRoutes.pdfSplit:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfSplitScreen(),
        );
      case AppRoutes.pdfSecurity:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfSecurityScreen(),
        );
      case AppRoutes.pdfWatermark:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) =>
              const PdfSignWatermarkScreen(initialTab: PdfOverlayTab.watermark),
        );
      case AppRoutes.pdfESign:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) =>
              const PdfSignWatermarkScreen(initialTab: PdfOverlayTab.eSign),
        );
      case AppRoutes.offlineOcr:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const OfflineOcrScreen(),
        );
      case AppRoutes.appLockSettings:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AppLockSettingsScreen(),
        );
      case AppRoutes.aboutPrivacy:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const AboutPrivacyScreen(),
        );
      case AppRoutes.batchPhotoCompress:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BatchPhotoCompressorScreen(),
        );
      case AppRoutes.qrBarcodeTool:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const QrBarcodeScreen(),
        );
      case AppRoutes.bgRemover:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BgRemoverScreen(),
        );
      case AppRoutes.passportMaker:
        final seedPath = settings.arguments is String
            ? settings.arguments as String
            : null;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => PassportMakerScreen(initialImagePath: seedPath),
        );
      case AppRoutes.pdfOrganizer:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfOrganizerScreen(),
        );
      case AppRoutes.pdfRedact:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const SensitiveRedactScreen(),
        );
      case AppRoutes.pdfBooklet:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BookletNupScreen(),
        );
      case AppRoutes.pdfHeaderFooter:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfHeaderFooterScreen(),
        );
      case AppRoutes.exifCleaner:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ExifCleanerScreen(),
        );
      case AppRoutes.expiryReminders:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ExpiryRemindersScreen(),
        );
      case AppRoutes.batchCompressor:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BatchCompressorScreen(),
        );
      case AppRoutes.webpagePdf:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const WebpagePdfScreen(),
        );
      case AppRoutes.ocrTranslator:
        final ocrSeed = settings.arguments is String
            ? settings.arguments as String
            : null;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => OcrTranslatorScreen(initialSourceText: ocrSeed),
        );
      case AppRoutes.officeConverter:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const OfficeConverterScreen(),
        );
      case AppRoutes.searchablePdf:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const SearchablePdfScreen(),
        );
      case AppRoutes.bookSplitMode:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BookSplitScreen(),
        );
      case AppRoutes.whiteboardFilter:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const WhiteboardFilterScreen(),
        );
      case AppRoutes.wifiTransfer:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const WifiTransferScreen(),
        );
      case AppRoutes.businessCardScanner:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BusinessCardScreen(),
        );
      case AppRoutes.expenseTracker:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const ExpenseTrackerScreen(),
        );
      case AppRoutes.pdfAnnotator:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfAnnotatorScreen(),
        );
      case AppRoutes.documentTemplates:
        final initialTab = settings.arguments is int
            ? settings.arguments as int
            : 0;
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => TemplatesHubScreen(initialTab: initialTab),
        );
      case AppRoutes.pdfCompare:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfCompareScreen(),
        );
      case AppRoutes.backupRestore:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const BackupRestoreScreen(),
        );
      case AppRoutes.headerFooterEditor:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const HeaderFooterEditorScreen(),
        );
      case AppRoutes.pdfToWord:
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const PdfToWordScreen(),
        );
      default:
        final tool = ToolCatalog.byRoute(routeName);
        if (tool != null) {
          return MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => ToolPlaceholderScreen(tool: tool),
          );
        }
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const MainShellScreen(),
        );
    }
  }
}
