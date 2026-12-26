# Default ProGuard/R8 rules. Release builds keep minification off for now, but
# the rules below are required if it is ever enabled:
#  - WorkManager instantiates workers reflectively by class name.
#  - Worker/ViewModel constructors are looked up by AndroidX factories.
-keep class com.pengstem.baidunetgo.service.** { *; }
-keep class com.pengstem.baidunetgo.ui.AppViewModel { *; }
-keep class com.pengstem.baidunetgo.BaiduNetGoApplication { *; }
# kotlinx-serialization JSON builders and Coil keep their own rules via consumer
# ProGuard files shipped in those artifacts.