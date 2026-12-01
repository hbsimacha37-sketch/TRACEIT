# Flutter wrapper
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# Flutter Background Service
-keep class id.flutter.flutter_background_service.** { *; }
-keep class com.ryanheise.** { *; }

# Permission handler
-keep class com.baseflow.permissionhandler.** { *; }

# Geolocator
-keep class com.baseflow.geolocator.** { *; }

# Camera
-keep class io.flutter.plugins.camera.** { *; }

# device_info_plus
-keep class dev.fluttercommunity.plus.device_info.** { *; }

# battery_plus
-keep class dev.fluttercommunity.plus.battery.** { *; }

# flutter_local_notifications
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# audioplayers
-keep class xyz.luan.audioplayers.** { *; }

# OkHttp / HTTP
-dontwarn okhttp3.**
-dontwarn okio.**
-keep class okhttp3.** { *; }
-keep class okio.** { *; }

# Kotlin
-keep class kotlin.** { *; }
-dontwarn kotlin.**

# Android Device Admin
-keep class com.traceit.app.TraceAdminReceiver { *; }
-keep class com.traceit.app.SmsReceiver { *; }
-keep class com.traceit.app.BootReceiver { *; }

# General reflection safety
-keepattributes *Annotation*
-keepattributes Signature
-keepattributes Exceptions
