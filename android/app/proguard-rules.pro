# Preserve Kotlin <-> C++ JNI bridge classes and methods invoked via GetStaticMethodID / external calls
-keep class com.example.pokemon.EmulatorBridge {
    *;
}
-keepclassmembers class com.example.pokemon.EmulatorBridge {
    *;
}

-keep class com.example.pokemon.SafStorageHelper {
    *;
}
-keepclassmembers class com.example.pokemon.SafStorageHelper {
    *;
}

# Preserve @Keep annotated classes and members
-keepattributes *Annotation*
-keep @androidx.annotation.Keep class * {
    *;
}
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}
