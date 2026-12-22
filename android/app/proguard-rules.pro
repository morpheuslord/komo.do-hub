# R8 rules for Komodo Hub. The Flutter Gradle plugin adds the rules the
# Flutter embedding needs; plugins ship their own consumer rules.

# Strip Android logging from release builds.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
    public static int w(...);
    public static boolean isLoggable(java.lang.String, int);
}

# Keep the activity named in the manifest.
-keep class com.morpheuslord.komodohub.MainActivity { *; }

# Play Core is referenced by the Flutter embedding for deferred components,
# which this app doesn't use.
-dontwarn com.google.android.play.core.**

# Obfuscate everything else, and move it into one package.
-repackageclasses ''
-allowaccessmodification
-renamesourcefileattribute SourceFile
-keepattributes SourceFile,LineNumberTable
