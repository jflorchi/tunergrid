# kotlinx.serialization
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.**
-keepclassmembers class **$$serializer { *; }
-keepclasseswithmembers class io.paratek.tunergrid.data.model.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# libVLC uses JNI
-keep class org.videolan.libvlc.** { *; }
