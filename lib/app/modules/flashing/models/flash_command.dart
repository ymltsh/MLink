import 'dart:io';
import 'package:crypto/crypto.dart';
import '../../tools/services/command_parser.dart';
import '../../tools/services/shell_quote.dart';
import '../../tools/services/tool_cancellation.dart';

enum FlashTool {
  adb,
  fastboot;

  String get label => this == adb ? 'ADB / Recovery' : 'Fastboot';
}

class FlashDevice {
  final FlashTool tool;
  final String serial, mode;
  const FlashDevice(this.tool, this.serial, this.mode);
  bool get available =>
      tool == FlashTool.fastboot ||
      ['device', 'recovery', 'sideload', 'rescue'].contains(mode);
  String get label => '$serial · $mode';
  static List<FlashDevice> parse(FlashTool tool, String output) {
    final entries = <String, FlashDevice>{};
    for (final line in output.split('\n')) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 2 ||
          fields.first == 'List' ||
          fields.first.startsWith('*'))
        continue;
      if (tool == FlashTool.adb &&
          ![
            'device',
            'recovery',
            'sideload',
            'rescue',
            'offline',
            'unauthorized',
          ].contains(fields[1]))
        continue;
      if (tool == FlashTool.fastboot && fields[1] != 'fastboot') continue;
      entries[fields.first] = FlashDevice(tool, fields.first, fields[1]);
    }
    return entries.values.toList();
  }
}

class FlashFile {
  final String path, sha256Hash;
  final int size;
  final DateTime modified;
  const FlashFile(this.path, this.size, this.modified, this.sha256Hash);
  static Future<FlashFile> inspect(
    String path,
    ToolCancellation cancellation,
  ) async {
    final file = File(path);
    final before = await file.stat();
    if (before.type != FileSystemEntityType.file || before.size == 0)
      throw const FormatException('文件不存在或为空');
    final hash = await sha256
        .bind(
          file.openRead().map((bytes) {
            cancellation.check();
            return bytes;
          }),
        )
        .first;
    cancellation.check();
    final after = await file.stat();
    if (after.size != before.size || after.modified != before.modified)
      throw StateError('计算摘要期间文件发生变化，请重新选择');
    return FlashFile(
      file.absolute.path,
      before.size,
      before.modified,
      hash.toString(),
    );
  }

  Future<void> check() async {
    final current = await File(path).stat();
    if (current.type != FileSystemEntityType.file ||
        current.size != size ||
        current.modified != modified) {
      throw StateError('所选文件已变化，请重新选择并核对摘要');
    }
  }
}

class FlashCommand {
  final FlashTool tool;
  final List<String> arguments;
  final String label, notice, original;
  final bool readOnly, interactive;
  final FlashFile? file;
  final String? target;
  const FlashCommand._(
    this.tool,
    this.arguments,
    this.target,
    this.label,
    this.notice,
    this.original,
    this.readOnly,
    this.interactive,
    this.file,
  );
  static String format(List<String> command) => command
      .map(
        (value) => RegExp(r'^[A-Za-z0-9_./:=+\-]+$').hasMatch(value)
            ? value
            : quotePosix(value),
      )
      .join(' ');
  String get preview {
    final values = [tool.name, ...arguments];
    final pair = values.indexOf('pair');
    if (pair >= 0 && values.length > pair + 2)
      values[values.length - 1] = '******';
    return format(values);
  }

  bool get sensitive => arguments.contains('pair');
  bool get sideload => tool == FlashTool.adb && arguments.contains('sideload');
  static FlashCommand prepare(
    String text,
    Map<FlashTool, String> targets, {
    String? label,
    String? notice,
    FlashFile? file,
  }) {
    final command = parseToolCommand(text, tools: const {'adb', 'fastboot'});
    final tool = FlashTool.values.byName(command.first);
    final args = command.skip(1).toList();
    if (args.isEmpty) throw const FormatException('请输入子命令，或选择常用命令');
    if (args.any((arg) => arg.contains('\u0000')))
      throw const FormatException('参数包含无效字符');
    if (tool == FlashTool.adb &&
        args.first.startsWith('-') &&
        !['--help', '--version'].contains(args.first)) {
      throw const FormatException('ADB 设备与连接选项由页面管理，请直接输入 adb 子命令');
    }
    final checked = tool == FlashTool.adb ? args.take(1) : args;
    if (checked.any(
      (arg) =>
          [
            '-s',
            '-d',
            '-e',
            '--serial',
            '--select-usb',
            '--select-tcpip',
            '-H',
            '-P',
            '-L',
            '-t',
          ].contains(arg) ||
          arg.startsWith('--serial=') ||
          arg.startsWith('-s') ||
          arg.startsWith('-H') ||
          arg.startsWith('-P'),
    )) {
      throw const FormatException('目标设备由页面选择，命令中不能再次指定设备或 ADB 服务器');
    }
    if (tool == FlashTool.adb && args.first == 'kill-server')
      throw const FormatException('不支持停止共享 ADB 服务');
    final global = tool == FlashTool.adb
        ? [
            'devices',
            'version',
            '--version',
            'help',
            '--help',
            'connect',
            'pair',
            'start-server',
            'server-status',
          ].contains(args.first)
        : ['devices', '--version', 'help', '--help'].contains(args.first);
    final target = global ? null : targets[tool];
    if (!global && (target == null || target.isEmpty))
      throw StateError('请先选择 ${tool.label} 目标设备');
    if (tool == FlashTool.adb &&
        args.first == 'disconnect' &&
        args.length > 1 &&
        (args.length != 2 || args[1] != target)) {
      throw const FormatException('断开地址必须与页面所选设备一致');
    }
    final bound = global
        ? args
        : tool == FlashTool.adb &&
              args.first == 'disconnect' &&
              args.length == 1
        ? ['disconnect', target!]
        : ['-s', target!, ...args];
    final simpleShell =
        args.length == 2 &&
        args.first == 'shell' &&
        ['getprop', 'id', 'uname', 'pwd'].contains(args[1]);
    final property =
        args.length == 3 &&
        args[0] == 'shell' &&
        args[1] == 'getprop' &&
        RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(args[2]);
    final readOnly = tool == FlashTool.fastboot
        ? (args.length == 2 && args.first == 'getvar') ||
              ['devices', '--version', 'help', '--help'].contains(args.first)
        : [
                'devices',
                'version',
                '--version',
                'help',
                '--help',
                'get-state',
              ].contains(args.first) ||
              simpleShell ||
              property;
    return FlashCommand._(
      tool,
      List.unmodifiable(bound),
      target,
      label ?? (tool == FlashTool.adb ? 'ADB 命令' : 'Fastboot 命令'),
      notice ??
          (readOnly
              ? '只读取设备状态。'
              : tool == FlashTool.fastboot
              ? '命令可能写入或擦除分区、改变启动槽位或锁状态。错误镜像或重新上锁可能导致无法启动，解锁及擦除可能清除数据。'
              : '将在所选设备执行命令，可能修改数据或中断当前连接。'),
      text,
      readOnly,
      tool == FlashTool.adb && args.length == 1 && args.first == 'shell',
      file,
    );
  }
}
