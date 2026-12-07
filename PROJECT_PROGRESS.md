# PROJECT_PROGRESS.md — PDF Scanner, Word & Editor

**App Name:** PDF Scanner, Word & Editor (Launcher Short Label: `PDF Scanner`)  
**Platform:** Cross-Platform Flutter (Android & iOS)  
**Constraint:** Offline-First Core (Phases 1–10 100% on-device; Phase 11 online tools strictly opt-in & internet-guarded)  
**Current Status:** Release Ready (Android & iOS — All 11 Phases + Production Hardening + R8 ProGuard + App Icons & Native Splash Verified)

---

## Architecture Overview

### State Management & Architecture
- **Pattern:** Feature-First Clean Architecture (`lib/core/`, `lib/features/`) with `flutter_riverpod` (v3.3.2 `NotifierProvider`, `AsyncNotifierProvider`, `FutureProvider`, `Provider`)
- **Providers / Controllers:**
  - `themeModeProvider` (`lib/core/theme/theme_provider.dart`) — manages `ThemeMode` (system / light / dark)
  - `historyDbProvider` (`lib/core/database/history_db.dart`) — singleton SQLite helper lifecycle
  - `fileSaveServiceProvider` (`lib/core/services/file_save_service.dart`) — local file storage (`saveBytes`, `saveFile`, zero-RAM `saveStreamedFile` / `moveTempFileToOutput` via `rename` / `Stream.pipe`) + SQLite logging + open/share/rename/delete actions
  - `historySearchProvider` (`lib/features/home/providers/history_provider.dart`) — live search query filter
  - `historyFilterProvider` (`lib/features/home/providers/history_provider.dart`) — file-type filter (`all`, `pdf`, `image`, `txt`)
  - `historyListProvider` (`lib/features/home/providers/history_provider.dart`) — reactive list of `HistoryRecord` entries
  - `totalStorageBytesProvider` (`lib/features/home/providers/history_provider.dart`) — aggregate local output storage bytes
  - `documentScannerServiceProvider` (`lib/features/scanner/services/document_scanner_service.dart`) — native offline scanning, gallery import, cropping, JPG encoding, and merged PDF generation
  - `idCardPdfServiceProvider` (`lib/features/id_card/services/id_card_pdf_service.dart`) — single A4 portrait Front+Back PDF layout builder
  - `photoResizerServiceProvider` (`lib/features/photo_resizer/services/photo_resizer_service.dart`) — image crop presets, custom dimension resize, binary-search JPEG quality & 10% step resolution scaler
  - `imageToPdfServiceProvider` (`lib/features/converters/services/image_to_pdf_service.dart`) — multi-image PDF generator with page size, margin, and orientation options
  - `pdfToImageServiceProvider` (`lib/features/converters/services/pdf_to_image_service.dart`) — sequential `pdfx` high-DPI (200–300 DPI) PDF page renderer
  - `docToPdfServiceProvider` (`lib/features/converters/services/doc_to_pdf_service.dart`) — `.txt`, `.md`, and `.csv` parser & multi-page PDF formatter
  - `pdfToolkitServiceProvider` (`lib/features/pdf_toolkit/services/pdf_toolkit_service.dart`) — offline PDF Merge, Split/Extract, Diagonal Watermark, and E-Signature PDF composer
  - `signatureStorageServiceProvider` (`lib/features/pdf_toolkit/services/signature_storage_service.dart`) — local reusable transparent PNG signature storage in `DocForgeSignatures/`
  - `offlineOcrServiceProvider` (`lib/features/ocr/services/offline_ocr_service.dart`) — 100% on-device ML Kit text recognition service
  - `appLockServiceProvider` (`lib/features/settings/services/app_lock_service.dart`) — `local_auth` Biometric / Device PIN service & SQLite settings persistence
  - `appLockProvider` (`lib/features/settings/providers/app_lock_provider.dart`) — manages launch lock state (`AppLockGate`) and toggle preference
  - `batchPhotoCompressorServiceProvider` (`lib/features/photo_resizer/services/batch_photo_compressor_service.dart`) — sequential multi-image compression below a target KB/MB size with folder or ZIP export
  - `qrGeneratorServiceProvider` (`lib/features/qr_tool/services/qr_generator_service.dart`) — offline QR PNG image renderer using `qr_flutter` (`QrPainter`) + `dart:ui`
  - `bgRemoverServiceProvider` (`lib/features/bg_remover/services/bg_remover_service.dart`) — offline ONNX Runtime cutout (`image_background_remover`) & solid-color/transparent PNG compositing
  - `passportMakerServiceProvider` (`lib/features/passport_maker/services/passport_maker_service.dart`) — Govt Exam preset compressor & A4 portrait printable PDF / 300 DPI JPG sheet generator
  - `pdfAdvancedServiceProvider` (`lib/features/pdf_advanced/services/pdf_advanced_service.dart`) — PDF Page Organizer (with fast Syncfusion vector `removeAt` disk streaming & range validator), permanent pixel-flattened Redact, 2-in-1 / 4-in-1 N-Up Booklet Print, and Header/Footer/"Page X of Y" stamping
  - `exifCleanerServiceProvider` (`lib/features/exif_cleaner/services/exif_cleaner_service.dart`) — inspects EXIF GPS/camera/timestamps (`exif`) & strips all metadata into clean JPG/PNG copies
  - `expiryReminderServiceProvider` / `expiryRemindersListProvider` (`lib/features/reminders/services/expiry_reminder_service.dart`) — schedules offline `flutter_local_notifications` alerts 15 days & 1 day before document expiry
  - `pdfSecurityServiceProvider` (`lib/features/pdf_security/services/pdf_security_service.dart`) — offline AES-256/AES-128 PDF password encryption & permanent unlock (`syncfusion_flutter_pdf`)
  - `batchZipServiceProvider` (`lib/features/batch_compressor/services/batch_zip_service.dart`) — sequential 25-image compressor & `.zip` / Gallery / Downloads exporter
  - `webpageToPdfServiceProvider` (`lib/features/online_tools/services/webpage_to_pdf_service.dart`) — online URL fetch (`http`), ad/navbar HTML reader cleaning (`html`), and multi-page PDF export
  - `ocrTranslatorServiceProvider` (`lib/features/online_tools/services/ocr_translator_service.dart`) — online text translation (`translator` or custom REST API) + Unicode-safe Hindi/English/Regional PDF export
  - `officeConverterServiceProvider` (`lib/features/online_tools/services/office_converter_service.dart`) — configurable Gotenberg / CloudConvert / REST converter for `.docx`, `.xlsx`, `.pptx` ↔ `.pdf`
  - `exportSettingsProvider` (`lib/core/services/export_settings_provider.dart`) — persists global Phone Gallery auto-save & Public Downloads/Files export preferences in SQLite `app_settings`
  - `searchablePdfServiceProvider` (`lib/features/smart_scan_modes/services/searchable_pdf_service.dart`) — EXIF-normalized ML Kit bounding-box OCR + invisible text layer (`PdfColor(0, 0, 0, 0)` + `PdfTextRenderingMode.invisible`) under scan image
  - `bookSplitServiceProvider` (`lib/features/smart_scan_modes/services/book_split_service.dart`) — adjustable vertical split-line 2-page book spread cutter & multi-page PDF exporter
  - `whiteboardFilterServiceProvider` (`lib/features/smart_scan_modes/services/whiteboard_filter_service.dart`) — background illumination normalization & adaptive contrast stretching for glossy whiteboard scans
  - `wifiTransferServiceProvider` (`lib/features/wifi_transfer/services/wifi_transfer_service.dart`) — embedded offline `shelf` + `shelf_router` local HTTP server (`network_info_plus` IP + port `8080` fallback) serving responsive PC dashboard & upload/download endpoints
  - `businessCardServiceProvider` (`lib/features/business_card/services/business_card_service.dart`) — offline ML Kit OCR + RegEx card parser, `FlutterContacts.create` address-book writer & `.vcf` exporter
  - `expenseScannerServiceProvider` (`lib/features/expense_scanner/services/expense_scanner_service.dart`) — offline receipt OCR parser, SQLite `expenses` facade & monthly PDF/CSV report generator
  - `pdfAnnotatorServiceProvider` (`lib/features/pdf_annotator/services/pdf_annotator_service.dart`) — streamed `pdfx` page rendering + flattened semi-transparent highlighter ink, fine pen & sticky callouts PDF exporter
  - `documentTemplatesServiceProvider` (`lib/features/templates/services/document_templates_service.dart`) — offline A4 PDF builders for GST Tax Invoices, HRA Rent Receipts, and ATS-Friendly Resumes
  - `pdfCompareServiceProvider` (`lib/features/pdf_compare/services/pdf_compare_service.dart`) — offline per-page PDF text extractor (`syncfusion_flutter_pdf`), Myers/LCS line diff engine, and Comparison Summary PDF builder
  - `backupServiceProvider` (`lib/features/backup/services/backup_service.dart`) — AES-256-GCM (`encrypt` + PBKDF2) ZIP (`archive`) full SQLite & files `.dfbak` backup/restore engine
  - `headerFooterEditorServiceProvider` (`lib/features/header_footer_editor/services/header_footer_editor_service.dart`) — 100% offline dual PDF & multi-image margin + watermark blanking engine (`pdfx` + `package:image` luminance/chroma threshold + custom `ManualBlankBox` whiteouts + `package:pdf` + `printing` raster flattening) with Before/After preview, Auto-Match BG sampler, and dynamic `{page}`/`{total}` stamping
  - `pdfToWordServiceProvider` (`lib/features/pdf_to_word/services/pdf_to_word_service.dart` + `docx_builder.dart`) — offline exact layout-preserving PDF to MS Word (`.docx`) engine supporting `Single Column` & `2-Column Exam Paper` (`X < 48%` left / `X >= 48%` right), Smart Paragraph Reflow (full-width unwrapping + question/script/option breaks), Compact 4-Option MCQ Rows, narrow print margins (`0.4 in / 576 dxa`, `10.5pt`, `1.08x`), optional `2-Column Print Layout` (`<w:cols w:num="2" w:space="360"/>`), Dual Hindi extraction (Digital Unicode + `TextRecognitionScript.devanagiri` OCR), `<w:br w:type="page"/>` isolation, bold `<w:b/><w:bCs/>`, and streaming `ZipFileEncoder` `.docx` packing

### Navigation & Routes
| Route Name | Screen / Target | Phase | Status |
|---|---|---|---|
| `/` (`AppRoutes.home`) | `MainShellScreen` (Dashboard + Tools tabs) | Phase 1 | Active |
| `/tools` (`AppRoutes.tools`) | `ToolsScreen` | Phase 1 | Active |
| `/tools/document-scanner` | `DocumentScannerScreen` (Smart Multi-Page Scanner) | Phase 2 | Active |
| `/tools/id-card-maker` | `IdCardMakerScreen` (ID Card Front+Back) | Phase 2 | Active |
| `/tools/photo-resizer` | `PhotoResizerScreen` (KB/MB Photo Resizer & Cropper) | Phase 3 | Active |
| `/tools/image-to-pdf` | `ImageToPdfScreen` (Images to PDF) | Phase 4 | Active |
| `/tools/pdf-to-image` | `PdfToImageScreen` (PDF to High-DPI Images) | Phase 4 | Active |
| `/tools/doc-to-pdf` | `DocToPdfScreen` (Text/CSV/MD to PDF) | Phase 4 | Active |
| `/tools/pdf-merge` | `PdfMergeScreen` (Merge 2+ PDFs with reorder) | Phase 5 | Active |
| `/tools/pdf-split` | `PdfSplitScreen` (Split & Extract Pages) | Phase 5 | Active |
| `/tools/pdf-compress` | `ToolPlaceholderScreen` (Compress PDF — future optional) | Phase 5 | Placeholder |
| `/tools/pdf-security` | `PdfSecurityScreen` (Lock / Unlock PDF) | Phase 9 | Active |
| `/tools/pdf-watermark` | `PdfSignWatermarkScreen` (Watermark PDF) | Phase 5 | Active |
| `/tools/pdf-esign` | `PdfSignWatermarkScreen` (E-Sign PDF) | Phase 5 | Active |
| `/tools/offline-ocr` | `OfflineOcrScreen` (Offline OCR Image → Text) | Phase 6 | Active |
| `/settings/app-lock` | `AppLockSettingsScreen` (Biometric & Device PIN Lock) | Phase 6 | Active |
| `/settings/about-privacy` | `AboutPrivacyScreen` (About, Offline Guarantee & Privacy) | Release Prep | Active |
| `/tools/batch-photo-compress` | `BatchPhotoCompressorScreen` (Batch Photo Compressor) | Utilities | Active |
| `/tools/qr-barcode` | `QrBarcodeScreen` (Offline QR & Barcode Tool) | Utilities | Active |
| `/tools/bg-remover` | `BgRemoverScreen` (Offline BG Remover) | Utilities | Active |
| `/tools/passport-maker` | `PassportMakerScreen` (Passport A4 Sheet & Govt Presets) | Utilities | Active |
| `/tools/pdf-organizer` | `PdfOrganizerScreen` (Rotate, Delete & Reorder Pages) | Phase 8 | Active |
| `/tools/pdf-redact` | `SensitiveRedactScreen` (Permanent Blackout Redact Tool) | Phase 8 | Active |
| `/tools/pdf-booklet` | `BookletNupScreen` (2-in-1 & 4-in-1 Booklet Print N-Up) | Phase 8 | Active |
| `/tools/pdf-header-footer` | `PdfHeaderFooterScreen` (Header, Footer & Page X of Y) | Phase 8 | Active |
| `/tools/exif-cleaner` | `ExifCleanerScreen` (EXIF Viewer & Privacy Cleaner) | Phase 10 | Active |
| `/tools/expiry-reminders` | `ExpiryRemindersScreen` (Document Expiry Reminders) | Phase 10 | Active |
| `/tools/batch-compressor` | `BatchCompressorScreen` (Batch Compressor & Zipper up to 25 photos) | Phase 9 | Active |
| `/tools/webpage-pdf` | `WebpagePdfScreen` (Webpage URL → Clean PDF • Online) | Phase 11 | Active |
| `/tools/ocr-translator` | `OcrTranslatorScreen` (OCR Text Translator • Online) | Phase 11 | Active |
| `/tools/office-converter` | `OfficeConverterScreen` (DOCX/XLSX/PPTX ↔ PDF • Online) | Phase 11 | Active |
| `/tools/searchable-pdf` | `SearchablePdfScreen` (Searchable PDF Maker • Invisible OCR Layer) | Phase 14 | Active |
| `/tools/book-split` | `BookSplitScreen` (Book Split Mode • 2-Page Spread Cutter) | Phase 14 | Active |
| `/tools/whiteboard-filter` | `WhiteboardFilterScreen` (Whiteboard Anti-Glare Filter) | Phase 14 | Active |
| `/tools/wifi-transfer` | `WifiTransferScreen` (100% Offline Local Wi-Fi File Transfer) | Phase 15 | Active |
| `/tools/business-card` | `BusinessCardScreen` (Visiting Card Scanner → Contact / .VCF) | Phase 16 | Active |
| `/tools/expense-tracker` | `ExpenseTrackerScreen` (Offline Receipt & Expense Tracker) | Phase 16 | Active |
| `/tools/pdf-annotator` | `PdfAnnotatorScreen` (PDF Highlighter, Ink, Eraser & Sticky Notes) | Phase 17 | Active |
| `/tools/templates` | `TemplatesHubScreen` (GST Invoice, HRA Receipt & ATS Resume PDFs) | Phase 17 | Active |
| `/tools/pdf-compare` | `PdfCompareScreen` (Offline PDF Text Compare & Diff Summary PDF) | Phase 18 | Active |
| `/tools/backup-restore` | `BackupRestoreScreen` (Encrypted Offline Vault Backup & Restore) | Phase 18 | Active |
| `/tools/header-footer-editor` | `HeaderFooterEditorScreen` (Header & Footer Editor • PDF & Image + Watermark Blanker) | Phase 19 | Active |
| `/tools/pdf-to-word` | `PdfToWordScreen` (Exact Layout-Preserving PDF to Hindi MS Word `.docx`) | Phase 20 | Active |

