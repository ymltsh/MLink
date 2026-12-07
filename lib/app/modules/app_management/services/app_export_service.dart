import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import 'app_state_service.dart';

class AppExportResult {
  final String directory;
  final List<String> files;
  const AppExportResult(this.directory, this.files);
}

class AppExportService {
  final DeviceSession session;
  const AppExportService(this.session);

  static List<String> parsePaths(String output) {
    final paths = <String>{};
    for (final line
        in output.split('\n').map((v) => v.trim()).where((v) => v.isNotEmpty)) {
      if (!line.startsWith('package:')) {
        throw const FormatException('无法读取安装包路径');
      }
      final path = line.substring(8);
      if (!path.startsWith('/') ||
          !path.endsWith('.apk') ||
          path.contains('\u0000') ||
          path.contains('\r')) {
        throw const FormatException('安装包路径无效');
      }
      paths.add(path);
    }
    if (paths.isEmpty) throw StateError('未找到安装包，应用可能已卸载或无读取权限');
    if (paths.where((path) => p.posix.basename(path) == 'base.apk').length >
        1) {
      throw const FormatException('安装包路径包含重复的基础包');
    }
    return paths.toList()..sort((a, b) {
      if (p.posix.basename(a) == 'base.apk') return -1;
      if (p.posix.basename(b) == 'base.apk') return 1;
      return a.compareTo(b);
    });
  }

  Future<AppExportResult> export(
    String package,
    String destination,
    ToolCancellation token, {
    void Function(int current, int total, String name)? onProgress,
  }) async {
    if (!RegExp(
      r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
    ).hasMatch(package)) {
      throw const FormatException('应用包名无效');
    }
    final user = await AppStateService(session).currentUser(token);
    final result = await session.run([
      'adb',
      'shell',
      'pm',
      'path',
      '--user',
      user,
      package,
    ], cancellation: token);
    final paths = parsePaths(result.stdout.toString());
    final parent = Directory(destination).absolute;
    if (!await parent.exists()) throw StateError('保存目录不存在');
    token.check();
    // createTemp reserves a fresh, unique child: existing exports are never overwritten.
    final output = await parent.createTemp('${package}_');
    final staging = Directory(p.join(output.path, '.partial'));
    var completed = false;
    try {
      await staging.create();
      final names = <String>[];
      for (var i = 0; i < paths.length; i++) {
        token.check();
        final name = paths.length == 1
            ? '$package.apk'
            : p.posix.basename(paths[i]) == 'base.apk'
            ? 'base.apk'
            : 'split_${i.toString().padLeft(3, '0')}_${p.posix.basename(paths[i]).replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_')}';
        names.add(name);
        onProgress?.call(i + 1, paths.length, name);
        final file = File(p.join(staging.path, name));
        await session.run(
          ['adb', 'pull', paths[i], file.path],
          cancellation: token,
          timeout: const Duration(minutes: 10),
        );
        token.check();
        if (!await file.exists() || await file.length() == 0) {
          throw StateError('安装包未完整保存：$name');
        }
        final input = InputFileStream(file.path);
        try {
          final archive = ZipDecoder().decodeStream(input);
          if (archive.findFile('AndroidManifest.xml') == null) {
            throw FormatException('安装包校验失败：$name');
          }
        } finally {
          await input.close();
        }
      }
      token.check();
      // Publish only after every split was downloaded and checked successfully.
      final exported = await staging.rename(p.join(output.path, 'apk'));
      completed = true;
      return AppExportResult(
        exported.path,
        names.map((name) => p.join(exported.path, name)).toList(),
      );
    } finally {
      if (!completed && await output.exists()) {
        await output.delete(recursive: true);
      }
    }
  }
}
