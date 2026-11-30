# AGENT_RULES.md — DocForge Offline

Mandatory engineering rules for **DocForge Offline** (100% offline, cross-platform Android & iOS Flutter application). Every contributor and AI agent working in this repository MUST follow these rules without exception.

---

## 1. Preserve Existing Working Features
- **Never rewrite, refactor away, or delete existing working features, screens, providers, database tables, or routes** unless the user explicitly requests it.
- Extend functionality additively using modular files, cleanly separated services/providers, and backward-compatible schema migrations.

## 2. Read `PROJECT_PROGRESS.md` Before Every Task
- **Always read `PROJECT_PROGRESS.md` before starting any task** to inspect:
  - Currently completed phases and features
  - Existing folder/file structure
  - State management providers/controllers
  - Defined navigation routes
  - Registered packages and native platform configurations

## 3. Offline-First Architecture (with Guarded Phase 11 Online Tools)
- **Zero cloud SDKs or telemetry**: Never integrate Firebase, Supabase, Sentry, Crashlytics, Google Analytics, Mixpanel, or forced login/telemetry SDKs.
- All Phases 1–10 tools (document scanning, PDF manipulation, image resizing/compression, OCR, EXIF cleaning, SQLite database storage, expiry reminders, and Biometric/PIN lock) MUST execute **100% locally on-device**.
- Opt-in network tools in `lib/features/online_tools/` (Phase 11: Webpage to PDF, OCR Translator, Office API Converter) MUST check connectivity via `requireInternet(context)` first and only make HTTP requests when explicitly triggered by the user.

## 4. Clean Cross-Platform Support (Android & iOS)
- Every feature, file picker, camera/scanner flow, share sheet, biometric lock, and local storage path MUST work cleanly on **both Android and iOS**.
- Keep platform-specific configurations (`android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle*`, `ios/Runner/Info.plist`, `ios/Podfile`) synchronized whenever adding permissions or native plugins (camera, photo library, storage/files, Face ID/biometrics).
- Handle platform differences gracefully (e.g., iOS `NSPhotoLibraryUsageDescription`, `NSCameraUsageDescription`, `NSFaceIDUsageDescription`; Android scoped storage / minSdk requirements).

## 5. Mandatory `PROJECT_PROGRESS.md` Updates
- **After completing any feature, phase milestone, or bug fix**, you MUST update `PROJECT_PROGRESS.md` before finishing your response, documenting:
  - Updated checklist status (`[ ]` -> `[x]` or in-progress notes)
  - Created or modified files
  - Added or updated routes
  - Packages added/used (from `pubspec.yaml`)
  - Architecture notes, providers/services added, and current overall status

## 6. Code & UX Quality Standards
- Validate inputs and handle edge cases (empty files, corrupt PDFs, canceled pickers, insufficient permissions, zero-byte targets).
- Ensure responsive layouts across phones and tablets, respecting safe areas, dark/light themes, and offline-first user feedback (clear error messages, local file saving confirmation, and SQLite history logging).
