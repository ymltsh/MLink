/// 自定义命令只提供 ADB 的设备子命令；设备目标由 DeviceSession 注入。
class OperationAdbCommand {
  final List<String> arguments;
  const OperationAdbCommand._(this.arguments);

  static const _commands = {
    'shell',
    'exec-out',
    'get-state',
    'get-serialno',
    'get-devpath',
    'reboot',
    'logcat',
    'root',
    'unroot',
    'remount',
    'tcpip',
    'usb',
    'wait-for-device',
    'wait-for-usb-device',
    'wait-for-local-device',
    'wait-for-any-device',
    'push',
    'pull',
    'install',
    'install-multiple',
    'install-multi-package',
    'uninstall',
    'bugreport',
    'forward',
    'reverse',
    'features',
    'jdwp',
    'track-jdwp',
  };

  factory OperationAdbCommand.parse(String source) {
    if (source.trim().isEmpty ||
        source.length > 4096 ||
        source.contains('\u0000')) {
      throw const FormatException('请填写 ADB 设备命令（最多4096字符）');
    }
    final match = RegExp(
      r'^\s*(?:adb(?:\.exe)?\s+)?([a-z][a-z0-9-]*)(?:\s+([\s\S]*))?$',
    ).firstMatch(source.trim());
    if (match == null || !_commands.contains(match[1])) {
      throw const FormatException(
        '请填写 shell、reboot、logcat 等设备子命令；不要填写设备选择参数、连接或服务管理命令',
      );
    }
    final verb = match[1]!;
    final remainder = (match[2] ?? '').trim();
    if (verb == 'shell' || verb == 'exec-out') {
      if (remainder.isEmpty)
        throw const FormatException('请填写要在目标设备执行的命令，不支持交互式终端');
      var script = remainder;
      // 兼容 adb shell "完整命令"；其余内容原样交给目标 Android 的 shell。
      if (remainder.startsWith('"') || remainder.startsWith("'")) {
        final parts = _split(remainder);
        if (parts.length == 1) script = parts.single;
      }
      if (script.trim().isEmpty)
        throw const FormatException('设备命令不能为空，不支持交互式终端');
      return OperationAdbCommand._(List.unmodifiable([verb, script]));
    }
    if (remainder.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException('一个节点只能填写一条 ADB 命令，多行设备脚本请使用 shell');
    }
    final args = _split(remainder);
    if (args.length > 128) throw const FormatException('ADB 参数最多128个');
    // 与设备会话的目标保护保持一致，禁止把参数解释为另一个设备选择器。
    if (args.contains('-s') || args.contains('--serial')) {
      throw const FormatException('目标设备由工作流固定，请移除 -s / --serial 参数');
    }
    return OperationAdbCommand._(List.unmodifiable([verb, ...args]));
  }

  static List<String> _split(String text) {
    final args = <String>[];
    var value = StringBuffer();
    String? quote;
    var started = false;
    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == r'\' && quote != "'" && i + 1 < text.length) {
        final next = text[i + 1];
        if (next == '"' ||
            (quote == null && (next == "'" || RegExp(r'\s').hasMatch(next)))) {
          value.write(next);
          i++;
          started = true;
          continue;
        }
      }
      if (quote != null) {
        if (char == quote) {
          quote = null;
        } else {
          value.write(char);
        }
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (RegExp(r'\s').hasMatch(char)) {
        if (started) {
          args.add(value.toString());
          value = StringBuffer();
          started = false;
        }
        continue;
      } else {
        value.write(char);
      }
      started = true;
    }
    if (quote != null) throw const FormatException('ADB 参数的引号没有闭合');
    if (started) args.add(value.toString());
    return args;
  }
}
