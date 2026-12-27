# BelloNime R8 keep rules (batch 6 fondasi).
# Konservatif: lebih baik APK sedikit lebih besar daripada class refleksi
# kepotong dan player/webview/updater mati di perangkat.

# Atribut yang dibutuhkan refleksi dan Kotlin metadata
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod
-keepattributes RuntimeVisibleAnnotations, RuntimeVisibleParameterAnnotations

# Kode aplikasi sendiri (MainActivity bridge, NotificationCheckJobService)
-keep class com.bellonime.** { *; }

# Flutter embedding dan plugin registrant (dipanggil lewat refleksi)
-keep class io.flutter.** { *; }
-keep class * extends io.flutter.embedding.engine.plugins.FlutterPlugin { *; }

# flutter_inappwebview: bridge JavaScript dan handler native
-keep class com.pichillilorenzo.flutter_inappwebview.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# video_player_android memakai AndroidX Media3 (ExoPlayer)
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# WorkManager / JobScheduler yang mereferensikan class lewat nama
-keep class * extends androidx.work.ListenableWorker { *; }
-keep class * extends android.app.job.JobService { *; }

# Flutter deferred components reference Play Core classes that are not bundled.
-dontwarn com.google.android.play.core.**
