# DocForge Offline — App Icon & Native Splash Assets

This folder holds the source artwork used by `flutter_launcher_icons` and `flutter_native_splash` (configured in `../../pubspec.yaml`).

## Included Clean Placeholders
- `app_icon.png` (`1024x1024`, opaque Indigo `#4F46E5` background — used for iOS App Store icon & Android legacy mipmaps).
- `app_icon_foreground.png` (`1024x1024`, transparent PNG keeping the document-shield emblem inside Android's 66% adaptive safe zone).
- `splash_logo.png` (`768x768`, transparent PNG centered emblem rendered on light `#F8FAFC` / dark `#0F172A` splash screens).

## Replacing With Final Store Artwork
1. Export your final `1024x1024` PNGs using the exact filenames above (ensure `app_icon.png` has **no alpha channel** for App Store Connect compliance, and keep important graphics within the center 66% of `app_icon_foreground.png`).
2. Run both generators from the project root:
   ```bash
   flutter pub get
   dart run flutter_launcher_icons
   dart run flutter_native_splash:create
   ```
3. Verify generated platform files under:
   - Android: `android/app/src/main/res/mipmap-*`, `drawable*/launch_background.xml`, `values-v31/styles.xml`
   - iOS: `ios/Runner/Assets.xcassets/AppIcon.appiconset`, `LaunchImage.imageset`, `ios/Runner/Base.lproj/LaunchScreen.storyboard`
