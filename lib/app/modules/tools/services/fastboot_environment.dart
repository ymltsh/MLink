import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'tool_cache.dart';

/// Fastboot 来自构建机官方 Android SDK；按随包摘要提取到私有目录，不覆盖在用文件。
class FastbootEnvironment {
  static Future<Directory>? _pending;
  static Future<Directory> ensure() =>
      _pending ??= _prepare().whenComplete(() => _pending = null);

  static Future<Directory> _prepare() async {
    final text = await rootBundle.loadString(
      'assets/generated/fastboot_bundle.json',
    );
    final entries = Map<String, dynamic>.from(jsonDecode(text) as Map);
    const names = {
      'fastboot.exe',
      'AdbWinApi.dll',
      'AdbWinUsbApi.dll',
      'libwinpthread-1.dll',
      'mke2fs.exe',
      'mke2fs.conf',
      'make_f2fs.exe',
      'make_f2fs_casefold.exe',
      'NOTICE.txt',
    };
    if (entries.keys.toSet().difference(names).isNotEmpty ||
        !names.every(entries.containsKey) ||
        entries.values.any(
          (value) =>
              value is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch(value),
        )) {
      throw const FormatException('随包 Fastboot 清单无效，请重新安装应用');
    }
    final identity = sha256.convert(utf8.encode(text)).toString();
    final root = Directory(
      p.join(
        (await getApplicationSupportDirectory()).path,
        'MLink',
        'fastboot',
      ),
    );
    await root.create(recursive: true);
    return withToolCacheLock(root, () async {
      await for (final entity in root.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final marker = File(p.join(entity.path, cacheMarker));
        try {
          final record = jsonDecode(await marker.readAsString()) as Map;
          if (record['managed'] != true || record['bundle'] != identity)
            continue;
          var valid = true;
          for (final name in names) {
            final file = File(p.join(entity.path, name));
            if (!await file.exists() ||
                (await sha256.bind(file.openRead()).first).toString() !=
                    entries[name]) {
              valid = false;
              break;
            }
          }
          if (valid) return entity;
        } catch (_) {
          /* 旧目录保持不变，另外准备完整环境。 */
        }
      }
      final directory = await root.createTemp('bundle-');
      var complete = false;
      try {
        for (final name in names) {
          final data = await rootBundle.load('assets/generated/fastboot_$name');
          final bytes = data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
          if (sha256.convert(bytes).toString() != entries[name])
            throw StateError('随包 Fastboot 校验失败：$name');
          await File(
            p.join(directory.path, name),
          ).writeAsBytes(bytes, flush: true);
        }
        await File(p.join(directory.path, cacheMarker)).writeAsString(
          jsonEncode({'managed': true, 'bundle': identity}),
          flush: true,
        );
        complete = true;
        return directory;
      } finally {
        if (!complete) await directory.delete(recursive: true);
      }
    });
  }

  static Map<String, String> childEnvironment(Directory directory) {
    final environment = Map<String, String>.of(Platform.environment);
    final key = environment.keys.firstWhere(
      (name) => name.toLowerCase() == 'path',
      orElse: () => 'PATH',
    );
    environment[key] = '${directory.path};${environment[key] ?? ''}';
    environment['MKE2FS_CONFIG'] = p.join(directory.path, 'mke2fs.conf');
    return environment;
  }
}
