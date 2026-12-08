# Flutter Proguard Rules

# Keep Flutter embedding classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }

# Flutter embedding references optional Play Core deferred-component classes;
# suppress R8 missing-class warnings instead of bundling com.google.android.play:core.
-dontwarn com.google.android.play.core.**
