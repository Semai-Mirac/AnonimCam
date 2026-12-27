# AnonimCam R8 / ProGuard kuralları (ML Kit, CameraX ve Güvenli Kasa)
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.mlkit.**

-keep class androidx.camera.** { *; }
-dontwarn androidx.camera.**

# EncryptedSharedPreferences / Tink (flutter_secure_storage)
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**
