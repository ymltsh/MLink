import 'dart:io';

// 本轮接入已有的 Windows、Linux 和 Android 控制端；苹果平台单独适配。
bool get supportsOperationAutomation =>
    Platform.isWindows || Platform.isLinux || Platform.isAndroid;
