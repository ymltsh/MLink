import 'package:adb_tool/utils/app_output.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../tools/services/tool_process.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import 'app_state_service.dart';

class CatalogApp {
  final ManagedApp state;
  final String? label, version, path;
  final int? versionCode, installed, updated;
  final bool? system;
  final Uint8List? icon;
  const CatalogApp(
    this.state, {
    this.label,
    this.version,
    this.path,
    this.versionCode,
    this.installed,
    this.updated,
    this.system,
    this.icon,
  });
  String get package => state.package;
  String get name => label?.isNotEmpty == true ? label! : package;
  CatalogApp withState(ManagedApp value) => CatalogApp(
    value,
    label: label,
    version: version,
    path: path,
    versionCode: versionCode,
    installed: installed,
    updated: updated,
    system: system,
    icon: icon,
  );
}

class AppCatalogService {
  final DeviceSession session;
  AppCatalogService(this.session);

  Future<void> clearData(
    String package,
    String user,
    ToolCancellation token,
  ) async {
    if (!RegExp(
          r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
        ).hasMatch(package) ||
        !RegExp(r'^\d+$').hasMatch(user)) {
      throw const FormatException('包名或用户无效');
    }
    final result = await session.run(
      ['adb', 'shell', 'pm', 'clear', '--user', user, package],
      cancellation: token,
      timeout: const Duration(minutes: 2),
    );
    if (result.stdout.toString().trim() != 'Success') {
      final output = '${result.stdout}\n${result.stderr}'.trim();
      throw StateError(output.isEmpty ? '系统未确认数据清除成功' : output);
    }
  }

  Future<void> launch(
    String package,
    String user,
    ToolCancellation token,
  ) async {
    if (!RegExp(
          r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
        ).hasMatch(package) ||
        !RegExp(r'^\d+$').hasMatch(user)) {
      throw const FormatException('包名或用户无效');
    }
    String? component;
    for (final category in [
      'android.intent.category.LAUNCHER',
      'android.intent.category.LEANBACK_LAUNCHER',
    ]) {
      final resolved = await session.run([
        'adb',
        'shell',
        'cmd',
        'package',
        'resolve-activity',
        '--brief',
        '--user',
        user,
        '-a',
        'android.intent.action.MAIN',
        '-c',
        category,
        package,
      ], cancellation: token);
      final matches = const LineSplitter()
          .convert(resolved.stdout.toString())
          .where(
            (line) => RegExp(
              r'^[A-Za-z][A-Za-z0-9_.]*/[A-Za-z0-9_.$]+$',
            ).hasMatch(line.trim()),
          );
      if (matches.isNotEmpty) {
        component = matches.last.trim();
        break;
      }
    }
    if (component == null || !component.startsWith('$package/')) {
      throw StateError('此应用没有可打开的入口');
    }
    final result = await session.run([
      'adb',
      'shell',
      'am',
      'start',
      '--user',
      user,
      '-n',
      component,
    ], cancellation: token);
    final output = '${result.stdout}\n${result.stderr}';
    if (!output.contains('Starting:') ||
        output.contains('Error:') ||
        output.contains('Exception')) {
      throw StateError(output.trim());
    }
  }

