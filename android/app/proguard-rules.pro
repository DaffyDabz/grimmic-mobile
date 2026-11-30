# ONNX Runtime is reached from native code through JNI, so nothing in Dart
# or Java references these classes by name and the shrinker removes them.
# The failure is not a missing-class error at build time: it is a crash at
# run time, deep in a native worker thread, reading
#   JNI DETECTED ERROR IN APPLICATION: java_class == null
# which says nothing about what was actually removed.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# The plugin's own Java side, for the same reason.
-keep class io.masicai.flutter_onnxruntime.** { *; }
-dontwarn io.masicai.flutter_onnxruntime.**
