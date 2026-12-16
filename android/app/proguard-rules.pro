# Flutter's Gradle plugin contributes the engine/embedding keep rules, so app
# Dart code (AOT-compiled) is unaffected by R8. These keeps cover the native
# side of plugins that use reflection / annotations.

# flutter_secure_storage
-keep class com.it_nomads.fluttersecurestorage.** { *; }
# local_auth (BiometricPrompt / crypto)
-keep class androidx.biometric.** { *; }

# Keep file names and URLs out of Android plugin diagnostics.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
    public static int w(...);
}