### Local Database (SQLite)
- **DB File / Version:** `docforge_offline.db` (Version `4`) via `sqflite`
- **Table `history_files`:**
  - `id` (`INTEGER PRIMARY KEY AUTOINCREMENT`)
  - `title` (`TEXT NOT NULL`)
  - `filePath` (`TEXT NOT NULL`)
  - `fileType` (`TEXT NOT NULL`)
  - `sizeBytes` (`INTEGER NOT NULL`)
  - `toolName` (`TEXT NOT NULL`)
  - `createdAt` (`TEXT NOT NULL`, ISO-8601, indexed `idx_history_created_at DESC`)
- **Table `app_settings` (added in v2):**
  - `key` (`TEXT PRIMARY KEY`)
  - `value` (`TEXT NOT NULL`) — persists `app_lock_enabled` locally
- **Table `document_reminders` (added in v3):**
  - `id` (`INTEGER PRIMARY KEY AUTOINCREMENT`), `historyId` (`INTEGER NOT NULL UNIQUE`), `documentTitle`, `category`, `expiryDate`, `notify15Days`, `notify1Day`, `createdAt`
- **Table `expenses` (added in v4):**
  - `id` (`INTEGER PRIMARY KEY AUTOINCREMENT`), `merchantName`, `date`, `category`, `totalAmount`, `receiptPath`
- **Output Directory:** `<ApplicationDocumentsDirectory>/DocForgeOutputs/` managed by `FileSaveService`

### Packages Used (`pubspec.yaml`)
- `flutter_riverpod: ^3.3.2`
- `sqflite: ^2.4.2`
- `path_provider: ^2.1.5`
- `path: ^1.9.1`
- `open_filex: ^5.0.0`
- `share_plus: ^12.0.2`
- `file_picker: ^11.0.3`
- `image_picker: ^1.2.2`
- `cunning_document_scanner: ^3.1.0`
- `image_cropper: ^12.2.1`
- `flutter_image_compress: ^2.5.1`
- `image: ">=4.5.0 <4.10.0"` (resolved `4.9.2` to align with `archive 4.0.9`)
- `pdf: ^3.12.0`
- `printing: ^5.14.3`
- `pdfx: ^2.11.1`
- `google_mlkit_text_recognition: ^0.16.0`
- `signature: ^6.4.0`
- `local_auth: ^3.0.1`
- `permission_handler: ^12.0.1` (resolved `12.0.3` + `permission_handler_android 13.0.1` for AGP 8.9.1 compatibility)
- `gal: ^2.3.3`
- `archive: ^4.0.9`
- `mobile_scanner: ^7.5.0`
- `qr_flutter: ^4.1.0`
- `connectivity_plus: ^7.3.1`
- `app_settings: ^5.2.0` (CocoaPods + Android Settings panel compatible)
- `image_background_remover: ^2.0.1` (`flutter_onnxruntime 1.10.0`, iOS 16.0+)
- `exif: ^3.3.0`
- `flutter_local_notifications: ^20.1.0`
- `timezone: ^0.10.1`
- `syncfusion_flutter_pdf: ^33.2.13`
- `http: ^1.6.0` (Phase 11 `online_tools` only)
- `html: ^0.15.7`
- `translator: ^1.0.4+1`
- `shelf: ^1.4.2` (`1.4.3`)
- `shelf_router: ^1.1.4` (`1.1.5`)
- `network_info_plus: ^6.1.4`
- `flutter_contacts: ^2.1.0`
- `encrypt: ^5.0.3`
- Dev tools: `flutter_launcher_icons: ^0.14.3` (`0.14.4`), `flutter_native_splash: ^2.4.4` (`2.4.7`)

### Platform Permissions Log (Android & iOS)
- **Android (`android/app/src/main/AndroidManifest.xml` & `android/app/build.gradle.kts`):**
  - `minSdk = 24`, `MainActivity` extends `FlutterFragmentActivity` (required for `local_auth`)
  - App label: `DocForge Offline` (Phases 1–10, 14–16 100% offline/LAN; `INTERNET` added strictly for `requireInternet`-gated Phase 11 Online Tools)
  - Permissions: `INTERNET`, `CAMERA`, `READ_MEDIA_IMAGES`, `READ_EXTERNAL_STORAGE` (maxSdk 32), `WRITE_EXTERNAL_STORAGE` (maxSdk 29), `USE_BIOMETRIC`, `USE_FINGERPRINT`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, `ACCESS_WIFI_STATE`, `ACCESS_NETWORK_STATE`, `READ_CONTACTS`, `WRITE_CONTACTS`
  - Activity / Receivers: `com.yalantis.ucrop.UCropActivity`, `ScheduledNotificationReceiver`, `ScheduledNotificationBootReceiver`
  - Gradle: `isCoreLibraryDesugaringEnabled = true` (`desugar_jdk_libs:2.1.4`), `multiDexEnabled = true`, Java 17
  - `<queries>` for `PROCESS_TEXT` and `IMAGE_CAPTURE`
- **iOS (`ios/Runner/Info.plist`, `ios/Podfile`, `ios/Runner.xcodeproj/project.pbxproj`):**
  - `CFBundleDisplayName`: `DocForge Offline`
  - `Podfile`: `platform :ios, '16.0'` (updated from `15.0` for `flutter_onnxruntime` / `image_background_remover`, with `IPHONEOS_DEPLOYMENT_TARGET = 16.0` and `GCC_PREPROCESSOR_DEFINITIONS` for `PERMISSION_CAMERA=1`, `PERMISSION_PHOTOS=1`, `PERMISSION_PHOTOS_ADD_ONLY=1`, `PERMISSION_CONTACTS=1`)
  - Usage descriptions: `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSFaceIDUsageDescription`, `NSLocalNetworkUsageDescription`, `NSContactsUsageDescription`

---

## Development Phases & Checklist

### Phase 1: Base Setup, Theme, SQLite History DB & Home Dashboard
- [x] Project structure setup (`core/`, `features/`, Feature-First Clean Architecture)
- [x] App theme (Light & Dark Material 3 theme with Indigo/Slate palette)
- [x] Navigation & routing configuration (`AppRoutes`, `AppRouter`, `MainShellScreen`)
- [x] SQLite local history database setup (`HistoryDb` & `HistoryRecord`)
- [x] Local file storage manager (`FileSaveService` saving outputs to app storage & logging to SQLite)
- [x] Home Dashboard UI (Search bar, Quick Actions, Recent Files with Open/Share/Rename/Delete)
- [x] Categorized Tools Grid (`ToolsScreen`) & placeholder screens (`ToolPlaceholderScreen`) for Phases 2–6
- [x] Android & iOS native configuration (`AndroidManifest.xml`, `build.gradle.kts`, `Info.plist`, `Podfile`)

