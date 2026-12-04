import 'package:flutter/material.dart';

import '../../../core/router/app_routes.dart';
import '../../../core/theme/app_colors.dart';

/// Categories for organizing offline document and image tools.
enum ToolCategory {
  scanAndId('Scan & Identity', Icons.document_scanner_outlined),
  imageStudio('Image Studio', Icons.photo_size_select_large_outlined),
  converters('Converters', Icons.swap_horiz_rounded),
  pdfToolkit('PDF Toolkit', Icons.picture_as_pdf_outlined),
  security('Security', Icons.lock_outline_rounded),
  onlineTools('Online Tools (Optional)', Icons.public_rounded);

  const ToolCategory(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Metadata descriptor for each tool card and placeholder/feature screen.
class ToolDefinition {
  const ToolDefinition({
    required this.id,
    required this.title,
    required this.shortTitle,
    required this.subtitle,
    required this.category,
    required this.route,
    required this.icon,
    required this.accentColor,
    required this.phase,
    required this.plannedCapabilities,
    this.isReady = false,
  });

  final String id;
  final String title;
  final String shortTitle;
  final String subtitle;
  final ToolCategory category;
  final String route;
  final IconData icon;
  final Color accentColor;
  final int phase;
  final List<String> plannedCapabilities;
  final bool isReady;
}

/// Master registry of all DocForge Offline tools across Phases 2–6.
abstract final class ToolCatalog {
  static const List<ToolDefinition> all = <ToolDefinition>[
    // Phase 2: Scan & Identity
    ToolDefinition(
      id: 'document_scanner',
      title: 'Document Scanner',
      shortTitle: 'Scan Doc',
      subtitle: 'Auto-edge detect, perspective crop & multi-page PDF',
      category: ToolCategory.scanAndId,
      route: AppRoutes.documentScanner,
      icon: Icons.document_scanner_rounded,
      accentColor: AppColors.scannerEmerald,
      phase: 2,
      isReady: true,
      plannedCapabilities: [
        'On-device camera document detection & edge cropping',
        'Image enhancement filters (B&W, Grayscale, High Contrast)',
        'Multi-page scan session export to PDF or images',
        'Automatic SQLite history logging in local storage',
      ],
    ),
    ToolDefinition(
      id: 'id_card_maker',
      title: 'ID Card (Front + Back)',
      shortTitle: 'ID Card',
      subtitle: 'Combine front & back sides into one print-ready page',
      category: ToolCategory.scanAndId,
      route: AppRoutes.idCardMaker,
      icon: Icons.badge_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 2,
      isReady: true,
      plannedCapabilities: [
        'Capture or import front and back card images',
        'Precision aspect-ratio card cropping',
        'Composite single-page A4 PDF & image export',
      ],
    ),

    // Phase 3: Image Studio
    ToolDefinition(
      id: 'photo_resizer',
      title: 'KB / MB Photo Resizer',
      shortTitle: 'Resize KB',
      subtitle: 'Crop & compress images to an exact KB or MB target size',
      category: ToolCategory.imageStudio,
      route: AppRoutes.photoResizer,
      icon: Icons.photo_size_select_large_rounded,
      accentColor: AppColors.imageBlue,
      phase: 3,
      isReady: true,
      plannedCapabilities: [
        'Interactive cropper with passport, ID & custom aspect ratios',
        'Width × Height dimension resizer with aspect-ratio lock',
        'Iterative binary-search compression to hit exact KB/MB target',
        'Format conversion across JPG, PNG, and WebP offline',
      ],
    ),

    // Phase 4: Converters
    ToolDefinition(
      id: 'image_to_pdf',
      title: 'Images to PDF',
      shortTitle: 'Img → PDF',
      subtitle: 'Merge ordered gallery photos into a clean PDF',
      category: ToolCategory.converters,
      route: AppRoutes.imageToPdf,
      icon: Icons.collections_bookmark_rounded,
      accentColor: AppColors.pdfRed,
      phase: 4,
      isReady: true,
      plannedCapabilities: [
        'Multi-image selection & drag-to-reorder pages',
        'Custom page size (A4, Letter, Fit), margins & orientation',
        'Offline PDF generation & instant local preview',
      ],
    ),
    ToolDefinition(
      id: 'pdf_to_image',
      title: 'PDF to Images',
      shortTitle: 'PDF → Img',
      subtitle: 'Render PDF pages offline as high-res PNG or JPG',
      category: ToolCategory.converters,
      route: AppRoutes.pdfToImage,
      icon: Icons.burst_mode_rounded,
      accentColor: AppColors.imageBlue,
      phase: 4,
      isReady: true,
      plannedCapabilities: [
        'Select individual pages or all pages from a local PDF',
        'High-DPI offline rendering to PNG or JPG',
        'Batch save to local history & share sheet',
      ],
    ),
    ToolDefinition(
      id: 'doc_to_pdf',
      title: 'Text / CSV / MD to PDF',
      shortTitle: 'Doc → PDF',
      subtitle: 'Format .txt, .csv tables & .md notes into PDFs',
      category: ToolCategory.converters,
      route: AppRoutes.docToPdf,
      icon: Icons.article_rounded,
      accentColor: AppColors.tealAccent,
      phase: 4,
      isReady: true,
      plannedCapabilities: [
        'Plain text (.txt) formatting with margins & page numbers',
        'CSV (.csv) styled data table rendering with column wrapping',
        'Markdown (.md) parser supporting headings, lists & code blocks',
      ],
    ),

    // Phase 5: PDF Toolkit
    ToolDefinition(
      id: 'pdf_merge',
      title: 'Merge PDFs',
      shortTitle: 'Merge PDF',
      subtitle: 'Combine multiple local PDFs in any custom order',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfMerge,
      icon: Icons.call_merge_rounded,
      accentColor: AppColors.pdfRed,
      phase: 5,
      isReady: true,
      plannedCapabilities: [
        'Pick 2 or more PDF files from device storage',
        'Reorder documents before merging',
        '100% offline assembly & SQLite history logging',
      ],
    ),
    ToolDefinition(
      id: 'pdf_split',
      title: 'Split & Extract PDF',
      shortTitle: 'Split PDF',
      subtitle: 'Extract page ranges or split into separate files',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfSplit,
      icon: Icons.call_split_rounded,
      accentColor: AppColors.pdfRed,
      phase: 5,
      isReady: true,
      plannedCapabilities: [
        'Extract custom page ranges (e.g. 1-3, 5)',
        'Split every page or fixed page chunks into PDFs',
      ],
    ),
    ToolDefinition(
      id: 'pdf_compress',
      title: 'Compress PDF',
      shortTitle: 'Compress',
      subtitle: 'Reduce PDF file size locally with quality control',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfCompress,
      icon: Icons.compress_rounded,
      accentColor: AppColors.warning,
      phase: 5,
      plannedCapabilities: [
        'On-device raster/image optimization presets (Low, Medium, High)',
        'Before vs. after size savings readout',
      ],
    ),
    ToolDefinition(
      id: 'pdf_security',
      title: 'Lock / Unlock PDF',
      shortTitle: 'PDF Lock',
      subtitle: 'AES-256 encrypt or permanently unlock password PDFs',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfSecurity,
      icon: Icons.enhanced_encryption_rounded,
      accentColor: AppColors.securityAmber,
      phase: 9,
      isReady: true,
      plannedCapabilities: [
        'Protect sensitive PDFs with AES-256 open password encryption',
        'Unlock password-protected PDFs into a permanent password-free copy',
      ],
    ),
    ToolDefinition(
      id: 'pdf_watermark',
      title: 'Watermark PDF',
      shortTitle: 'Watermark',
      subtitle: 'Stamp custom text or image watermarks on pages',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfWatermark,
      icon: Icons.branding_watermark_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 5,
      isReady: true,
      plannedCapabilities: [
        'Text or logo watermark with opacity, rotation & tiling',
        'Apply to all pages or selected page ranges',
      ],
    ),
    ToolDefinition(
      id: 'pdf_esign',
      title: 'E-Sign PDF',
      shortTitle: 'E-Sign',
      subtitle: 'Draw offline signatures and place them on any page',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfESign,
      icon: Icons.draw_rounded,
      accentColor: AppColors.tealAccent,
      phase: 5,
      isReady: true,
      plannedCapabilities: [
        'Smooth vector signature pad saved locally on device',
        'Place, resize & flatten signature onto target PDF pages',
      ],
    ),

    // Phase 6: OCR & Security
    ToolDefinition(
      id: 'offline_ocr',
      title: 'Offline OCR (Image → Text)',
      shortTitle: 'OCR Text',
      subtitle: 'Extract editable text on-device via ML Kit',
      category: ToolCategory.imageStudio,
      route: AppRoutes.offlineOcr,
      icon: Icons.text_snippet_rounded,
      accentColor: AppColors.scannerEmerald,
      phase: 6,
      isReady: true,
      plannedCapabilities: [
        '100% on-device text recognition from camera or gallery',
        'Edit, copy, or export extracted text to .txt / .pdf',
      ],
    ),
    ToolDefinition(
      id: 'app_lock',
      title: 'Biometric & PIN App Lock',
      shortTitle: 'App Lock',
      subtitle: 'Protect local documents with Face ID / Fingerprint / PIN',
      category: ToolCategory.security,
      route: AppRoutes.appLockSettings,
      icon: Icons.fingerprint_rounded,
      accentColor: AppColors.securityAmber,
      phase: 6,
      isReady: true,
      plannedCapabilities: [
        'Local PIN setup with salted hash storage',
        'Face ID / Touch ID / Android BiometricPrompt unlock',
        'Automatic lock on app launch and background resume',
      ],
    ),

    // Offline Utilities
    ToolDefinition(
      id: 'batch_photo_compress',
      title: 'Batch Compressor & Zipper',
      shortTitle: 'Batch ZIP',
      subtitle: 'Compress up to 25 photos below KB limit to Files or .zip',
      category: ToolCategory.imageStudio,
      route: AppRoutes.batchCompressor,
      icon: Icons.folder_zip_rounded,
      accentColor: AppColors.imageBlue,
      phase: 9,
      isReady: true,
      plannedCapabilities: [
        'Select up to 25 images sequentially with live progress indicator',
        'Save individually to Gallery/Downloads or export as a single .zip',
      ],
    ),
    ToolDefinition(
      id: 'qr_barcode',
      title: 'Offline QR & Barcode',
      shortTitle: 'QR Tool',
      subtitle: 'Scan QR/Barcodes & generate downloadable QR PNGs',
      category: ToolCategory.scanAndId,
      route: AppRoutes.qrBarcodeTool,
      icon: Icons.qr_code_2_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 6,
      isReady: true,
      plannedCapabilities: [
        'Camera & gallery barcode/QR scanner completely offline',
        'Generate crisp QR code PNGs for text, URLs, Wi-Fi & contacts',
      ],
    ),
    ToolDefinition(
      id: 'bg_remover',
      title: 'Offline BG Remover',
      shortTitle: 'BG Remover',
      subtitle: 'AI background cutout via ONNX + White/Blue/Red/PNG fill',
      category: ToolCategory.imageStudio,
      route: AppRoutes.bgRemover,
      icon: Icons.auto_fix_high_rounded,
      accentColor: AppColors.scannerEmerald,
      phase: 6,
      isReady: true,
      plannedCapabilities: [
        '100% offline ONNX Runtime foreground/background cutout',
        'Replace transparent background with White, Passport Blue, Red, or Custom Color',
      ],
    ),
    ToolDefinition(
      id: 'passport_maker',
      title: 'Passport Sheet & Govt Presets',
      shortTitle: 'Passport A4',
      subtitle: '6/8/12/20 copies on A4 + SSC, UPSC, IBPS & PAN KB sizing',
      category: ToolCategory.scanAndId,
      route: AppRoutes.passportMaker,
      icon: Icons.portrait_rounded,
      accentColor: AppColors.imageBlue,
      phase: 6,
      isReady: true,
      plannedCapabilities: [
        'Indian Govt Exam presets (SSC/UPSC/IBPS 20–50 KB, Sign 10–20 KB, PAN, 4×6)',
        'Printable A4 PDF & 300 DPI JPG sheet generator with cutting guide borders',
      ],
    ),
    ToolDefinition(
      id: 'pdf_organizer',
      title: 'PDF Page Organizer',
      shortTitle: 'Organize PDF',
      subtitle: 'Rotate 90°/180°/270°, delete pages & drag-drop reorder',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfOrganizer,
      icon: Icons.swap_vert_rounded,
      accentColor: AppColors.pdfRed,
      phase: 8,
      isReady: true,
      plannedCapabilities: [
        'Page thumbnail inspector via pdfx',
        'Rotate individual pages, remove unwanted pages & reorder freely',
      ],
    ),
    ToolDefinition(
      id: 'pdf_redact',
      title: 'Sensitive Info Redact',
      shortTitle: 'Redact Info',
      subtitle: 'Permanent blackout boxes for Aadhaar, phone & address',
      category: ToolCategory.security,
      route: AppRoutes.pdfRedact,
      icon: Icons.visibility_off_rounded,
      accentColor: AppColors.securityAmber,
      phase: 8,
      isReady: true,
      plannedCapabilities: [
        'Interactive canvas to draw solid black boxes on images or PDF pages',
        'Flattened permanent PDF/JPG export so hidden text cannot be copied',
      ],
    ),
    ToolDefinition(
      id: 'pdf_booklet',
      title: 'Booklet N-Up Print (2/4-in-1)',
      shortTitle: 'Booklet N-Up',
      subtitle: 'Combine 2 or 4 PDF pages per A4 sheet to save paper',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfBooklet,
      icon: Icons.auto_stories_rounded,
      accentColor: AppColors.pdfRed,
      phase: 8,
      isReady: true,
      plannedCapabilities: [
        '2-in-1 side-by-side & 4-in-1 (2×2) A4 print layouts',
        'Optional hairline borders for cleaner reading',
      ],
    ),
    ToolDefinition(
      id: 'pdf_header_footer',
      title: 'Header, Footer & Page Numbers',
      shortTitle: 'Page Numbers',
      subtitle: 'Stamp custom headers, footers & "Page X of Y" onto PDFs',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfHeaderFooter,
      icon: Icons.format_list_numbered_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 8,
      isReady: true,
      plannedCapabilities: [
        'Custom top & bottom left/center/right text stamps',
        'Automatic "Page X of Y" numbering on every PDF page',
      ],
    ),
    ToolDefinition(
      id: 'exif_cleaner',
      title: 'EXIF Viewer & Privacy Cleaner',
      shortTitle: 'EXIF Cleaner',
      subtitle: 'View GPS, camera & timestamps, then strip in 1 tap',
      category: ToolCategory.security,
      route: AppRoutes.exifCleaner,
      icon: Icons.location_off_rounded,
      accentColor: AppColors.securityAmber,
      phase: 10,
      isReady: true,
      plannedCapabilities: [
        'Inspect GPS coordinates, camera model, lens & capture timestamp',
        '1-tap "Strip Metadata & Save Clean Copy" preserving visual orientation',
      ],
    ),
    ToolDefinition(
      id: 'expiry_reminders',
      title: 'Document Expiry Reminders',
      shortTitle: 'Expiry Alerts',
      subtitle: 'Offline 15-day & 1-day alerts for DL, Insurance, PUC & Passport',
      category: ToolCategory.security,
      route: AppRoutes.expiryReminders,
      icon: Icons.event_available_rounded,
      accentColor: AppColors.scannerEmerald,
      phase: 10,
      isReady: true,
      plannedCapabilities: [
        'Attach expiry dates to saved SQLite documents',
        'Schedule local notifications 15 days and 1 day before expiry',
      ],
    ),

    // Phase 14: Smart Scan Modes (grouped under Scan & Identity)
    ToolDefinition(
      id: 'searchable_pdf',
      title: 'Searchable PDF Maker',
      shortTitle: 'Search PDF',
      subtitle: 'Embed invisible ML Kit OCR text under scans for Ctrl+F & copy',
      category: ToolCategory.scanAndId,
      route: AppRoutes.searchablePdf,
      icon: Icons.manage_search_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 14,
      isReady: true,
      plannedCapabilities: [
        'On-device ML Kit bounding-box text detection per page',
        'Invisible transparent text layer under scan image for search & copy',
      ],
    ),
    ToolDefinition(
      id: 'book_split_mode',
      title: 'Book Split Mode',
      shortTitle: 'Book Split',
      subtitle: 'Slice 2-page open book spreads into Left & Right PDF pages',
      category: ToolCategory.scanAndId,
      route: AppRoutes.bookSplitMode,
      icon: Icons.menu_book_rounded,
      accentColor: AppColors.tealAccent,
      phase: 14,
      isReady: true,
      plannedCapabilities: [
        'Draggable vertical spine divider with Left→Right or Right→Left order',
        'Slices multi-spread captures into crisp individual PDF pages',
      ],
    ),
    ToolDefinition(
      id: 'whiteboard_filter',
      title: 'Whiteboard Anti-Glare',
      shortTitle: 'Whiteboard',
      subtitle: 'Remove glossy glare & turn board photos into crisp docs',
      category: ToolCategory.scanAndId,
      route: AppRoutes.whiteboardFilter,
      icon: Icons.wb_sunny_outlined,
      accentColor: AppColors.imageBlue,
      phase: 14,
      isReady: true,
      plannedCapabilities: [
        'Local illumination normalization & glare suppression',
        'Color Markers or Crisp B&W Ink modes exporting JPG or PDF',
      ],
    ),

    // Phase 15: Offline Local Wi-Fi File Transfer (grouped under Converters)
    ToolDefinition(
      id: 'wifi_transfer',
      title: 'Wi-Fi File Transfer',
      shortTitle: 'Wi-Fi Share',
      subtitle: 'Offline LAN browser transfer & QR between phone and PC',
      category: ToolCategory.converters,
      route: AppRoutes.wifiTransfer,
      icon: Icons.wifi_tethering_rounded,
      accentColor: AppColors.tealAccent,
      phase: 15,
      isReady: true,
      plannedCapabilities: [
        'Embedded local HTTP server with auto port fallback (8080)',
        'Download phone PDFs/Images & upload from PC browser over LAN',
      ],
    ),

    // Phase 16: Visiting Card & Expense Receipt Scanners (grouped under Scan & Identity)
    ToolDefinition(
      id: 'business_card_scanner',
      title: 'Visiting Card Scanner',
      shortTitle: 'Biz Card',
      subtitle: 'Scan business cards → Save to Phone Contacts or .VCF',
      category: ToolCategory.scanAndId,
      route: AppRoutes.businessCardScanner,
      icon: Icons.contact_page_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 16,
      isReady: true,
      plannedCapabilities: [
        'Offline ML Kit OCR + RegEx extraction for Name, Phones, Email, URL & Company',
        'Save directly to Phone Contacts or export .vcf card cleanly',
      ],
    ),
    ToolDefinition(
      id: 'expense_tracker',
      title: 'Receipt & Expense Tracker',
      shortTitle: 'Expenses',
      subtitle: 'Scan bills, track SQLite monthly totals & export PDF/CSV',
      category: ToolCategory.scanAndId,
      route: AppRoutes.expenseTracker,
      icon: Icons.receipt_long_rounded,
      accentColor: AppColors.scannerEmerald,
      phase: 16,
      isReady: true,
      plannedCapabilities: [
        'Auto-extracts merchant, date & total amount from receipts offline',
        'Monthly spend totals + 1-tap PDF & CSV expense report export',
      ],
    ),

    // Phase 17: PDF Highlighter & Instant Document Templates
    ToolDefinition(
      id: 'pdf_annotator',
      title: 'PDF Highlighter & Markup',
      shortTitle: 'Annotate PDF',
      subtitle: 'Draw highlights, pen ink, sticky callouts & erase offline',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfAnnotator,
      icon: Icons.draw_rounded,
      accentColor: AppColors.pdfRed,
      phase: 17,
      isReady: true,
      plannedCapabilities: [
        'Translucent Yellow, Green & Pink highlighters + Fine Pen & Eraser',
        'Draggable sticky text callouts flattened cleanly into a new PDF',
      ],
    ),
    ToolDefinition(
      id: 'document_templates',
      title: 'GST, HRA & Resume Templates',
      shortTitle: 'Templates',
      subtitle: 'Generate GST Tax Invoices, HRA Rent Receipts & ATS Resumes',
      category: ToolCategory.converters,
      route: AppRoutes.documentTemplates,
      icon: Icons.article_outlined,
      accentColor: AppColors.indigoPrimary,
      phase: 17,
      isReady: true,
      plannedCapabilities: [
        'GST Invoice with CGST/SGST/IGST, total in words & signature',
        'HRA Rent Receipt (PAN & stamp box) + ATS-friendly Resume PDF',
      ],
    ),

    // Phase 18: PDF Text Compare & Encrypted Backup / Restore
    ToolDefinition(
      id: 'pdf_compare',
      title: 'Offline PDF Compare',
      shortTitle: 'Compare PDF',
      subtitle: 'Spot added (green) & removed (red) lines across 2 PDFs',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.pdfCompare,
      icon: Icons.compare_rounded,
      accentColor: AppColors.imageBlue,
      phase: 18,
      isReady: true,
      plannedCapabilities: [
        'Offline text extraction per page & Myers/LCS diff highlighting',
        'Downloadable Comparison Summary PDF report',
      ],
    ),
    ToolDefinition(
      id: 'backup_restore',
      title: 'Encrypted Backup & Restore',
      shortTitle: 'Backup Vault',
      subtitle: 'AES-256 encrypted export/restore of SQLite DB & all documents',
      category: ToolCategory.security,
      route: AppRoutes.backupRestore,
      icon: Icons.enhanced_encryption_rounded,
      accentColor: AppColors.securityAmber,
      phase: 18,
      isReady: true,
      plannedCapabilities: [
        'Packs SQLite history, expenses, reminders & saved files in .dfbak',
        'AES-256-GCM + PBKDF2 password protection & cross-device restore',
      ],
    ),

    // Header & Footer Editor & Watermark Remover (PDF & Image)
    ToolDefinition(
      id: 'header_footer_editor',
      title: 'Header & Footer Editor (PDF & Image)',
      shortTitle: 'Margin & Clean',
      subtitle: 'Blank headers/footers, remove watermarks & draw box erasers',
      category: ToolCategory.pdfToolkit,
      route: AppRoutes.headerFooterEditor,
      icon: Icons.vertical_align_center_rounded,
      accentColor: AppColors.pdfRed,
      phase: 19,
      isReady: true,
      plannedCapabilities: [
        'Draggable Top & Bottom margin zone guides (0–25%) with Before/After split',
        'Smart Watermark Blanker + Custom Box Eraser rectangles (#FFFFFF)',
        'Save Clean PDF/JPG/PNG or Direct Export to Hindi Word (.docx)',
      ],
    ),
    ToolDefinition(
      id: 'pdf_to_word',
      title: 'PDF to Hindi Word (.docx)',
      shortTitle: 'PDF → Word',
      subtitle: 'Exact Y-order & 2-col Hindi/English layout lock into .docx',
      category: ToolCategory.converters,
      route: AppRoutes.pdfToWord,
      icon: Icons.description_rounded,
      accentColor: AppColors.imageBlue,
      phase: 20,
      isReady: true,
      plannedCapabilities: [
        'Digital Unicode + ML Kit Devanagari OCR (scans & legacy KrutiDev fonts)',
        'Single Column & 2-Column Exam Paper modes with <w:br w:type="page"/> locks',
        'Bold question/answer stems & tab-aligned (A)(B)(C)(D) options in .docx',
      ],
    ),

    // Phase 11: Internet-Guarded Online Tools
    ToolDefinition(
      id: 'webpage_pdf',
      title: 'Webpage URL to Clean PDF',
      shortTitle: 'Web → PDF',
      subtitle: 'Online • Strip ads/navbars into clean reader PDF',
      category: ToolCategory.onlineTools,
      route: AppRoutes.webpagePdf,
      icon: Icons.article_rounded,
      accentColor: AppColors.imageBlue,
      phase: 11,
      isReady: true,
      plannedCapabilities: [
        'Guarded by requireInternet Connectivity check',
        'Fetches URL via http, cleans HTML via html parser, exports PDF',
      ],
    ),
    ToolDefinition(
      id: 'ocr_translator',
      title: 'OCR Text Translator',
      shortTitle: 'Translate OCR',
      subtitle: 'Online • Translate scanned text (Hindi/English/Regional)',
      category: ToolCategory.onlineTools,
      route: AppRoutes.ocrTranslator,
      icon: Icons.translate_rounded,
      accentColor: AppColors.tealAccent,
      phase: 11,
      isReady: true,
      plannedCapabilities: [
        'Built-in translator + configurable REST API endpoint',
        'Exports Unicode Hindi/Marathi/Tamil/English translations as PDF',
      ],
    ),
    ToolDefinition(
      id: 'office_converter',
      title: 'Office ↔ PDF Converter',
      shortTitle: 'DOCX/XLSX',
      subtitle: 'Online • Convert DOCX/XLSX/PPTX ↔ PDF via API backend',
      category: ToolCategory.onlineTools,
      route: AppRoutes.officeConverter,
      icon: Icons.cloud_sync_rounded,
      accentColor: AppColors.indigoPrimary,
      phase: 11,
      isReady: true,
      plannedCapabilities: [
        'Configurable Gotenberg / CloudConvert / Custom REST API backend',
        'Converts Office files ↔ PDF preserving complex formatting',
      ],
    ),
  ];

  static List<ToolDefinition> get quickActions => <ToolDefinition>[
    all[0], // Document Scanner
    all[1], // ID Card Maker
    all[2], // KB/MB Photo Resizer
    all[3], // Images to PDF
    all[6], // Merge PDF
    all[12], // Offline OCR
  ];

  static ToolDefinition? byRoute(String route) {
    for (final tool in all) {
      if (tool.route == route) return tool;
    }
    return null;
  }
}
