/// A small, bounded DSL. No arbitrary shell, eval, or executable interpolation.
class OperationStep {
  final List<String> args;
  final int waitMs;
  const OperationStep(this.args, {this.waitMs = 0});
  const OperationStep.wait(this.waitMs) : args = const [];
  String get source => args.isEmpty
      ? 'wait $waitMs'
      : args.first == 'text'
      ? 'text ${args[1].replaceAll('%s', ' ')}'
      : args.first == 'keyevent'
      ? 'key ${args[1]}'
      : args.join(' ');
}

class OperationProgram {
  final int width, height;
  final List<OperationStep> steps;
  const OperationProgram._(this.width, this.height, this.steps);
  static const maxSteps = 10000;
  static const maxTimeMs = 1800000;

  factory OperationProgram.parse(String source) {
    if (source.length > 1000000) throw const FormatException('脚本过大');
    final lines = source.split(RegExp(r'\r?\n'));
    int width = 0, height = 0, count = 0, time = 0;
    final stack = <List<OperationStep>>[[]];
    final repeats = <int>[];
    int number(String value, int min, int max) {
      final n = int.tryParse(value);
      if (n == null || n < min || n > max)
        throw FormatException('数值超出范围：$value');
      return n;
    }

    void add(OperationStep step) {
      if (stack.last.length >= maxSteps) throw const FormatException('步骤过多');
      stack.last.add(step);
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(RegExp(r'\s+'));
      try {
        final op = parts.first;
        if (width == 0) {
          if (op != 'screen' || parts.length != 3)
            throw const FormatException('第一条语句必须是 screen 宽 高');
          width = number(parts[1], 1, 16384);
          height = number(parts[2], 1, 16384);
          continue;
        }
        switch (op) {
          case 'repeat':
            if (parts.length != 2 || stack.length > 4)
              throw const FormatException('repeat 次数（最多嵌套4层）');
            repeats.add(number(parts[1], 1, 100));
            stack.add([]);
            break;
          case 'end':
            if (parts.length != 1 || stack.length == 1)
              throw const FormatException('没有匹配的 repeat');
            final body = stack.removeLast();
            final n = repeats.removeLast();
            if (body.isEmpty || stack.last.length + body.length * n > maxSteps)
              throw const FormatException('空循环或展开步骤过多');
            for (var j = 0; j < n; j++) {
              stack.last.addAll(body);
            }
            break;
          case 'wait':
            if (parts.length != 2) throw const FormatException('wait 毫秒');
            add(OperationStep.wait(number(parts[1], 0, 600000)));
            break;
          case 'tap':
            if (parts.length != 3) throw const FormatException('tap x y');
            add(
              OperationStep([
                'tap',
                '${number(parts[1], 0, width - 1)}',
                '${number(parts[2], 0, height - 1)}',
              ]),
            );
            break;
          case 'swipe':
            if (parts.length != 6)
              throw const FormatException('swipe x1 y1 x2 y2 毫秒');
            add(
              OperationStep([
                'swipe',
                '${number(parts[1], 0, width - 1)}',
                '${number(parts[2], 0, height - 1)}',
                '${number(parts[3], 0, width - 1)}',
                '${number(parts[4], 0, height - 1)}',
                '${number(parts[5], 1, 5000)}',
              ]),
            );
            break;
          case 'key':
            if (parts.length != 2) throw const FormatException('key Android键码');
            add(OperationStep(['keyevent', '${number(parts[1], 0, 288)}']));
            break;
          case 'text':
            final value = line.substring(4).trim();
            if (value.isEmpty ||
                value.length > 200 ||
                !RegExp(r'^[A-Za-z0-9 ._@,-]+$').hasMatch(value))
              throw const FormatException(
                'text 仅支持安全 ASCII 字符，不支持密码、中文或 shell 元字符',
              );
            add(OperationStep(['text', value.replaceAll(' ', '%s')]));
            break;
          default:
            throw FormatException('未知指令：$op');
        }
      } on FormatException catch (e) {
        throw FormatException('第 ${i + 1} 行：${e.message}');
      }
    }
    if (width == 0 || stack.length != 1 || stack.first.isEmpty)
      throw const FormatException('缺少 screen、操作或 end');
    for (final step in stack.first) {
      count++;
      time +=
          step.waitMs +
          (step.args.isNotEmpty && step.args.first == 'swipe'
              ? int.parse(step.args.last)
              : 0);
      if (count > maxSteps || time > maxTimeMs)
        throw const FormatException('最多10000步，声明的等待和滑动总时长不超过30分钟');
    }
    return OperationProgram._(width, height, List.unmodifiable(stack.first));
  }

  // Values are canonical decimal integers or restricted ASCII, never raw code.
  static String adbCommand(OperationStep step) =>
      ['input', ...step.args].join(' ');

  String exportPowerShell() {
    final out = StringBuffer(
      '''param([Parameter(Mandatory=\$true)][string]\$Serial)
\$ErrorActionPreference = 'Stop'
if (\$Serial -notmatch '^[A-Za-z0-9_.:%\\[\\]-]+\$') { throw 'Invalid device serial' }
function Invoke-Adb {
  & adb -s \$Serial @args
  if (\$LASTEXITCODE -ne 0) { throw "ADB failed: \$LASTEXITCODE" }
}
# Recorded display: ${width}x$height. Verify orientation and size before running.
Invoke-Adb get-state
''',
    );
    for (final s in steps) {
      if (s.args.isEmpty) {
        out.writeln('Start-Sleep -Milliseconds ${s.waitMs}');
      } else {
        out.writeln(
          "Invoke-Adb shell ${adbCommand(s).split(' ').map((v) => "'$v'").join(' ')}",
        );
      }
    }
    return out.toString();
  }

  String exportShell() {
    final out = StringBuffer('''#!/bin/sh
set -eu
serial=\${1:?Usage: sh operation.sh DEVICE_SERIAL}
# Recorded display: ${width}x$height. Verify orientation and size before running.
adb -s "\$serial" get-state
''');
    for (final s in steps) {
      if (s.args.isEmpty) {
        out.writeln('sleep ${(s.waitMs / 1000).toStringAsFixed(3)}');
      } else {
        out.writeln(
          'adb -s "\$serial" shell ${adbCommand(s).split(' ').map((v) => "'$v'").join(' ')}',
        );
      }
    }
    return out.toString();
  }
}