**Completed Files:**
- `pubspec.yaml`
- `lib/main.dart`
- `lib/core/theme/app_colors.dart`
- `lib/core/theme/app_theme.dart`
- `lib/core/theme/theme_provider.dart`
- `lib/core/utils/formatters.dart`
- `lib/core/database/history_db.dart`
- `lib/core/services/file_save_service.dart`
- `lib/core/router/app_routes.dart`
- `lib/core/router/app_router.dart`
- `lib/features/home/providers/history_provider.dart`
- `lib/features/home/presentation/home_dashboard_screen.dart`
- `lib/features/home/presentation/main_shell_screen.dart`
- `lib/features/tools/domain/tool_definition.dart`
- `lib/features/tools/presentation/tools_screen.dart`
- `lib/features/tools/presentation/tool_placeholder_screen.dart`
- `test/widget_test.dart`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/build.gradle.kts`
- `ios/Runner/Info.plist`
- `ios/Podfile`
- `ios/Runner.xcodeproj/project.pbxproj`

**Routes Added:** `/`, `/tools`, and all 14 tool routes (`/tools/*`, `/settings/app-lock`)  
**Packages Used:** All 18 cross-platform packages listed in `Packages Used` above  
**Status:** Complete (`flutter analyze` clean, 3/3 tests passing)

---

### Phase 2: Document Scanner & ID Card (Front+Back) Maker
- [x] Camera & gallery image acquisition (Android & iOS permissions configured)
- [x] Document edge detection / perspective crop (`cunning_document_scanner` + `image_cropper`)
- [x] Multi-page scan session support (reorder, delete, crop, rename, export to merged PDF or individual JPGs)
- [x] ID Card (Front + Back) Maker workflow (two slots with camera scan & gallery+crop)
- [x] Single-page A4 portrait composite layout with thin border, spacing, and live `printing` `PdfPreview`
- [x] Save output locally via `FileSaveService` & record entry in SQLite history DB

**Completed Files:**
- `lib/features/scanner/services/document_scanner_service.dart`
- `lib/features/scanner/presentation/document_scanner_screen.dart`
- `lib/features/id_card/services/id_card_pdf_service.dart`
- `lib/features/id_card/presentation/id_card_maker_screen.dart`
- `lib/core/router/app_router.dart` (wired `/tools/document-scanner` and `/tools/id-card-maker`)
- `lib/features/tools/domain/tool_definition.dart` (marked Phase 2 tools `isReady: true`)
- `test/phase2_test.dart`
- `pubspec.yaml` (`image: ">=4.5.0 <4.10.0"` compatibility alignment)

**Routes Added / Activated:** `/tools/document-scanner`, `/tools/id-card-maker`  
**Packages Used:** `cunning_document_scanner`, `image_picker`, `image_cropper`, `image`, `pdf`, `printing`, `path_provider`, `path`, `flutter_riverpod`  
**Status:** Complete (`flutter analyze` clean, 7/7 tests passing)

---

### Phase 3: Exact KB/MB Target Photo Cropper & Resizer
- [x] Image picker (Camera & Gallery) & interactive `image_cropper` with Free, Square (1:1), Passport (3.5:4.5), Signature (3:1), and A4 presets
- [x] Dimension resizer (Width × Height in px with Aspect Ratio lock toggle)
- [x] Exact KB / MB target size compressor (binary search JPEG quality `95..10`, plus iterative 10% resolution downscaling when quality `12` exceeds target)
- [x] Quick target size chips (`20 KB`, `50 KB`, `100 KB`, `200 KB`, `1 MB`, `2 MB`), JPG/PNG format selector, and live Before vs After comparison
- [x] Save output locally to app storage/device & record entry in SQLite history DB via `FileSaveService`

**Completed Files:**
- `lib/features/photo_resizer/services/photo_resizer_service.dart`
- `lib/features/photo_resizer/presentation/photo_resizer_screen.dart`
- `lib/core/router/app_router.dart` (wired `/tools/photo-resizer`)
- `lib/features/tools/domain/tool_definition.dart` (marked `photo_resizer` `isReady: true`)
- `test/phase3_test.dart`

**Routes Added / Activated:** `/tools/photo-resizer`  
**Packages Used:** `image_picker`, `image_cropper`, `flutter_image_compress`, `image`, `file_picker`, `share_plus`, `path_provider`, `path`, `flutter_riverpod`  
**Status:** Complete (`flutter analyze` clean, 11/11 tests passing)

---

### Phase 4: Image <-> PDF & Text/CSV/Markdown -> PDF Converters
- [x] Images -> PDF converter (multi-image selection, drag-and-drop reorder, A4/Letter/Fit to Image, None/Small/Normal margins, Portrait/Landscape)
- [x] PDF -> Images converter (render selected or all PDF pages at 200–300 DPI via `pdfx` to JPG/PNG)
- [x] Text (`.txt`) -> PDF converter (typography, margins, multi-page pagination & page numbers)
- [x] CSV (`.csv`) -> PDF converter (RFC-4180 parser, styled header & zebra data tables, auto-landscape for wide tables)
- [x] Markdown (`.md`) -> PDF converter (headings, bold/italic/code, lists, blockquotes, code blocks, pipe tables)
- [x] Save all outputs locally via `FileSaveService` & record entries in SQLite history DB

**Completed Files:**
- `lib/features/converters/services/image_to_pdf_service.dart`
- `lib/features/converters/presentation/image_to_pdf_screen.dart`
- `lib/features/converters/services/pdf_to_image_service.dart`
- `lib/features/converters/presentation/pdf_to_image_screen.dart`
- `lib/features/converters/services/doc_to_pdf_service.dart`
- `lib/features/converters/presentation/doc_to_pdf_screen.dart`
- `lib/core/router/app_router.dart` (wired `/tools/image-to-pdf`, `/tools/pdf-to-image`, `/tools/doc-to-pdf`)
- `lib/features/tools/domain/tool_definition.dart` (marked Phase 4 tools `isReady: true`)
- `test/phase4_test.dart`

**Routes Added / Activated:** `/tools/image-to-pdf`, `/tools/pdf-to-image`, `/tools/doc-to-pdf`  
**Packages Used:** `image_picker`, `file_picker`, `image`, `pdf`, `printing`, `pdfx`, `path`, `flutter_riverpod`  
**Status:** Complete (`flutter analyze` clean, 15/15 tests passing)

---

### Phase 5: PDF Toolkit (Merge, Split, Compress, Lock/Unlock, Watermark & E-Sign)
- [x] PDF Merge (pick 2+ PDFs, reorder, combine all pages into one PDF)
- [x] PDF Split / Extract Pages (page thumbnails + custom range parser e.g. `1, 3, 5-8` + Odd/Even/All)
- [ ] PDF Compress (on-device image downsampling / stream optimization with size comparison — optional future addition)
- [ ] PDF Lock & Unlock (add password protection / decrypt password-protected PDFs locally — optional future addition)
- [x] PDF Watermark (diagonal text watermark with opacity, font size, color, tiled/centered & page scope)
- [x] PDF E-Sign (draw signature pad via `signature`, save reusable transparent PNGs, drag-and-drop placement & resize on any page)
- [x] Save outputs locally via `FileSaveService` & record entries in SQLite history DB

**Completed Files:**
- `lib/features/pdf_toolkit/services/signature_storage_service.dart`
- `lib/features/pdf_toolkit/services/pdf_toolkit_service.dart`
- `lib/features/pdf_toolkit/presentation/pdf_merge_screen.dart`
- `lib/features/pdf_toolkit/presentation/pdf_split_screen.dart`
- `lib/features/pdf_toolkit/presentation/pdf_sign_watermark_screen.dart`
- `lib/core/router/app_router.dart` (wired `/tools/pdf-merge`, `/tools/pdf-split`, `/tools/pdf-watermark`, `/tools/pdf-esign`)
- `lib/features/tools/domain/tool_definition.dart` (marked `pdf_merge`, `pdf_split`, `pdf_watermark`, `pdf_esign` `isReady: true`)
- `test/phase5_test.dart`

**Routes Added / Activated:** `/tools/pdf-merge`, `/tools/pdf-split`, `/tools/pdf-watermark`, `/tools/pdf-esign`  
**Packages Used:** `file_picker`, `pdf`, `pdfx`, `signature`, `image`, `path_provider`, `path`, `flutter_riverpod`  
**Status:** Complete for requested Phase 5 features (`flutter analyze` clean, 19/19 tests passing)

---

### Phase 6: Offline OCR (Image to Text) & Biometric/PIN App Lock
- [x] Offline OCR engine integration (`google_mlkit_text_recognition`, 100% on-device from Scan/Camera/Gallery)
- [x] OCR results editor (multi-script support, editable text, copy to clipboard, export as `.txt` or `.pdf` via `FileSaveService`)
- [x] App Lock security settings (`local_auth` Biometrics + Device PIN toggle persisted in SQLite `app_settings`)
- [x] Biometric & Device PIN authentication (`FlutterFragmentActivity` on Android, `NSFaceIDUsageDescription` on iOS)
- [x] Lock screen gate on app launch (`AppLockGate` wired in `DocForgeApp.builder`)
- [x] Final route & offline audit (`flutter analyze` 0 issues, 23/23 tests passing, zero network calls or `INTERNET` permission)

**Completed Files:**
- `lib/features/ocr/services/offline_ocr_service.dart`
- `lib/features/ocr/presentation/offline_ocr_screen.dart`
- `lib/features/settings/services/app_lock_service.dart`
- `lib/features/settings/providers/app_lock_provider.dart`
- `lib/features/settings/presentation/app_lock_gate.dart`
- `lib/features/settings/presentation/app_lock_settings_screen.dart`
- `lib/core/database/history_db.dart` (upgraded to v2 with `app_settings` table)
- `lib/main.dart` (wired `AppLockGate`)
- `lib/core/router/app_router.dart` (wired `/tools/offline-ocr` and `/settings/app-lock`)
- `lib/features/tools/domain/tool_definition.dart` (marked `offline_ocr` and `app_lock` `isReady: true`)
- `android/app/src/main/kotlin/com/offlineerp/offlineerp/MainActivity.kt` (`FlutterFragmentActivity`)
- `test/phase6_test.dart`

**Routes Added / Activated:** `/tools/offline-ocr`, `/settings/app-lock`  
**Packages Used:** `google_mlkit_text_recognition`, `cunning_document_scanner`, `image_picker`, `local_auth`, `sqflite`, `pdf`, `path_provider`, `path`, `flutter_riverpod`  
**Status:** Complete (`flutter analyze` clean, 23/23 tests passing — 100% Complete)

---

## Change & Session Log

| Date | Phase | Summary of Changes | Files Modified |
|---|---|---|---|
| 2026-11-30 | Setup | Initialized `AGENT_RULES.md` and `PROJECT_PROGRESS.md` | `AGENT_RULES.md`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 1 | Added 18 offline packages; built Material 3 Indigo/Slate theme, SQLite `HistoryDb`, `FileSaveService`, Home Dashboard, Tools Grid, tool placeholders, routing, and Android/iOS native configs | `pubspec.yaml`, `lib/main.dart`, `lib/core/**`, `lib/features/**`, `test/widget_test.dart`, `android/app/**`, `ios/**`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 2 | Implemented multi-page Smart Document Scanner (`cunning_document_scanner`, reorder/delete/rename, PDF & JPG export) and ID Card Front+Back Maker (A4 portrait layout + live `printing` `PdfPreview`), wired Phase 2 routes, and aligned `image` (`4.9.2`) with `archive 4.0.9` | `lib/features/scanner/**`, `lib/features/id_card/**`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `pubspec.yaml`, `test/phase2_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 3 | Built Exact KB/MB Photo Cropper & Resizer (Camera/Gallery, Free/Square/Passport/Signature/A4 crop presets, JPG/PNG output, W×H aspect lock, binary-search JPEG quality + 10% resolution downscaling, Before/After metrics, `FileSaveService` logging) and wired `/tools/photo-resizer` | `lib/features/photo_resizer/**`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase3_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 4 | Built Image→PDF (drag reorder, page size/margin/orientation), PDF→Images (200–300 DPI `pdfx` rendering, page selection grid), and Text/Markdown/CSV→PDF (formatted tables & multi-page typography), wired Phase 4 routes, and logged all outputs via `FileSaveService` | `lib/features/converters/**`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase4_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 5 | Built PDF Toolkit: Merge 2+ PDFs, Split/Extract Pages with thumbnails & range parser, reusable transparent PNG Signature Pad (`signature`), and interactive E-Sign & Diagonal Watermark PDF editor; wired routes & logged via `FileSaveService` | `lib/features/pdf_toolkit/**`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase5_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 6 | Built Offline OCR (`google_mlkit_text_recognition`, edit/copy/`.txt`/`.pdf` export), Offline Biometric/Device PIN App Lock (`local_auth`, `AppLockGate`, `FlutterFragmentActivity`, SQLite `app_settings` v2), completed final route & offline audit | `lib/features/ocr/**`, `lib/features/settings/**`, `lib/core/database/history_db.dart`, `lib/main.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `android/.../MainActivity.kt`, `test/phase6_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Hardening | Production-readiness pass: sequential streamed PDF→Image & Image→PDF isolate downsampling (OOM prevention), deterministic `ProgressOverlay` indicators, Android 13–15 & iOS `PermissionService` with "Open App Settings", direct Photos Gallery (`gal`) & Downloads/Files export, `PdfErrorHelper` corrupt/locked PDF validation, and illustrated `EmptyStateView` | `pubspec.yaml`, `ios/Podfile`, `lib/core/services/**`, `lib/core/utils/pdf_error_helper.dart`, `lib/core/widgets/**`, `lib/features/**`, `test/hardening_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Utilities | Added Batch Photo Compressor (multi-image sequential KB/MB target compression into folder or `archive` ZIP + gallery option) and Offline QR & Barcode Tool (`mobile_scanner` camera/gallery scan + `qr_flutter` PNG generator & export), wired into Tools Grid and `FileSaveService` | `pubspec.yaml`, `lib/features/photo_resizer/**`, `lib/features/qr_tool/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/utilities_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Build Fix | Pinned `permission_handler: ^12.0.1` (resolving `permission_handler_android 13.0.1`) to avoid AGP 9.0.1 `kotlin { compilerOptions }` DSL incompatibility on AGP 8.9.1; verified `flutter build apk --debug` succeeds | `pubspec.yaml`, `pubspec.lock`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Passport / BG / Guard | Added Smart Connectivity Guard (`network_guard.dart` with `connectivity_plus` & `app_settings`), 100% Offline ONNX Photo Background Remover (`image_background_remover`), and Passport A4 Printable Sheet (6/8/12/20 copies + cut guides) & Indian Govt Exam Presets (SSC/UPSC/IBPS, PAN, 4×6); bumped iOS deployment target to `16.0` for ONNX Runtime | `pubspec.yaml`, `ios/Podfile`, `ios/Runner.xcodeproj/project.pbxproj`, `lib/core/utils/network_guard.dart`, `lib/features/bg_remover/**`, `lib/features/passport_maker/**`, `lib/core/router/**`, `lib/features/tools/domain/tool_definition.dart`, `test/phase7_features_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 8 | Built Advanced PDF Studio (`lib/features/pdf_advanced/`): PDF Page Organizer (rotate 90°/180°/270°, delete & drag-drop reorder via `pdfx`), Permanent Blackout Redact tool (flattened PDF/JPG pixel burning so hidden text cannot be copied), 2-in-1 & 4-in-1 A4 Booklet Print N-Up layout, and Header/Footer/"Page X of Y" stamping; wired routes & Tools Grid + `FileSaveService` logging | `lib/features/pdf_advanced/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase8_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 10 | Extended `qr_tool` with UPI Payment QR (`upi://pay?pa=...&pn=...&am=...&cu=INR`), structured Wi-Fi / vCard / Text builders & scan Open/Share; built EXIF Metadata Viewer & 1-tap Privacy Cleaner (`lib/features/exif_cleaner/` with `exif`); built SQLite v3 Document Expiry Reminders (`lib/features/reminders/` with `flutter_local_notifications` 15d & 1d alerts + Android desugaring) & wired into Home Dashboard | `pubspec.yaml`, `android/app/**`, `lib/core/database/history_db.dart`, `lib/features/qr_tool/**`, `lib/features/exif_cleaner/**`, `lib/features/reminders/**`, `lib/features/home/presentation/home_dashboard_screen.dart`, `lib/core/router/**`, `lib/features/tools/domain/tool_definition.dart`, `test/phase10_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 9 | Built PDF Password Protector & Unlocker (`lib/features/pdf_security/` with `syncfusion_flutter_pdf`, AES-256/AES-128 encryption & permanent password-free unlock) and Phase 9 Batch Photo Compressor & Zipper (`lib/features/batch_compressor/` enforcing 25-image batch limit, 50/100/200/500 KB/1 MB presets, sequential progress bar `"Compressing X of Y..."`, Gallery/Downloads or `.zip` export); activated `/tools/pdf-security` and wired `/tools/batch-compressor` | `pubspec.yaml`, `lib/features/pdf_security/**`, `lib/features/batch_compressor/**`, `lib/core/router/**`, `lib/features/tools/domain/tool_definition.dart`, `test/phase9_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 11 | Built internet-guarded Online Tools (`lib/features/online_tools/`, all gated via `requireInternet(context)`): Webpage URL to Clean Reader PDF (`http` + `html`), OCR Text Translator for Hindi/English/Regional + Unicode PDF export (`translator` / custom REST + linked from `OfflineOcrScreen`), and Universal Office Converter (`DOCX`/`XLSX`/`PPTX` ↔ `PDF` via configurable Gotenberg / CloudConvert / REST API); added Phase 11 exception note to `AGENT_RULES.md` + `INTERNET` permission | `pubspec.yaml`, `AGENT_RULES.md`, `android/app/src/main/AndroidManifest.xml`, `lib/features/online_tools/**`, `lib/features/ocr/presentation/offline_ocr_screen.dart`, `lib/core/router/**`, `lib/features/tools/domain/tool_definition.dart`, `test/phase11_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Production Hardening Audit | Completed full cross-phase hardening across Phases 1–11: tightened sequential bitmap caps & immediate `page.close()`/`uiImage.dispose()` cleanup (`pdf_to_image_service.dart`, `pdf_toolkit_service.dart`, `qr_generator_service.dart`, `batch_photo_compressor_service.dart`); added global `exportSettingsProvider` Gallery Auto-Save & Public Downloads export toggle (`FileSaveService`, Home AppBar quick toggle, Settings card); added missing-file History cleanup prompt (`isMissingFile`), `PdfErrorHelper.validatePdfFile` checks in `PdfToolkitService`, and `PermissionService.handleCameraError` Open App Settings prompts across scanner/ID card/OCR screens | `lib/core/services/export_settings_provider.dart`, `lib/core/services/file_save_service.dart`, `lib/core/services/permission_service.dart`, `lib/features/settings/presentation/app_lock_settings_screen.dart`, `lib/features/home/presentation/home_dashboard_screen.dart`, `lib/features/converters/services/pdf_to_image_service.dart`, `lib/features/pdf_toolkit/services/pdf_toolkit_service.dart`, `lib/features/qr_tool/services/qr_generator_service.dart`, `lib/features/photo_resizer/services/batch_photo_compressor_service.dart`, `lib/features/bg_remover/presentation/bg_remover_screen.dart`, `lib/features/exif_cleaner/presentation/exif_cleaner_screen.dart`, `lib/features/scanner/presentation/document_scanner_screen.dart`, `lib/features/id_card/presentation/id_card_maker_screen.dart`, `lib/features/ocr/presentation/offline_ocr_screen.dart`, `test/phase12_audit_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Release Readiness (Android & iOS) | Configured `flutter_launcher_icons` & `flutter_native_splash` with generated Indigo/Slate placeholder PNGs + `assets/branding/README.md` instructions; built `AboutPrivacyScreen` (`/settings/about-privacy`) linked from Settings contrasting 100% offline tools vs. optional Phase 11 online tools; added `android/app/proguard-rules.pro` for ML Kit, ONNX Runtime (`flutter_onnxruntime`), UCrop, Notifications, and Flutter Play Core with R8 `isMinifyEnabled = true`; verified `flutter analyze` (0 issues), `flutter test` (58/58), and `flutter build apk --release` | `pubspec.yaml`, `assets/branding/*`, `android/app/proguard-rules.pro`, `android/app/build.gradle.kts`, `android/app/src/main/res/**`, `ios/Runner/**`, `lib/features/settings/presentation/about_privacy_screen.dart`, `lib/features/settings/presentation/app_lock_settings_screen.dart`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `test/release_readiness_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-11-30 | Phase 14 | Built Smart Scan Modes (`lib/features/smart_scan_modes/`): Searchable PDF Maker (`google_mlkit_text_recognition` bounding boxes rendered via `PdfColor(0, 0, 0, 0)` + `PdfTextRenderingMode.invisible` underneath scan image), Book Split Mode (2-page spread cutter with draggable vertical spine slider & Left↔Right / Right↔Left multi-page PDF export), and Whiteboard Anti-Glare Filter (local illumination normalization + adaptive contrast stretching in `Isolate.run`); wired routes, Tools Grid, & `FileSaveService` | `lib/features/smart_scan_modes/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase14_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-03 | Phase 15 | Built 100% Offline Local Wi-Fi File Transfer (`lib/features/wifi_transfer/`): added `shelf`, `shelf_router`, and `network_info_plus` + Android `ACCESS_WIFI_STATE`/`ACCESS_NETWORK_STATE` & iOS `NSLocalNetworkUsageDescription`; embedded HTTP server on port `8080` (with auto fallback ports), scannable `qr_flutter` URL card (`http://<device-ip>:<port>`), self-contained responsive HTML/CSS/JS dashboard for viewing/downloading SQLite history files and uploading PDFs/Images from PC into `FileSaveService`, clean toggle & route-dispose server shutdown | `pubspec.yaml`, `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `lib/features/wifi_transfer/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase15_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-03 | Phase 16 | Built Visiting Card Scanner (`lib/features/business_card/` using `flutter_contacts` + ML Kit OCR + RegEx extractor for Name/Phones/Email/Website/Company, `FlutterContacts.create` & `.vcf` export) and Offline Receipt & Expense Tracker (`lib/features/expense_scanner/` with SQLite v4 `expenses` table, receipt OCR parser, Food/Fuel/Travel/Office/Medical/Other categories, monthly totals & 1-tap Monthly PDF & CSV Report export); added Contacts permissions (`READ_CONTACTS`/`WRITE_CONTACTS`, `NSContactsUsageDescription`, `PERMISSION_CONTACTS=1`) | `pubspec.yaml`, `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `ios/Podfile`, `lib/core/database/history_db.dart`, `lib/features/business_card/**`, `lib/features/expense_scanner/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase16_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-03 | Phase 17 | Built Offline PDF Highlighter & Markup (`lib/features/pdf_annotator/` rendering pages via `pdfx`, Yellow/Green/Pink semi-transparent `PdfGraphicState` highlighters, fine pen ink, eraser, draggable sticky callouts, flattened PDF export) and Instant Document Templates (`lib/features/templates/` with GST Invoice generator + CGST/SGST/IGST + INR words + saved PNG signature support, HRA Rent Receipt with Landlord PAN & Revenue Stamp box, and single-column ATS-Friendly Resume builder); wired routes, Tools Grid, & `FileSaveService` | `lib/features/pdf_annotator/**`, `lib/features/templates/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase17_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-03 | Phase 18 | Built Offline PDF Text Compare (`lib/features/pdf_compare/` using `syncfusion_flutter_pdf` per-page line extraction, Myers/LCS diff highlighting added lines in green & removed lines in red, and Comparison Summary PDF export) and Encrypted Offline Backup & Restore (`lib/features/backup/` using `encrypt` AES-256-GCM + PBKDF2 + `archive` ZIP for SQLite `history_files`/`app_settings`/`document_reminders`/`expenses` + all saved documents `.dfbak` with cross-device path remapping); verified zero external AI/cloud/telemetry SDKs | `pubspec.yaml`, `lib/core/database/history_db.dart`, `lib/features/pdf_compare/**`, `lib/features/backup/**`, `lib/features/settings/presentation/app_lock_settings_screen.dart`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/phase18_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-03 | Header & Footer Editor (PDF & Image) | Added 100% offline dual PDF & multi-image Header & Footer Editor (`lib/features/header_footer_editor/`) without modifying existing Phase 8 `PdfHeaderFooterScreen`: interactive live preview with draggable Top/Bottom margin guide bars synced to `0%–25%` sliders & shaded zone overlays; 3 modes (Remove Only with White or Auto-Match Page Background sampler, Replace with `{page}`/`{total}` alignment/font-size/bold/color controls, Add Without Erasing); All/Current/Custom Page Range scope (`PdfToImageService.parsePageRange`) & permanently flattened PDF/JPG/PNG export via `FileSaveService` (`HeaderFooterEditor/`) | `lib/features/header_footer_editor/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/header_footer_editor_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-04 | Watermark Blanker + Exact Hindi PDF-to-Word (.docx) | Upgraded `HeaderFooterEditorScreen` / `HeaderFooterEditorService` with Smart Watermark Blanker (luminance + chroma threshold turning grey/colored stamps `#FFFFFF`), Custom Box Blanker manual whiteout rectangles (`ManualBlankBox` per-page/all-pages), interactive Before/After split preview (`_RightHalfClipper`), and **Direct Export to Hindi Word (.docx)** button alongside **Save Clean PDF**; built `lib/features/pdf_to_word/` (`PdfToWordService` + `PdfToWordScreen`) with Single Column & 2-Column Exam Paper (`X < 48%` left first) Y-locked layout engine, page-by-page `<w:br w:type="page"/>` isolation, Digital Unicode (`syncfusion_flutter_pdf`) + automatic/manual Devanagari OCR (`google_mlkit_text_recognition` `TextRecognitionScript.devanagiri` + Android `com.google.mlkit:text-recognition-devanagari:16.0.1`), KrutiDev/garbled detector, native OOXML `.docx` generator (`Noto Sans Devanagari` / `Mangal`, `<w:b/><w:bCs/>` Q/A stems, tab-aligned MCQ options), `FileSaveService` logging (`WordDocs/`), and Open/Share controls | `android/app/build.gradle.kts`, `lib/features/header_footer_editor/**`, `lib/features/pdf_to_word/**`, `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`, `test/header_footer_editor_test.dart`, `test/pdf_to_word_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-04 | Zero-RAM Streaming Refactor (500+ Page Safety) | Refactored `FileSaveService` (`saveStreamedFile` / `moveTempFileToOutput` via `File.rename()` + `Stream.pipe()` fallback + `Gal.putImage` path save), `HeaderFooterEditorService` (`processPdfToDisk` & `processImageFilesToDisk` with isolate Vector PDF in-place editing via `IOSink`, 1-page-at-a-time raster cleaning -> `temp_dir/page_0001.jpg`, isolate `buildPdfFromDiskPages` -> `IOSink`, and `finally` temp cleanup), `PdfToWordService` (`convertPdfToDisk` & `convertCleanedPagePathsToDisk` with 15-page digital extraction windows + 1-page OCR -> `IOSink` append to `document_body.xml` -> `docSink.addStream` -> isolate `ZipFileEncoder` file-backed `.docx` creation), and both screens to eliminate in-memory page/byte lists | `lib/core/services/file_save_service.dart`, `lib/features/header_footer_editor/**`, `lib/features/pdf_to_word/**`, `test/header_footer_editor_test.dart`, `test/pdf_to_word_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-04 | PDF Organizer 100+ Page Upgrade | Enhanced `PdfOrganizerScreen` & `PdfAdvancedService` (`lib/features/pdf_advanced/`): added numeric **Go to Page** jump bar (`_scrollController.animateTo` using deterministic `_itemExtent` + 2s target highlight), **Delete Pages by Number** dialog (`_DeletePagesDialog` + `parsePageSelectionDetailed` supporting singletons & ranges like `4, 12, 45-50` with live removed/remaining validation & multi-step **Undo** stack/SnackBar), and fast Syncfusion vector isolate export (`rebuildOrganizedPdfToDisk` calling `document.pages.removeAt(index)` in descending order + chunked `IOSink` streaming -> `FileSaveService.saveStreamedFile` with zero RAM retention) | `lib/features/pdf_advanced/services/pdf_advanced_service.dart`, `lib/features/pdf_advanced/presentation/pdf_organizer_screen.dart`, `test/phase8_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | PDF to Word Full-Width Reflow & Print Page-Saver | Extracted `DocxBuilder` (`lib/features/pdf_to_word/services/docx_builder.dart`) and upgraded `PdfToWordService` / `PdfToWordScreen`: added Smart Paragraph Reflow (`_reflowVisualRows` unwrapping broken PDF lines across 100% width while separating new questions `1.`/`2.`/`Q.`/`प्रश्न`, English↔Devanagari script switches, MCQ options & large paragraph gaps), Compact 4-Option MCQ Rows (`_consolidateCompactMcqOptions` packing 4 short `<18`-char options onto 1 tab-aligned line), narrow `0.4 in` (`576 dxa`) margins, `10.5pt` (`21` half-pt) font, `1.08x` (`259`) / `3pt` (`60`) spacing, and **"2-Column Print Layout (Save 40% Paper)"** toggle emitting `<w:cols w:num="2" w:space="360"/>` in `<w:sectPr>` | `lib/features/pdf_to_word/services/docx_builder.dart`, `lib/features/pdf_to_word/services/pdf_to_word_service.dart`, `lib/features/pdf_to_word/presentation/pdf_to_word_screen.dart`, `test/pdf_to_word_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | Office Converter Dropdown Overflow Fix | Fixed 23px right-edge RenderFlex overflow on `OfficeConverterScreen`'s `Backend Service` `DropdownButtonFormField` (`lib/features/online_tools/presentation/office_converter_screen.dart`): added `isExpanded: true`, `selectedItemBuilder` with `maxLines: 1, overflow: TextOverflow.ellipsis`, and truncated `DropdownMenuItem` labels (`Gotenberg (Self-Hosted / Open Source)` etc.); added 320px narrow-width regression test in `test/phase11_test.dart` | `lib/features/online_tools/presentation/office_converter_screen.dart`, `test/phase11_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | Play Store Release Package & Signing Config | Renamed Android package/namespace & `applicationId` from `com.offlineerp.offlineerp` to `com.secucorelabs.docforge`; moved `MainActivity.kt` to `android/app/src/main/kotlin/com/secucorelabs/docforge/MainActivity.kt` (`FlutterFragmentActivity`) and deleted old `com/offlineerp/`; configured `android/key.properties` release signing in `android/app/build.gradle.kts` (`Properties` + `FileInputStream` with debug fallback when absent) and ignored `android/key.properties` / `*.jks` / `*.keystore` in `.gitignore`; strengthened `android/app/proguard-rules.pro` for ML Kit Devanagari, Syncfusion PDF, Pdfx, Printing, and Flutter plugins; verified R8 `flutter build apk --release` (`219.3MB`), `flutter analyze` (0 issues), & `flutter test` (`102/102`) | `.gitignore`, `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `android/app/src/main/kotlin/com/secucorelabs/docforge/MainActivity.kt`, `test/release_readiness_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | App Branding Update (`PDF Scanner, Word & Editor`) | Updated visible app branding across Android (`android:label="PDF Scanner"` in `AndroidManifest.xml`), iOS (`CFBundleDisplayName` = `PDF Scanner`, `CFBundleName` = `PDF Scanner, Word & Editor`, and `NS*UsageDescription` strings in `ios/Runner/Info.plist`), Flutter (`MaterialApp(title: 'PDF Scanner, Word & Editor')` in `lib/main.dart`, Home AppBar `'PDF Scanner'`, About card `'PDF Scanner, Word & Editor'`, Lock screen `'PDF Scanner Locked'`, Wi-Fi Transfer web dashboard `'PDF Scanner • Offline Wi-Fi Transfer'`, `PermissionService`, Gallery album `'PDF Scanner'`, Backup filenames & default Word names) while keeping internal `DocForgeOutputs/` & `DocForgeSignatures/` storage paths backward-compatible; updated tests & verified `102/102` passing | `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `lib/main.dart`, `lib/core/services/file_save_service.dart`, `lib/core/services/permission_service.dart`, `lib/features/home/presentation/home_dashboard_screen.dart`, `lib/features/settings/**`, `lib/features/wifi_transfer/**`, `lib/features/online_tools/**`, `lib/features/backup/**`, `lib/features/pdf_to_word/presentation/pdf_to_word_screen.dart`, `test/widget_test.dart`, `test/phase6_test.dart`, `test/phase15_test.dart`, `test/release_readiness_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | Google Mobile Ads (Test Ad Mode) | Integrated `google_mobile_ads` (`^7.0.0`) with `MobileAds.instance.initialize()` before `runApp()`, official Android Test App ID (`ca-app-pub-3940256099942544~3347511713`) in `AndroidManifest.xml`, iOS `GADApplicationIdentifier` (`ca-app-pub-3940256099942544~1458002511`) in `Info.plist`, and ProGuard keep rules; built reusable `AdBannerFooter` (`lib/core/widgets/ad_banner_footer.dart`) using Test Banner IDs (`ca-app-pub-3940256099942544/6300978111` Android / `2934735716` iOS), `SafeArea(top: false)`, and `SizedBox.shrink()` offline/error fallback; wired into `Scaffold.bottomNavigationBar` on `MainShellScreen` and primary tool screens; verified `flutter analyze` (0 issues) & `flutter test` (`104/104`) | `pubspec.yaml`, `lib/main.dart`, `lib/core/widgets/ad_banner_footer.dart`, `lib/features/home/presentation/main_shell_screen.dart`, `lib/features/**/presentation/*_screen.dart`, `android/app/src/main/AndroidManifest.xml`, `ios/Runner/Info.plist`, `android/app/proguard-rules.pro`, `test/release_readiness_test.dart`, `PROJECT_PROGRESS.md` |
| 2026-12-05 | AdBannerFooter Strict Height Fix | Fixed layout bug where `AdBannerFooter`'s `Container(alignment: Alignment.center)` lacked an explicit `height:` under bounded `Scaffold.bottomNavigationBar` constraints and expanded vertically to fill the screen: constrained `Container` tightly to `bannerHeight` (`ad.size.height.toDouble()`), wrapped `AdWidget` inside fixed `SizedBox`, added `MediaQuery.removePadding(removeBottom: true)` above `NavigationBar` in `MainShellScreen`, and verified with `Scaffold` layout test (`flutter analyze` 0 issues, `flutter test` `105/105`) | `lib/core/widgets/ad_banner_footer.dart`, `lib/features/home/presentation/main_shell_screen.dart`, `test/release_readiness_test.dart`, `PROJECT_PROGRESS.md` |

---

## Production-Readiness Hardening Pass (Completed)
- [x] **Large File & Memory Safety (OOM Prevention):** Sequential one-file-at-a-time streaming + `Isolate.run` downsampling (max 2480px) in `ImageToPdfService` & `DocumentScannerService`; streamed page-to-disk rendering (`renderPagesStreamed`) in `PdfToImageService`.
- [x] **Deterministic Progress Indicators:** Reusable `ProgressOverlay` showing step-by-step progress (`"Processing page X of Y..."` + percentage bar) across heavy converters, scanner, and PDF toolkit screens.
- [x] **Android 13/14/15 & iOS Permissions Polish:** Centralized `PermissionService` (`permission_handler`) with permanent-denial dialogs offering **"Open App Settings"**, synchronized `ios/Podfile` `PERMISSION_*` macros.
- [x] **Direct Photos Gallery & Downloads Export:** Added `FileSaveService.saveImageToGallery` (`gal`) and `saveToDownloadsOrFiles` (`file_picker`), exposed in Photo Resizer, PDF-to-Images, and Home Dashboard Recent Files menu.
- [x] **Empty States & Corrupt/Locked PDF Handling:** Added `EmptyStateView` with filter-reset CTA and `PdfErrorHelper.validatePdfFile` + user-friendly SnackBar error messages for corrupted or password-protected PDFs.
- [x] **Verification:** `flutter analyze` clean (0 issues), `flutter test` **26/26 tests passing**.

---

## Offline Utilities Addition (Completed)
- [x] **Batch Photo Compressor (`lib/features/photo_resizer/`):**
  - Multi-image gallery selection guarded by `PermissionService.ensurePhotosReadPermission`
  - Sequential compression below a single target KB/MB size using `PhotoResizerService.compressToTarget` (prevents OOM, live `ProgressOverlay`)
  - Export modes: App Folder (saves compressed files + logs each to `FileSaveService`) or ZIP (`archive` `ZipEncoder` + logs `.zip` to `FileSaveService`) + optional Photos Gallery export (`gal`)
- [x] **Offline QR & Barcode Tool (`lib/features/qr_tool/`):**
  - **Scan mode:** Offline camera scanning via `MobileScanner` (`mobile_scanner`), torch/camera switch controls, gallery image scanning via `analyzeImage`, copy to clipboard & save scanned text as `.txt` via `FileSaveService`
  - **Generate mode:** Offline QR rendering via `QrImageView` & `QrGeneratorService.generateQrPngBytes` (`QrPainter`), quick templates (URL, Wi-Fi, Contact), color & resolution options, save PNG to History / Photos Gallery / Downloads or Share
- [x] **Tools Grid & Routing:** Added `batch_photo_compress` (`/tools/batch-photo-compress`) and `qr_barcode` (`/tools/qr-barcode`) to `ToolCatalog.all`, `AppRoutes`, and `AppRouter`

**Files Created / Updated:**
- `lib/features/photo_resizer/services/batch_photo_compressor_service.dart`
- `lib/features/photo_resizer/presentation/batch_photo_compressor_screen.dart`
- `lib/features/qr_tool/services/qr_generator_service.dart`
- `lib/features/qr_tool/presentation/qr_barcode_screen.dart`
- `lib/core/router/app_routes.dart`
- `lib/core/router/app_router.dart`
- `lib/features/tools/domain/tool_definition.dart`
- `test/utilities_test.dart`

**Packages Added:** `archive: ^4.0.9`, `mobile_scanner: ^7.5.0`, `qr_flutter: ^4.1.0`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **29/29 tests passing**.

---

## Smart Connectivity Guard, Offline BG Remover & Passport Sheet Maker (Completed)
- [x] **Smart Connectivity Guard (`lib/core/utils/network_guard.dart`):**
  - Checks active network interface (`connectivity_plus`) + quick DNS / TCP reachability (`InternetAddress.lookup` / `Socket.connect`, with graceful `EPERM`/`EACCES` fallback when Android intentionally omits `INTERNET` permission)
  - Reusable `requireInternet(BuildContext context, {required String featureName})` Material 3 dialog with `"Internet Required: Please turn on Mobile Data or Wi-Fi to use [featureName]"`, **"Open Internet Settings"** (`app_settings` Internet Connectivity panel on Android / Settings on iOS), and **"Retry"**
- [x] **Offline Photo Background Remover (`lib/features/bg_remover/`):**
  - 100% on-device cutout using `image_background_remover` (`BackgroundRemover.instance` ONNX Runtime) with edge threshold, smoothing, and optional pre-crop
  - Background replacement presets: Transparent PNG, White, Sky Blue (`#CBE4F9`), Passport Blue (`#4A90D9`), Red, Slate, and RGB Custom Color picker dialog
  - Exports PNG/JPG to `FileSaveService`, Photos Gallery (`gal`), Downloads/Files, Share, or sends directly into Passport Sheet Maker
- [x] **Passport Photo Sheet & Govt Exam Presets (`lib/features/passport_maker/`):**
  - Indian Govt Exam Presets (`GovtExamPreset`): SSC/UPSC/IBPS Photo (`3.5×4.5 cm, 20–50 KB`), Signature (`10–20 KB`), PAN Card Photo (`20–50 KB`), PAN Signature (`10–50 KB`), and Postcard (`4×6 in, 50–300 KB`)
  - Printable A4 Portrait Sheet Generator (`6`, `8`, `12`, `20` copies at `3.5×4.5 cm` with thin cutting guide borders) exporting both A4 PDF (`pdf`) and 300 DPI A4 JPG (`2480×3508 px`), plus Print Preview (`printing`) and `FileSaveService` logging

**Files Created / Updated:**
- `lib/core/utils/network_guard.dart`
- `lib/features/bg_remover/services/bg_remover_service.dart`
- `lib/features/bg_remover/presentation/bg_remover_screen.dart`
- `lib/features/passport_maker/domain/govt_exam_preset.dart`
- `lib/features/passport_maker/services/passport_maker_service.dart`
- `lib/features/passport_maker/presentation/passport_maker_screen.dart`
- `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`
- `ios/Podfile`, `ios/Runner.xcodeproj/project.pbxproj` (`16.0` for `flutter_onnxruntime`)
- `test/phase7_features_test.dart`

**Packages Added:** `connectivity_plus: ^7.3.1`, `app_settings: ^5.2.0`, `image_background_remover: ^2.0.1`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **35/35 tests passing**, `flutter build apk --debug` passed (`app-debug.apk`).

---

## Phase 8: Advanced PDF Studio (`lib/features/pdf_advanced/`) — Completed
- [x] **PDF Page Organizer (`PdfOrganizerScreen`):** Renders all PDF page thumbnails via `pdfx`, rotates individual or all pages (`90°`/`180°`/`270°` CW) with `Isolate.run` raster rotation & portrait/landscape swap, deletes unwanted pages, drag-and-drop reorders via `ReorderableListView`, and rebuilds the updated PDF via `FileSaveService`.
- [x] **Sensitive Info Redact (`SensitiveRedactScreen`):** Interactive blackout drawing canvas supporting both images (Gallery/Camera) and multi-page PDFs; burns solid black rectangles directly onto pixel buffers in `Isolate.run` (`burnRedactionBoxesIntoImage`) before flattening to non-copyable PDF or JPG so hidden text/numbers cannot be selected or recovered.
- [x] **2-in-1 & 4-in-1 Booklet Print (`BookletNupScreen`):** Combines 2 side-by-side pages or 4 (`2×2`) pages onto each A4 sheet with Landscape/Portrait toggle and optional hairline page borders to save paper.
- [x] **Header, Footer & Page Numbers (`PdfHeaderFooterScreen`):** Stamps Left/Center/Right Header text, Footer text, soft backing band, and `"Page X of Y"` numbering (`Bottom Center`, `Bottom Right`, `Top Right`, or `Hidden`) onto every page.

**Files Created / Updated:**
- `lib/features/pdf_advanced/services/pdf_advanced_service.dart`
- `lib/features/pdf_advanced/presentation/pdf_organizer_screen.dart`
- `lib/features/pdf_advanced/presentation/sensitive_redact_screen.dart`
- `lib/features/pdf_advanced/presentation/booklet_nup_screen.dart`
- `lib/features/pdf_advanced/presentation/pdf_header_footer_screen.dart`
- `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`
- `test/phase8_test.dart`

**Packages Used:** `pdf`, `pdfx`, `printing`, `image`, `file_picker`, `image_picker`, `share_plus`, `flutter_riverpod`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **39/39 tests passing**.

---

## Phase 10: QR + UPI, EXIF Privacy Cleaner & Document Expiry Reminders (Completed)
- [x] **Offline QR & Barcode Scanner + Generator (`lib/features/qr_tool/`):** Extended Generator tab with structured **Plain Text/URL**, **Wi-Fi Login**, **Contact vCard**, and **UPI Payment QR** (`upi://pay?pa=...&pn=...&am=...&cu=INR`) builders + PNG export; extended Scanner result actions with Copy, Open/Share, and Save `.TXT`.
- [x] **EXIF Metadata Viewer & Privacy Cleaner (`lib/features/exif_cleaner/`):** Uses `exif` (`readExifFromBytes`) to inspect GPS coordinates (lat/lng), Camera Make/Model/Lens, capture timestamp, and all raw EXIF tags, plus 1-tap **"Strip Metadata & Save Clean Copy"** (`Isolate.run` baking orientation + clearing EXIF before re-encoding JPG/PNG).
- [x] **Document Expiry Reminders (`lib/features/reminders/`):** Upgraded SQLite schema to v3 (`document_reminders` table); schedules local notifications 15 days and 1 day before expiry via `flutter_local_notifications` + `timezone` (with Android `coreLibraryDesugaring` & manifest receivers); integrated directly into Home Dashboard file menu + badges and dedicated `ExpiryRemindersScreen`.

**Files Created / Updated:**
- `lib/features/qr_tool/services/qr_generator_service.dart`, `lib/features/qr_tool/presentation/qr_barcode_screen.dart`
- `lib/features/exif_cleaner/services/exif_cleaner_service.dart`, `lib/features/exif_cleaner/presentation/exif_cleaner_screen.dart`
- `lib/features/reminders/services/expiry_reminder_service.dart`, `lib/features/reminders/presentation/expiry_reminder_dialog.dart`, `lib/features/reminders/presentation/expiry_reminders_screen.dart`
- `lib/core/database/history_db.dart` (v3), `lib/features/home/presentation/home_dashboard_screen.dart`
- `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`
- `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`
- `test/phase10_test.dart`

**Packages Added:** `exif: ^3.3.0`, `flutter_local_notifications: ^20.1.0`, `timezone: ^0.10.1`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **43/43 tests passing**, `flutter build apk --debug` passed (`app-debug.apk`).

---

## Phase 9: PDF Password Lock/Unlock & Batch Photo Compressor + Zipper (Completed)
- [x] **PDF Password Protector & Unlocker (`lib/features/pdf_security/`):**
  - Uses `syncfusion_flutter_pdf` (`^33.2.13`) inside `Isolate.run` to:
    - Auto-detect whether a selected local PDF is already encrypted (`isPdfLocked`)
    - Encrypt any PDF with an AES-256 or AES-128 open password (`protectPdf`)
    - Decrypt a locked PDF with its current password and write a verified permanent password-free copy (`unlockPdf`)
  - Logs locked/unlocked PDFs via `FileSaveService` (`ProtectedPDFs/`) and supports Downloads & Share export
- [x] **Batch Photo Compressor & Zipper (`lib/features/batch_compressor/`):**
  - Enforces selection of up to **25 images** (`BatchZipService.maxImages = 25`), preset target chips (`50 KB`, `100 KB`, `200 KB`, `500 KB`, `1 MB`) + custom KB/MB input, JPG/PNG format selection
  - Processes sequentially with live `ProgressOverlay` (`"Compressing X of Y..."`)
  - Exports individually to `FileSaveService` / Photos Gallery (`gal`) / Downloads OR bundles into a single `.zip` via `archive`
- [x] **Tools Grid & Routing:** Activated `pdf_security` (`/tools/pdf-security`) and wired `/tools/batch-compressor` (`BatchCompressorScreen`).

**Files Created / Updated:**
- `lib/features/pdf_security/services/pdf_security_service.dart`, `lib/features/pdf_security/presentation/pdf_security_screen.dart`
- `lib/features/batch_compressor/services/batch_zip_service.dart`, `lib/features/batch_compressor/presentation/batch_compressor_screen.dart`
- `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart`
- `test/phase9_test.dart`

**Packages Added:** `syncfusion_flutter_pdf: ^33.2.13`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **46/46 tests passing**.

---

## Phase 11: Internet-Guarded Online Tools (`lib/features/online_tools/`) — Completed
- [x] **Mandatory Connectivity Guard (`requireInternet`):** All 3 Phase 11 screens call `requireInternet(context, featureName: ...)` immediately on open and before executing any network call, prompting offline users to enable Wi-Fi / Mobile Data via Open Internet Settings or Retry.
- [x] **Webpage URL to Clean PDF (`WebpagePdfScreen`):** Fetches articles (`http`), strips navbars, scripts, ads, and cookie banners (`html`), displays editable reader Markdown, and generates clean multi-page PDFs logged via `FileSaveService`.
- [x] **OCR Text Translator (`OcrTranslatorScreen`):** Wired directly from `OfflineOcrScreen` ("Translate Text") + Tools Grid; supports Hindi, English, Marathi, Tamil, Telugu, Bengali, Gujarati & global languages using `translator` or custom LibreTranslate/REST endpoints, and exports Unicode-safe PDFs (`UnicodePdfHelper`) via `FileSaveService`.
- [x] **Online Universal Document Converter (`OfficeConverterScreen`):** Configurable Gotenberg, CloudConvert, or custom REST API endpoint + API key persisted in SQLite `app_settings` for `.docx`, `.xlsx`, `.pptx` ↔ `.pdf`, with transparent explanation of why internet is required for complex Office formatting.

**Files Created / Updated:**
- `lib/features/online_tools/services/unicode_pdf_helper.dart`
- `lib/features/online_tools/services/webpage_to_pdf_service.dart`, `lib/features/online_tools/presentation/webpage_pdf_screen.dart`
- `lib/features/online_tools/services/ocr_translator_service.dart`, `lib/features/online_tools/presentation/ocr_translator_screen.dart`
- `lib/features/online_tools/services/office_converter_service.dart`, `lib/features/online_tools/presentation/office_converter_screen.dart`
- `lib/features/ocr/presentation/offline_ocr_screen.dart` ("Translate Text" button)
- `lib/core/router/app_routes.dart`, `lib/core/router/app_router.dart`, `lib/features/tools/domain/tool_definition.dart` (`ToolCategory.onlineTools`)
- `android/app/src/main/AndroidManifest.xml`, `AGENT_RULES.md`
- `test/phase11_test.dart`

**Packages Added:** `http: ^1.6.0`, `html: ^0.15.7`, `translator: ^1.0.4+1`  
**Verification:** `flutter analyze` clean (0 issues), `flutter test` **50/50 tests passing**.

---

## Final Production Hardening Audit (Phases 1–11) — Completed
- [x] **Memory & Isolate Optimization (OOM Prevention):**
  - Tightened `PdfToImageService._maxRenderDimension` (`3508px` A4 300 DPI ceiling) with sequential streamed page-to-disk writes and `try { ... } finally { await page.close(); }`.
  - Lowered `PdfToolkitService._maxRenderDimension` (`2600px`) for multi-page watermark/signature rebuilds and ensured immediate page disposal per page.
  - Wrapped `ui.Image.dispose()` in `try/finally` in `QrGeneratorService.generateQrPngBytes`, and added UI frame yields (`Future<void>.delayed(Duration.zero)`) between sequential items in `BatchPhotoCompressorService`.
- [x] **Global Phone Gallery & Public Downloads Export:**
  - Created `ExportSettingsNotifier` (`lib/core/services/export_settings_provider.dart`) backed by SQLite `app_settings` (`export_auto_gallery`, `export_auto_downloads`).
  - Integrated `isAutoGalleryEnabled` into `FileSaveService` (`saveBytes`, `saveFile`, with `allowGlobalGalleryAutoSave` duplicate-save guards on callers that explicitly export to Gallery).
  - Added a quick Gallery Auto-Save toggle icon button (`Icons.collections_rounded` / `Icons.collections_outlined`) directly in the Home Dashboard AppBar and a `"Public Gallery & Downloads Export"` settings card in `AppLockSettingsScreen` (requesting `PermissionService.ensureGalleryWritePermission` before enabling).
- [x] **Graceful Error Handling (Corrupt/Encrypted PDFs, Camera Denials & Deleted Files):**
  - Added `PdfErrorHelper.validatePdfFile(...)` to `renderSinglePagePreview`, `mergePdfs`, `extractPages`, and `applyWatermarkAndSignature` in `PdfToolkitService`.
  - Added `PermissionService.handleCameraError` (opening the `"Open App Settings"` dialog on camera permission denials) and wired it into `DocumentScannerScreen`, `IdCardMakerScreen`, and `OfflineOcrScreen`.
  - Added `FileActionResult.isMissingFile` to `FileSaveService` and an automatic `"File Missing from Storage"` cleanup dialog in `HomeDashboardScreen` (`_promptRemoveMissingRecord`) when a user opens, shares, or saves an externally deleted history item.

**Files Created / Updated:**
- `lib/core/services/export_settings_provider.dart`
- `lib/core/services/file_save_service.dart`, `lib/core/services/permission_service.dart`
- `lib/features/settings/presentation/app_lock_settings_screen.dart`
- `lib/features/home/presentation/home_dashboard_screen.dart`
- `lib/features/converters/services/pdf_to_image_service.dart`, `lib/features/pdf_toolkit/services/pdf_toolkit_service.dart`
- `lib/features/qr_tool/services/qr_generator_service.dart`, `lib/features/photo_resizer/services/batch_photo_compressor_service.dart`
- `lib/features/bg_remover/presentation/bg_remover_screen.dart`, `lib/features/exif_cleaner/presentation/exif_cleaner_screen.dart`
- `lib/features/scanner/presentation/document_scanner_screen.dart`, `lib/features/id_card/presentation/id_card_maker_screen.dart`, `lib/features/ocr/presentation/offline_ocr_screen.dart`
- `test/phase12_audit_test.dart`

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **55/55 tests passing**, `flutter build apk --debug` passed (`build/app/outputs/flutter-apk/app-debug.apk`).

---

## Release Readiness (Android & iOS) — Release Ready
- [x] **App Icons & Native Splash (`flutter_launcher_icons` + `flutter_native_splash`):**
  - Added `flutter_launcher_icons: ^0.14.3` (`0.14.4`) and `flutter_native_splash: ^2.4.4` (`2.4.7`) to `pubspec.yaml` with Indigo `#4F46E5` adaptive/iOS icon settings and Light `#F8FAFC` / Dark `#0F172A` Android 12+ & iOS splash screens.
  - Created clean placeholder assets (`assets/branding/app_icon.png`, `assets/branding/app_icon_foreground.png`, `assets/branding/splash_logo.png`) + replacement & regeneration instructions in `assets/branding/README.md`, and executed `dart run flutter_launcher_icons` & `dart run flutter_native_splash:create` to populate Android `mipmap-*` / `drawable*` / `values*-v31` and iOS `Assets.xcassets`.
- [x] **About, Offline Guarantee & Privacy Page (`lib/features/settings/presentation/about_privacy_screen.dart`):**
  - Added `/settings/about-privacy` (`AboutPrivacyScreen`) linked from `AppLockSettingsScreen` (`"About, Offline Guarantee & Privacy"`).
  - Clearly contrasts all active `100% OFFLINE` on-device tools (Phases 1–10: local SQLite, ML Kit OCR, ONNX BG Remover, AES-256 PDF Lock/Unlock, EXIF cleaner, Document Scanner, Biometric App Lock, local Expiry Reminders) against the 3 opt-in `OPT-IN ONLINE` internet-guarded tools (Phase 11: Webpage URL to Clean PDF, OCR Text Translator, Office ↔ PDF Converter) and documents every OS permission transparently.
- [x] **Android Release Minification & ProGuard Keep Rules (`android/app/proguard-rules.pro`):**
  - Enabled `isMinifyEnabled = true`, `isShrinkResources = true`, and `proguardFiles(..., "proguard-rules.pro")` in `android/app/build.gradle.kts`.
  - Added explicit keep rules for Google ML Kit (`com.google.mlkit.**`, `com.google_mlkit_text_recognition.**`, `com.google_mlkit_commons.**`), ONNX Runtime (`ai.onnxruntime.**`, `com.masicai.flutteronnxruntime.**`, native JNI `<methods>`), Document/Barcode scanners, UCrop, Local Notifications, Biometrics, and Play Core deferred-component `-dontwarn` rules.
- [x] **Final Verification:**
  - `flutter analyze` — **0 issues found**.
  - `flutter test` — **58/58 tests passed** (including `test/release_readiness_test.dart`).
  - `flutter build apk --release` — **Passed** with R8 minification (`build/app/outputs/flutter-apk/app-release.apk`).

---

## Phase 14: Smart Scan Modes (`lib/features/smart_scan_modes/`) — Completed
- [x] **Searchable PDF Maker (`SearchablePdfScreen` + `SearchablePdfService`):**
  - Bakes EXIF orientation sequentially per page (`Isolate.run`), runs offline `google_mlkit_text_recognition` (Latin or Devanagari script) to obtain line bounding boxes, and embeds invisible searchable/copyable text underneath each scan image (`PdfColor(0, 0, 0, 0)` + `PdfTextRenderingMode.invisible` fitted using font glyph metrics).
- [x] **Book Split Mode (`BookSplitScreen` + `BookSplitService`):**
  - Lets users queue open two-page spreads, drag an interactive vertical center split divider (`15%–85%` + `Center 50%`), choose Left→Right or Right→Left reading order, and slice pages sequentially into a multi-page PDF via `Isolate.run`.
- [x] **Whiteboard Anti-Glare Filter (`WhiteboardFilterScreen` + `WhiteboardFilterService`):**
  - Local pixel-processing filter (`package:image` inside `Isolate.run`) using downsampled morphological closing + Gaussian background illumination normalization and adaptive contrast stretching with Before/After toggle (`Color Markers` vs `Crisp B&W Ink`, exporting JPG or PDF via `FileSaveService`).

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **62/62 tests passing** (including `test/phase14_test.dart`).

---

## Phase 15: 100% Offline Local Wi-Fi File Transfer (`lib/features/wifi_transfer/`) — Completed
- [x] **Packages & Platform Permissions:** Added `shelf: ^1.4.2` (`1.4.3`), `shelf_router: ^1.1.4` (`1.1.5`), and `network_info_plus: ^6.1.4`; added Android `ACCESS_WIFI_STATE` & `ACCESS_NETWORK_STATE` and iOS `NSLocalNetworkUsageDescription`.
- [x] **Embedded Local HTTP Server (`WifiTransferService`):**
  - Detects Wi-Fi or mobile hotspot IPv4 address (`network_info_plus` + `NetworkInterface` RFC-1918 fallback) and binds `shelf_io` on port `8080` with automatic fallback (`8081`, `8082`, `8083`, `8090`, `0`).
  - Serves an offline Indigo/Slate responsive HTML/CSS/JS dashboard (`GET /`), JSON history catalog (`GET /api/files`), inline preview & download attachment streaming (`GET /files/<id>?download=1`), and drag-and-drop / multi-file upload handler (`POST /api/upload`, supporting raw AJAX upload and `multipart/form-data`) saving `.pdf`/`.jpg`/`.png`/`.webp` directly via `FileSaveService`.
- [x] **Wi-Fi Transfer Screen (`WifiTransferScreen`, `/tools/wifi-transfer`):**
  - Displays live Start/Stop server switch, selectable URL (`http://<device-ip>:<port>`), scannable `qr_flutter` QR code, Copy/Share URL controls, live upload/download transfer feed, and automatic `HttpServer.close(force: true)` cleanup on exit/dispose.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **64/64 tests passing** (including `test/phase15_test.dart`).

---

## Phase 16: Visiting Card Scanner & Offline Expense Tracker — Completed
- [x] **Visiting Card Scanner to Phone Contact (`lib/features/business_card/`):**
  - Added `flutter_contacts: ^2.1.0` plus Android `READ_CONTACTS`/`WRITE_CONTACTS` and iOS `NSContactsUsageDescription` / `PERMISSION_CONTACTS=1`.
  - Runs EXIF-upright normalization + offline `google_mlkit_text_recognition` OCR and parses Name, multiple Phone Numbers, Email, Website, Company Name, and Job Title via local RegEx heuristics (`BusinessCardService.parseBusinessCardText`).
  - Displays editable pre-filled fields, saves directly to the device address book (`FlutterContacts.create`) with permanent-denial App Settings prompt, and exports RFC-2426 `.vcf` vCard files via `FileSaveService`.
- [x] **Offline Receipt & Expense Tracker (`lib/features/expense_scanner/`):**
  - Upgraded `HistoryDb` to v4 creating local SQLite table `expenses` (`id`, `merchantName`, `date`, `category`, `totalAmount`, `receiptPath`).
  - Runs offline OCR + RegEx (`ExpenseScannerService.parseReceiptText`) to extract merchant name, bill date, largest/total payable currency amount, and suggested category (`Food`, `Fuel`, `Travel`, `Office`, `Medical`, `Other`).
  - Interactive confirmation/edit dialog, month navigation with category breakdown chips and total spend, and 1-tap **"Export Report"** generating both a Monthly A4 PDF Statement and CSV Spreadsheet logged via `FileSaveService`.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **68/68 tests passing** (including `test/phase16_test.dart`).

---

## Phase 17: Offline PDF Highlighter & Instant Document Templates — Completed
- [x] **Offline PDF Highlighter & Markup Tool (`lib/features/pdf_annotator/`):**
  - Loads any local PDF (validated with `PdfErrorHelper.validatePdfFile`) and renders pages onto an interactive drawing canvas via `pdfx`.
  - Supports translucent **Highlighter** strokes (Yellow, Green, Pink rendered with `PdfGraphicState(opacity: 0.38)` so PDF text underneath remains crisp), **Fine Pen** ink (Black, Indigo, Red), swipe/tap **Eraser**, Undo / Clear Page, and draggable/editable **Sticky Note Callouts**.
  - Flattens every page sequentially with immediate `page.close()` cleanup and saves annotated PDFs via `FileSaveService` (`AnnotatedPDFs/`).
- [x] **Instant Document Templates Builder (`lib/features/templates/`):**
  - **GST Invoice / Bill Generator:** Seller & Buyer details, GSTIN, dynamic itemized HSN/SAC rows with automatic intrastate `CGST+SGST` or interstate `IGST` calculation, Indian Lakh/Crore amount-in-words converter (`DocumentTemplatesService.amountToWordsInr`), and saved/drawn transparent PNG signature embedding (`SignatureStorageService`).
  - **HRA Rent Receipt Generator:** Tenant, Landlord PAN, rental period, property address, payment mode, amount in words, and dashed `Affix Re. 1 Revenue Stamp` box.
  - **Clean ATS-Friendly Resume Builder:** Single-column ATS-parseable A4 MultiPage layout with Personal Info, Summary, Skills, Experience bullets, and Education saved via `FileSaveService` (`Templates/`).

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **71/71 tests passing** (including `test/phase17_test.dart`).

---

## Phase 18: Offline PDF Compare & Encrypted Backup / Restore — Completed
- [x] **Offline PDF Text Compare (`lib/features/pdf_compare/`):**
  - Picks two local PDFs (Version A & Version B, validated via `PdfErrorHelper.validatePdfFile`), extracts page-tagged lines inside `Isolate.run` using `syncfusion_flutter_pdf` (`PdfTextExtractor.extractTextLines`), and runs a pure-Dart Myers/LCS line diff algorithm (`PdfCompareService.computeLineDiff`).
  - Highlights added lines (`+`) in green and removed lines (`-`) in red with `"Changes Only"` filter and generates a downloadable A4 Comparison Summary PDF logged via `FileSaveService` (`PdfComparisons/`).
- [x] **Encrypted Offline Backup & Restore (`lib/features/backup/`):**
  - Added `encrypt: ^5.0.3` alongside `archive: ^4.0.9`.
  - Exports all SQLite tables (`history_files`, `app_settings`, `document_reminders`, `expenses`), `docforge_offline.db` when present, and all documents/signatures under `DocForgeOutputs/` & `DocForgeSignatures/` into a single ZIP compressed archive encrypted with AES-256-GCM + PBKDF2 key stretching (`DFBK1` magic + 16-byte random salt + 12-byte IV), saved to Downloads/Files or Share sheet.
  - Restores `.dfbak` archives 100% offline onto another device with wrong-password rejection, path-traversal guards, automatic cross-device `DocForgeOutputs/` & `DocForgeSignatures/` SQLite path remapping, and live Riverpod state invalidation; also linked directly inside Settings (`AppLockSettingsScreen`).
- [x] **Zero External AI/Cloud Audit:** Verified `pubspec.yaml` and `lib/` contain zero Firebase, Supabase, Sentry, Crashlytics, Mixpanel, OpenAI, Anthropic, or external AI/cloud SDKs.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **74/74 tests passing** (including `test/phase18_test.dart`).

---

## Header & Footer Editor (PDF & Image) — Completed
- [x] **Dual File Input & Interactive Live Preview (`lib/features/header_footer_editor/`):**
  - Accepts both multi-page PDFs (validated with `PdfErrorHelper.validatePdfFile`, rendered cleanly page-by-page via `pdfx` with immediate `page.close()`) and single/multiple JPG/PNG images.
  - Interactive live preview canvas (`HeaderFooterEditorScreen`) renders shaded overlays and two draggable horizontal guide bars synced directly with **Top Header Zone (0%–25%)** and **Bottom Footer Zone (0%–25%)** sliders, plus live `{page}` / `{total}` text preview.
- [x] **Three Offline Action Modes (`HeaderFooterEditorService`):**
  - **Mode A — Remove / Blank Only:** Burns solid White or **Auto-Match Page Background Color** (median border pixel sampler via `Isolate.run`) directly into target image pixels (`package:image`) so erased headers/footers cannot be copied or recovered.
  - **Mode B — Replace with Custom Header / Footer:** Blanks existing margin zones cleanly, then stamps custom Header/Footer text supporting `{page}` & `{total}` tokens, Left/Center/Right alignment, Font Size (`8–24 pt`), Bold toggle, and Color presets (`Black`, `Slate`, `Indigo`, `Red`).
  - **Mode C — Add Without Erasing:** Leaves underlying top/bottom pixels intact while stamping custom margin text.
- [x] **Page Scope & Permanently Flattened Export:**
  - Supports **All Pages**, **Current Page Only**, and **Custom Page Range** (e.g., `2-10`, powered by `PdfToImageService.parsePageRange`).
  - Exports flattened **PDF** (rasterized via `printing` when available) or **JPG / PNG** pages logged directly into `FileSaveService` (`HeaderFooterEditor/`) with History, Gallery/Downloads, and Share Sheet support.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **82/82 tests passing** (including `test/header_footer_editor_test.dart`).

---

## Watermark Blanker Upgrade & Layout-Preserving PDF to Hindi Word (`.docx`) — Completed
- [x] **Part 1 — Header & Footer Editor Built-in Watermark Blanker (`lib/features/header_footer_editor/`):**
  - Added **Remove / Blank Watermark** toggle + **Watermark Removal Strength** slider (`_cleanPageImageSync` via `Isolate.run` + `package:image`) turning faint grey and colored diagonal/center stamps `#FFFFFF` while reinforcing dark text strokes.
  - Added **Custom Box Blanker** (`ManualBlankBox` whiteout rectangles drawn directly on the preview canvas with **Apply to All Pages** vs **Current Page Only**, Undo Box, and Clear Boxes).
  - Added draggable **Before / After Split Preview** (`_RightHalfClipper` + original/cleaned overlay badges) and **Direct Export to Hindi Word (.docx)** button right alongside **Save Clean PDF**.
- [x] **Part 2 — Exact Layout-Preserving PDF to MS Word (`.docx`) Converter (`lib/features/pdf_to_word/`):**
  - **Strict Reading-Order & Q/A Lock (`PdfToWordService.reconstructPageLayout`):** Page-by-page isolation (`<w:br w:type="page"/>`), `Single Column` (strict top-to-bottom `Y` sort with 6px vertical tolerance clustering + Word tab stops for `(A)... (B)...`), `2-Column Exam Paper` (`X < 48%` Left Column first, `X >= 48%` Right Column second), and Header/Footer Auto-Ignore + Custom Blank Box filtering.
  - **Dual Hindi Extraction Pipeline:** **Engine A** (`syncfusion_flutter_pdf` Digital Unicode text & `bounds`) and **Engine B** (`google_mlkit_text_recognition` `TextRecognitionScript.devanagiri` + Android `com.google.mlkit:text-recognition-devanagari:16.0.1` + optional watermark pre-cleaning), with automatic fallback (`looksLikeLegacyHindiFontOrGarbled`) for scanned or legacy KrutiDev/Chanakya PDFs.
  - **Native UTF-8 OpenXML Generator (`archive`):** Builds valid `[Content_Types].xml`, `_rels/.rels`, `word/_rels/document.xml.rels`, `word/styles.xml`, and `word/document.xml` configured for `Noto Sans Devanagari` / `Mangal`, bold `<w:b/><w:bCs/>` detection for `प्रश्न` / `Q.` / `1.` / `उत्तर` / `Ans`, and tab-aligned MCQ options.
  - Wired `/tools/pdf-to-word` (`PdfToWordScreen`) in `AppRoutes`, `AppRouter`, `ToolCatalog`, and `FileSaveService` (`WordDocs/`) with immediate **"Open in Word"** & **"Share .docx"** actions.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **91/91 tests passing** (including `test/header_footer_editor_test.dart` and `test/pdf_to_word_test.dart`).

---

## Zero-RAM Disk-Backed Streaming Architecture (500+ Page Safety) — Completed
- [x] **`FileSaveService` Direct File-Stream Saving (`lib/core/services/file_save_service.dart`):**
  - Added `saveStreamedFile` and `moveTempFileToOutput` aliases accepting a temp `File`, attempting atomic `File.rename()` into `getApplicationDocumentsDirectory()/DocForgeOutputs/` with cross-volume `sourceFile.openRead().pipe(targetFile.openWrite())` streaming fallback, immediate temp file deletion, SQLite history insertion, and zero-RAM `Gal.putImage(finalFile.path)` Gallery auto-save.
- [x] **`HeaderFooterEditorService` Zero-RAM Disk Processing (`lib/features/header_footer_editor/`):**
  - **Vector Mode (`processPdfToDisk` when Watermark Blanker OFF & PDF output):** Opens input PDF inside `Isolate.run()`, blanks margins/boxes and stamps custom headers/footers in-place with `syncfusion_flutter_pdf`, streams output chunks to disk via `IOSink`, and exits isolate immediately for OS heap reclamation.
  - **Raster / Watermark Cleaner Mode (`processPdfToDisk` / `processImageFilesToDisk`):** Processes strictly 1 page at a time (`page.close()` -> watermark/margin clean -> write `workDir/page_0001.jpg` -> release pixel buffers), then streams pages from disk one by one inside `Isolate.run()` (`buildPdfFromDiskPages`) via `IOSink` to the output PDF, deleting `workDir` in `finally`. `HeaderFooterEditorScreen` holds only lightweight file path refs (`_imageInputs`) instead of decoded gallery buffers.
- [x] **`PdfToWordService` Zero-RAM Disk Streaming (`lib/features/pdf_to_word/`):**
  - `convertPdfToDisk` & `convertCleanedPagePathsToDisk` process 1 page at a time (15-page digital isolate windows + lazy per-page `pdfx` Devanagari OCR with immediate temp image cleanup), appending each page's OOXML paragraphs directly to `document_body.xml` via `IOSink`, piping into `word_document.xml` via `addStream`, packing the `.docx` directly to disk inside `Isolate.run()` using `ZipFileEncoder` (`encoder.addFileSync` streaming `InputFileStream` -> `OutputFileStream`), and deleting all working directories in `finally`.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **95/95 tests passing** (verifying Vector & Raster `IOSink` PDF streaming, `ZipFileEncoder` `.docx` assembly, and temp directory cleanup in `test/header_footer_editor_test.dart` and `test/pdf_to_word_test.dart`).

---

## PDF Page Organizer 100+ Page Jump, Range Delete & Vector Export — Completed
- [x] **Go to Page Jump Bar (`PdfOrganizerScreen` in `lib/features/pdf_advanced/`):**
  - Added numeric `Go to page # (1–N)` input + **Jump** button at the top of `PdfOrganizerScreen`, scrolling smoothly (`_scrollController.animateTo` using fixed `_itemExtent = 96.0`) directly to any page card in 100+ page PDFs and highlighting it for 2 seconds with an Indigo border tint.
- [x] **Delete Pages by Number Dialog & Undo (`_DeletePagesDialog` + `PdfAdvancedService.parsePageSelectionDetailed`):**
  - Added **Delete Pages** button opening `_DeletePagesDialog` supporting numbers & comma-separated ranges (`5` or `4, 12, 45-50`), live syntax/range validation showing removed & remaining page counts, minimum 1-page guard, and a multi-step Undo stack (`Icons.undo_rounded` AppBar action + SnackBar `UNDO` CTA).
- [x] **Fast Disk-Streamed Vector Export (`PdfAdvancedService.rebuildOrganizedPdfToDisk`):**
  - Runs `syncfusion_flutter_pdf` inside `Isolate.run()` calling `document.pages.removeAt(index)` in strictly descending index order (plus in-place rotation / vector template reorder fallback) and streams chunks via `IOSink` straight into `FileSaveService.saveStreamedFile` (`OrganizedPDFs/`) without caching full PDF bytes in RAM (`_savedRecord`-backed lazy Print/Downloads/Share).

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **98/98 tests passing** (including 150-page `< 2s` Syncfusion vector deletion test and 140-page Go-to-Page Jump + Delete Pages + UNDO widget tests in `test/phase8_test.dart`).

---

## PDF to Word Full-Width Reflow & Print Page-Saver (`docx_builder.dart`) — Completed
- [x] **Smart Paragraph Reflow (`PdfToWordService._reflowVisualRows`):**
  - Unwraps broken visual PDF lines inside the same question stem or Hindi translation into single continuous 100%-width Word `<w:p>` paragraphs (resolving soft English hyphenation seamlessly).
  - Starts a new paragraph only on question/answer markers (`1.`, `2.`, `Q.`, `प्रश्न`, `उत्तर`, `Ans`), English ↔ Hindi Devanagari script switches (`_dominantScript`), MCQ options (`(a)`–`(d)`), multi-tabbed rows, or large vertical paragraph gaps.
- [x] **Compact MCQ Options Row (`PdfToWordService._consolidateCompactMcqOptions`):**
  - Detects consecutive `(a)–(d)` / `(A)–(D)` / `(1)–(4)` / `(क)–(घ)` options across 1–4 lines when all 4 options are `< 18` chars each and packs them onto **one single tab-spaced row** (`0.0`, `0.25`, `0.50`, `0.75`).
- [x] **Print Layout & Page-Saver Options (`DocxBuilder` in `lib/features/pdf_to_word/services/docx_builder.dart` + `PdfToWordScreen`):**
  - Configured narrow `0.4 in` (`576 dxa`) margins in `<w:pgMar>`, compact `1.08x` (`259`) line spacing with `3pt` (`60` twips) after-paragraph spacing, and `10.5pt` (`21` half-pts) font size across `styles.xml` and `document.xml`.
  - Added **"2-Column Print Layout (Save 40% Paper)"** toggle emitting `<w:cols w:num="2" w:space="360"/>` in `<w:sectPr>` and automatically scaling tab stops cleanly within active column width.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **102/102 tests passing** (including Smart Paragraph Reflow / Print Layout in `test/pdf_to_word_test.dart` and the 320px narrow-width `OfficeConverterScreen` dropdown overflow regression test in `test/phase11_test.dart`).

---

## Google Play Store Release Package, Signing & ProGuard Config — Completed
- [x] **Android Package & Namespace Migration (`com.secucorelabs.docforge`):**
  - Updated `namespace` and `applicationId` in `android/app/build.gradle.kts` to `"com.secucorelabs.docforge"`.
  - Moved `MainActivity.kt` (`FlutterFragmentActivity`) into `android/app/src/main/kotlin/com/secucorelabs/docforge/MainActivity.kt` with `package com.secucorelabs.docforge`, deleted legacy `android/app/src/main/kotlin/com/offlineerp/`, and audited all `AndroidManifest.xml` files (main, debug, profile) confirming zero hardcoded legacy `offlineerp` package/provider references.
- [x] **Release Keystore Signing & Secrets Protection (`key.properties`):**
  - Configured `Properties` + `FileInputStream` loading `android/key.properties` in `android/app/build.gradle.kts` with `signingConfigs.create("release")` and automatic fallback to `debug` when `key.properties` is absent.
  - Added `android/key.properties`, `*.jks`, and `*.keystore` to `.gitignore`.
- [x] **R8 / ProGuard Rules (`android/app/proguard-rules.pro`):**
  - Kept Google ML Kit (`com.google.mlkit.**`, `com.google.mlkit.vision.text.devanagari.**`, `com.google_mlkit_text_recognition.**`), Syncfusion PDF (`com.syncfusion.**`), `pdfx` (`io.scer.pdfx.**`), `printing` (`net.nfet.flutter.printing.**`), `open_filex`, `share_plus`, `flutter_contacts`, and ONNX Runtime native classes cleanly under `isMinifyEnabled = true` & `isShrinkResources = true`.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **102/102 tests passing** (including Play Store package/signing/ProGuard assertions in `test/release_readiness_test.dart`), and `flutter build apk --release` succeeded (`build/app/outputs/flutter-apk/app-release.apk`, `219.3MB`).

---

## App Branding Update (`PDF Scanner, Word & Editor`) — Completed
- [x] **Android & iOS Launcher / Bundle Names:**
  - Set `android:label="PDF Scanner"` in `android/app/src/main/AndroidManifest.xml` so home screen icons never truncate.
  - Set `CFBundleDisplayName` to `PDF Scanner`, `CFBundleName` to `PDF Scanner, Word & Editor`, and updated all `NS*UsageDescription` prompts in `ios/Runner/Info.plist`.
- [x] **Flutter UI, Wi-Fi Dashboard & Backward-Compatible Exports:**
  - Updated `MaterialApp(title: 'PDF Scanner, Word & Editor')` in `lib/main.dart`, Home AppBar (`'PDF Scanner'`), `AboutPrivacyScreen` (`'PDF Scanner, Word & Editor'`), `AppLockGate` (`'PDF Scanner Locked'`), Biometric/Permission rationales, `WebpagePdfScreen` / `User-Agent`, `PDF_Scanner_Backup_*.dfbak` & `PDF_Scanner_Hindi_Word`, Gallery album (`'PDF Scanner'`), and Wi-Fi Transfer web dashboard (`'PDF Scanner • Offline Wi-Fi Transfer'`).
  - Preserved internal storage roots `DocForgeOutputs/` and `DocForgeSignatures/` (`FileSaveService`, `HistoryDb`, `SignatureStorageService`, `BackupService`) so existing saved files & backups remain 100% intact.

**Verification:** `flutter analyze` clean (0 issues), `flutter test` **102/102 tests passing** (`widget_test.dart`, `phase6_test.dart`, `phase15_test.dart`, `release_readiness_test.dart` updated and verified).

---

## Google Mobile Ads Integration (Test Ad Mode) — Completed
- [x] **Dependencies, Initialization & Platform Config:**
  - Added `google_mobile_ads: ^7.0.0` in `pubspec.yaml` and called `await MobileAds.instance.initialize()` safely inside `try/catch` before `runApp()` in `lib/main.dart`.
  - Added Google's official Android Test App ID (`ca-app-pub-3940256099942544~3347511713`) in `android/app/src/main/AndroidManifest.xml`, iOS `GADApplicationIdentifier` (`ca-app-pub-3940256099942544~1458002511`) in `ios/Runner/Info.plist`, and ProGuard keep rules for `com.google.android.gms.ads.**` and `io.flutter.plugins.googlemobileads.**` in `android/app/proguard-rules.pro`.
- [x] **Reusable Safe `AdBannerFooter` (`lib/core/widgets/ad_banner_footer.dart`):**
  - Uses official Test Banner Ad Unit IDs (`ca-app-pub-3940256099942544/6300978111` on Android, `ca-app-pub-3940256099942544/2934735716` on iOS via `AdBannerFooter.resolveTestAdUnitId`), wrapped in `SafeArea(top: false)`, collapsing gracefully to `SizedBox.shrink()` when offline, on ad-load error, or in headless/desktop tests.
- [x] **Primary Screen Placement (Non-Intrusive `Scaffold.bottomNavigationBar`):**
  - Placed `AdBannerFooter` above `NavigationBar` inside `MainShellScreen.bottomNavigationBar` (covering Home Dashboard & All Offline Tools) and inside `Scaffold.bottomNavigationBar` across primary tool screens (`HeaderFooterEditorScreen`, `PdfToWordScreen`, `PdfOrganizerScreen`, `DocumentScannerScreen`, `IdCardMakerScreen`, `PhotoResizerScreen`, `BatchPhotoCompressorScreen`, `ImageToPdfScreen`, `PdfToImageScreen`, `DocToPdfScreen`, `PdfMergeScreen`, `PdfSplitScreen`, `PdfSignWatermarkScreen`, `OfflineOcrScreen`, `SearchablePdfScreen`, `BookSplitScreen`, `WhiteboardFilterScreen`, `WifiTransferScreen`, `PdfAnnotatorScreen`, `PdfCompareScreen`, `BackupRestoreScreen`, `QrBarcodeScreen`, `ExpenseTrackerScreen`, `BusinessCardScreen`, `TemplatesHubScreen`, `ExpiryRemindersScreen`, `BgRemoverScreen`, `PassportMakerScreen`, `PdfSecurityScreen`, `BatchCompressorScreen`, `ExifCleanerScreen`, `SensitiveRedactScreen`, `BookletNupScreen`, `PdfHeaderFooterScreen`, `OcrTranslatorScreen`, `WebpagePdfScreen`, `OfficeConverterScreen`).

**Verification:** `flutter analyze` clean (0 issues) and `flutter test` **105/105 tests passing** (including manifest/Info.plist/ProGuard checks, platform test ID resolution, offline `MainShellScreen` + `AdBannerFooter` collapse tests, and strict `50px` `Scaffold.bottomNavigationBar` height constraint regression test in `test/release_readiness_test.dart`).

### Bug Fix — Strict `AdBannerFooter` Height & `NavigationBar` Safe-Area Stacking
- [x] Constrained `_buildBannerFrame` in `lib/core/widgets/ad_banner_footer.dart` so `Container` sets an explicit `height: bannerHeight` (`ad.size.height.toDouble()` with `50.0` fallback) and `color: Theme.of(context).scaffoldBackgroundColor`, preventing `Align` inside `Scaffold.bottomNavigationBar` from expanding to full viewport height when loaded.
- [x] Kept `MainShellScreen.bottomNavigationBar` inside `Column(mainAxisSize: MainAxisSize.min)` above `NavigationBar`, using `MediaQuery.removePadding(removeBottom: true)` on `AdBannerFooter` so `NavigationBar` owns bottom system-bar padding without extra gap between the ad banner and tabs.
- [x] Verified zero `Stack` overlays or `extendBody` usages across all `Scaffold.bottomNavigationBar` tool screens (`PdfToWordScreen`, `PdfOrganizerScreen`, `WifiTransferScreen`, `HeaderFooterEditorScreen`, etc.).
