/// Centralized named route constants for DocForge Offline.
abstract final class AppRoutes {
  static const String home = '/';
  static const String tools = '/tools';

  // Phase 2
  static const String documentScanner = '/tools/document-scanner';
  static const String idCardMaker = '/tools/id-card-maker';

  // Phase 3
  static const String photoResizer = '/tools/photo-resizer';

  // Phase 4
  static const String imageToPdf = '/tools/image-to-pdf';
  static const String pdfToImage = '/tools/pdf-to-image';
  static const String docToPdf = '/tools/doc-to-pdf';

  // Phase 5
  static const String pdfMerge = '/tools/pdf-merge';
  static const String pdfSplit = '/tools/pdf-split';
  static const String pdfCompress = '/tools/pdf-compress';
  static const String pdfSecurity = '/tools/pdf-security';
  static const String pdfWatermark = '/tools/pdf-watermark';
  static const String pdfESign = '/tools/pdf-esign';

  // Phase 6 & Settings
  static const String offlineOcr = '/tools/offline-ocr';
  static const String appLockSettings = '/settings/app-lock';
  static const String aboutPrivacy = '/settings/about-privacy';

  // Offline Utilities
  static const String batchPhotoCompress = '/tools/batch-photo-compress';
  static const String qrBarcodeTool = '/tools/qr-barcode';
  static const String bgRemover = '/tools/bg-remover';
  static const String passportMaker = '/tools/passport-maker';

  // Phase 8: Advanced PDF Studio
  static const String pdfOrganizer = '/tools/pdf-organizer';
  static const String pdfRedact = '/tools/pdf-redact';
  static const String pdfBooklet = '/tools/pdf-booklet';
  static const String pdfHeaderFooter = '/tools/pdf-header-footer';

  // Phase 10: Privacy, QR/UPI & Expiry Reminders
  static const String exifCleaner = '/tools/exif-cleaner';
  static const String expiryReminders = '/tools/expiry-reminders';

  // Phase 9: PDF Lock/Unlock & 25-Photo Batch Zipper
  static const String batchCompressor = '/tools/batch-compressor';

  // Phase 11: Internet-Guarded Online Tools
  static const String webpagePdf = '/tools/webpage-pdf';
  static const String ocrTranslator = '/tools/ocr-translator';
  static const String officeConverter = '/tools/office-converter';

  // Phase 14: Smart Scan Modes
  static const String searchablePdf = '/tools/searchable-pdf';
  static const String bookSplitMode = '/tools/book-split';
  static const String whiteboardFilter = '/tools/whiteboard-filter';

  // Phase 15: Offline Wi-Fi File Transfer
  static const String wifiTransfer = '/tools/wifi-transfer';

  // Phase 16: Visiting Card & Expense Receipt Scanners
  static const String businessCardScanner = '/tools/business-card';
  static const String expenseTracker = '/tools/expense-tracker';

  // Phase 17: PDF Highlighter & Document Templates
  static const String pdfAnnotator = '/tools/pdf-annotator';
  static const String documentTemplates = '/tools/templates';

  // Phase 18: PDF Compare & Encrypted Backup / Restore
  static const String pdfCompare = '/tools/pdf-compare';
  static const String backupRestore = '/tools/backup-restore';

  // Header & Footer Editor (PDF & Image)
  static const String headerFooterEditor = '/tools/header-footer-editor';

  // PDF to Hindi MS Word (.docx)
  static const String pdfToWord = '/tools/pdf-to-word';
}