  static Map<String, CatalogApp> parse(String output) {
    final apps = <String, CatalogApp>{};
    int? count;
    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('MLINK_DONE:')) {
        count = int.tryParse(line.substring(11).trim());
      } else if (line.startsWith('MLINK_APP:')) {
        final data = jsonDecode(line.substring(10)) as Map<String, dynamic>;
        final package = data['package'] as String;
        if (!RegExp(
              r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
            ).hasMatch(package) ||
            apps.containsKey(package)) {
          throw const FormatException('应用目录无效');
        }
        final icon = data['icon'] as String?;
        if (icon != null && icon.length > 180000) {
          throw const FormatException('图标过大');
        }
        apps[package] = CatalogApp(
          ManagedApp(package, data['enabled'] == false, false),
          label: data['label'] as String?,
          version: data['version'] as String?,
          versionCode: data['code'] as int?,
          path: data['path'] as String?,
          installed: data['installed'] as int?,
          updated: data['updated'] as int?,
          system: data['system'] as bool?,
          icon: icon == null ? null : base64Decode(icon),
        );
      }
    }
    if (count == null || count != apps.length) {
      throw const FormatException('应用目录读取不完整');
    }
    return apps;
  }

  static Map<String, String> packagePaths(String output) {
    final result = <String, String>{};
    for (final line in const LineSplitter().convert(output)) {
      final match = RegExp(
        r'^package:(.+)=([A-Za-z][A-Za-z0-9_.]*)(?: versionCode:(\d+))?$',
      ).firstMatch(line.trim());
      if (match != null && match[1]!.startsWith('/')) {
        result[match[2]!] = '${match[1]}|${match[3] ?? ''}';
      }
    }
    return result;
  }

  static Map<String, dynamic> badging(
    String output,
    String package,
    String path,
    bool system,
  ) {
    String? field(String expression) =>
        RegExp(expression, multiLine: true).firstMatch(output)?.group(1);
    final actual = field(r"^package: name='([^']*)'");
    if (actual != package) throw const FormatException('APK 包名与设备列表不一致');
    return {
      'package': package,
      'label':
          field(r"^application-label-zh-CN:'(.*)'$") ??
          field(r"^application-label-zh:'(.*)'$") ??
          field(r"^application-label:'(.*)'$"),
      'version': field(r"versionName='([^']*)'"),
      'code': int.tryParse(field(r"versionCode='(\d+)'") ?? ''),
      'path': path,
      'system': system,
      'iconPath':
          field(r"^application:.* icon='([^']*)'") ??
          field(r"^application-icon-\d+:'([^']*)'"),
    };
  }

  Future<Map<String, CatalogApp>> read(
    String user,
    ToolCancellation cancellation, {
    void Function(CatalogApp)? onEntry,
  }) async {
    if (!Platform.isWindows && !Platform.isAndroid)
      throw UnsupportedError('名称和图标读取支持 Android / Windows');
    if (!RegExp(r'^\d+$').hasMatch(user)) throw const FormatException('用户无效');
    final support = await getApplicationSupportDirectory();
    final cache = Directory(p.join(support.path, 'app-catalog-v1'));
    await cache.create(recursive: true);
    late final String toolHash;
    Directory? toolDir;
    if (Platform.isAndroid) {
      toolHash = 'android-package-manager-v1';
    } else {
      final toolAsset = await rootBundle.load('assets/generated/aapt2.exe');
      final toolBytes = toolAsset.buffer.asUint8List(
        toolAsset.offsetInBytes,
        toolAsset.lengthInBytes,
      );
      toolHash = sha256.convert(toolBytes).toString();
      toolDir = Directory(p.join(cache.path, 'tools', toolHash));
      await toolDir.create(recursive: true);
      for (final name in ['aapt2.exe', 'libwinpthread-1.dll', 'NOTICE.txt']) {
        final bytes = await rootBundle.load('assets/generated/$name');
        final file = File(p.join(toolDir.path, name));
        final data = bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
        if (!await file.exists() ||
            sha256.convert(await file.readAsBytes()) != sha256.convert(data)) {
          await file.writeAsBytes(data, flush: true);
        }
      }
    }
    cancellation.check();
    final listed = await session.run([
      'adb',
      'shell',
      'pm',
      'list',
      'packages',
      '-f',
      '--show-versioncode',
      '--user',
      user,
    ], cancellation: cancellation);
    final paths = packagePaths(listed.stdout.toString());
    if (paths.isEmpty) throw const FormatException('未读取到 APK 路径');
    final systems = (await session.run([
      'adb',
      'shell',
      'pm',
      'list',
      'packages',
      '-s',
      '--user',
      user,
    ], cancellation: cancellation)).stdout.toString();
    final systemPackages = const LineSplitter()
        .convert(systems)
        .where((v) => v.startsWith('package:'))
        .map((v) => v.substring(8).trim())
        .toSet();
    final apps = <String, CatalogApp>{};
    final failures = <String>[];
    // Pull one APK at a time; delete the APK immediately after resource extraction.
    final entries = paths.entries.toList()
      ..sort((a, b) {
        final system = (systemPackages.contains(a.key) ? 1 : 0).compareTo(
          systemPackages.contains(b.key) ? 1 : 0,
        );
        return system == 0 ? a.key.compareTo(b.key) : system;
      });
    for (final entry in entries) {
      cancellation.check();
      final signature =
          '${session.serial}|$user|${entry.key}|${entry.value}|$toolHash';
      final record = File(
        p.join(cache.path, '${sha256.convert(utf8.encode(signature))}.json'),
      );
      try {
        CatalogApp? app;
        if (await record.exists()) {
          try {
            app = parse(await record.readAsString())[entry.key];
          } catch (_) {
            /* Rebuild corrupt cache. */
          }
        }
        if (app == null) {
          final temp = await Directory.systemTemp.createTemp('mlink-apk-');
          try {
            final apk = File(p.join(temp.path, 'base.apk'));
            final path = entry.value.substring(0, entry.value.lastIndexOf('|'));
            await session.run([
              'adb',
              'pull',
              path,
              apk.path,
            ], cancellation: cancellation);
            late final Map<String, dynamic> data;
            if (Platform.isAndroid) {
              final metadata = await const MethodChannel(
                'mlink/android',
              ).invokeMapMethod<String, dynamic>('readApk', {'path': apk.path});
              cancellation.check();
              data = Map<String, dynamic>.from(metadata ?? const {});
              if (data['package'] != entry.key)
                throw const FormatException('APK 包名与设备列表不一致');
              data['path'] = path;
              data['system'] = systemPackages.contains(entry.key);
            } else {
              final result = await runToolExecutable(
                p.join(toolDir!.path, 'aapt2.exe'),
                ['dump', 'badging', apk.path],
                stdoutEncoding: utf8,
                stderrEncoding: utf8,
                cancellation: cancellation,
              );
              data = badging(
                result.stdout.toString(),
                entry.key,
                path,
                systemPackages.contains(entry.key),
              );
              final iconPath = data.remove('iconPath') as String?;
              final input = InputFileStream(apk.path);
              try {
                final archive = ZipDecoder().decodeStream(input);
                var icon = iconPath == null ? null : archive.findFile(iconPath);
                if (icon == null || icon.name.endsWith('.xml')) {
                  final basename = iconPath == null
                      ? 'ic_launcher'
                      : p.basenameWithoutExtension(iconPath);
                  final candidates = archive.files
                      .where(
                        (f) =>
                            f.isFile &&
                            p.basenameWithoutExtension(f.name) == basename &&
                            RegExp(r'\.(png|webp|jpg)$').hasMatch(f.name) &&
                            f.size <= 131072,
                      )
                      .toList();
                  if (candidates.isNotEmpty) icon = candidates.first;
                }
                if (icon != null &&
                    icon.size <= 131072 &&
                    RegExp(r'\.(png|webp|jpg)$').hasMatch(icon.name)) {
                  data['icon'] = base64Encode(icon.content);
                }
              } finally {
                await input.close();
              }
            }
            final text = 'MLINK_APP:${jsonEncode(data)}\nMLINK_DONE:1';
            app = parse(text)[entry.key]!;
            await record.writeAsString(text, flush: true);
          } finally {
            await temp.delete(recursive: true);
          }
        }
        apps[entry.key] = app;
        onEntry?.call(app);
      } on ToolCancelled {
        rethrow;
      } catch (error, stack) {
        reportAppError(
          error,
          stackTrace: stack,
          task: '应用元数据',
          summary: '读取应用名称与图标失败：${entry.key}',
        );
        failures.add(entry.key);
      }
    }
    if (failures.isNotEmpty) {
      throw StateError('${failures.length} 个应用的名称或图标未能读取，请刷新重试');
    }
    return apps;
  }
}
