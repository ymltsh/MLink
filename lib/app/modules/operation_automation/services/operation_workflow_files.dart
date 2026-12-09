import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../operation_workflow.dart';

/// 工作流与脚本共用的系统文件入口；Android 由选择器通过 SAF 写入文件。
class OperationWorkflowFiles {
  static const _maxBytes = 2000000;

  static Future<OperationWorkflow?> open() async {
    final result = await FilePicker.platform.pickFiles(
      // Android 的 MIME 过滤无法可靠匹配自定义 .mlink 扩展名。
      type: Platform.isAndroid ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isAndroid ? null : ['mlink', 'json'],
    );
    if (result == null) return null;
    final selected = result.files.single;
    if (selected.size > _maxBytes) throw const FormatException('工作流文件过大');
    final bytes = selected.bytes;
    String content;
    if (bytes != null) {
      if (bytes.length > _maxBytes) throw const FormatException('工作流文件过大');
      content = utf8.decode(bytes);
    } else {
      final path = selected.path;
      if (path == null) throw const FormatException('无法读取所选工作流文件');
      final file = File(path);
      if (await file.length() > _maxBytes)
        throw const FormatException('工作流文件过大');
      content = await file.readAsString();
    }
    return OperationWorkflow.decode(content);
  }

  static Future<bool> saveText({
    required String title,
    required String fileName,
    required String extension,
    required String content,
  }) async {
    final bytes = Uint8List.fromList(utf8.encode(content));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: title,
      fileName: fileName,
      type: Platform.isAndroid ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isAndroid ? null : [extension],
      bytes: bytes,
    );
    if (path == null) return false;
    // Android 返回的可能是 content URI，选择器已经完成写入，不能当成本机路径重写。
    if (!Platform.isAndroid) await File(path).writeAsBytes(bytes, flush: true);
    return true;
  }
}
