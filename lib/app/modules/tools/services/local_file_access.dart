import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

/// Android 系统目录使用 SAF 授权，传输先写应用私有暂存目录，再复制到用户所选目录。
class LocalFileAccess {
  static const channel = MethodChannel('mlink/android');
  static Future<String?> pickDirectory() => Platform.isAndroid
      ? channel.invokeMethod<String>('pickDirectory')
      : FilePicker.platform.getDirectoryPath();

  static Future<void> finishSave(String path) async {
    if (Platform.isAndroid) {
      await channel.invokeMethod<void>('exportDirectory', {'path': path});
    }
  }

  static Future<void> open(String path) async {
    await channel.invokeMethod<void>('openFile', {'path': path});
  }
}
