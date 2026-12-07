# Release builds are shrunk by R8. Without these rules R8 broke the QR scanner on a real phone
# (NullPointerException inside mobile_scanner's method channel -> "Camera unavailable").
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class kotlinx.coroutines.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class androidx.camera.** { *; }
-dontwarn kotlinx.coroutines.**
