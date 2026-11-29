# Keep Genta Alarm native entry points, widget provider, and broadcast receivers
-keep class com.alarm.sync.sync_alarm.** { *; }

# Keep Flutter embedding & plugin entry points
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Flutter Play Store deferred components (not bundled unless configured)
-dontwarn com.google.android.play.core.**

# Keep notification & alarm manager reflection classes
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class dev.fluttercommunity.plus.androidalarmmanager.** { *; }
-keep class com.google.gson.** { *; }
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
