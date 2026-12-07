# DocForge Offline — Android Release ProGuard / R8 Keep Rules
# Preserves JNI classes, ML Kit models/recognizers, ONNX Runtime natives,
# local notifications, CameraX/Barcode scanner, and Flutter engine bindings.

# --- Flutter Wrapper & Embedding ---
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-dontwarn com.google.android.play.core.**

# --- Google ML Kit (Offline OCR + Devanagari + Document Scanner + Commons + Play Services Tasks) ---
-keep class com.google_mlkit_text_recognition.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google.mlkit.** { *; }
-keepclassmembers class com.google.mlkit.** { *; }
-keep class com.google.mlkit.vision.text.devanagari.** { *; }
-keep class com.google.android.odml.** { *; }
-keep class com.google.android.gms.common.** { *; }
-keep class com.google.android.gms.tasks.** { *; }
-keep class com.google.android.datatransport.** { *; }
-keep class com.google.firebase.components.** { *; }
-dontnote com.google.mlkit.**
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**

# --- PDF Rendering, Printing, Syncfusion & File / Share Plugins ---
-keep class com.syncfusion.** { *; }
-dontwarn com.syncfusion.**
-keep class io.scer.pdfx.** { *; }
-keep class net.nfet.flutter.printing.** { *; }
-keep class com.crazecoder.openfile.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }
-keep class co.quis.flutter_contacts.** { *; }

# --- Google Mobile Ads (AdMob Banner) ---
-keep class com.google.android.gms.ads.** { *; }
-keep class io.flutter.plugins.googlemobileads.** { *; }

# --- ONNX Runtime & Offline Photo Background Remover ---
-keep class ai.onnxruntime.** { *; }
-keepclassmembers class ai.onnxruntime.** { *; }
-keep class com.masicai.flutteronnxruntime.** { *; }
-keepclassmembers class com.masicai.flutteronnxruntime.** { *; }
-keepclasseswithmembers class * {
    native <methods>;
}
-dontwarn ai.onnxruntime.**

# --- Document Scanner, Barcode Scanner & Image Cropper ---
-keep class com.websitebeaver.cunning_document_scanner.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.yalantis.ucrop.** { *; }
-dontwarn com.yalantis.ucrop.**

# --- Local Notifications & SQLite / Biometrics ---
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keepclassmembers class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.gson.** { *; }
-keep class androidx.biometric.** { *; }
