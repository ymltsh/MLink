import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../../utils/app_output.dart';
import 'tool_process.dart';

class LinuxToolSetupException implements Exception {
  final String message;
  final String detail;
  const LinuxToolSetupException(this.message, [this.detail = '']);
  @override
  String toString() => '$message${detail.isEmpty ? '' : '\n$detail'}';
}

class LinuxInstallPlan {
  final String manager;
  final String executable;
  final List<String> packages;
  const LinuxInstallPlan(this.manager, this.executable, this.packages);

  List<List<String>> get commands => switch (manager) {
    'apt-get' => [
      [
        executable,
        '-o',
        'Acquire::http::Timeout=30',
        '-o',
        'Acquire::https::Timeout=30',
        'update',
      ],
      [
        executable,
        '-o',
        'Dpkg::Options::=--force-confdef',
        '-o',
        'Dpkg::Options::=--force-confold',
        '-y',
        'install',
        ...packages,
      ],
    ],
    'dnf' => [
      [executable, '-y', 'install', ...packages],
    ],
    'pacman' => [
      [executable, '-S', '--needed', '--noconfirm', ...packages],
    ],
    'zypper' => [
      [executable, '--non-interactive', 'install', ...packages],
    ],
    _ => throw const LinuxToolSetupException(
      '当前发行版暂不支持自动安装，请手动安装 adb、fastboot 和 scrcpy',
    ),
  };

  String get displayCommands =>
      commands.map((command) => 'sudo ${command.join(' ')}').join('\n');
}

/// 使用发行版的软件源补全工具，普通业务进程仍以当前用户身份执行。
class LinuxToolEnvironment {
  static const tools = ['adb', 'scrcpy', 'fastboot'];
  static const _directories = [
    '/usr/bin',
    '/bin',
    '/usr/local/bin',
    '/snap/bin',
  ];
  final Map<String, String> executables = {};
  LinuxInstallPlan? plan;
  String? scrcpyVersion;

  static Future<String?> _find(String name) async {
    for (final directory in _directories) {
      final file = File('$directory/$name');
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file && (stat.mode & 0x49) != 0)
        return file.path;
    }
    return null;
  }

  Future<List<String>> _inspect() async {
    final missing = <String>[];
    executables.clear();
    scrcpyVersion = null;
    for (final name in tools) {
      final executable = await _find(name);
      if (executable == null) {
        missing.add(name);
        continue;
      }
      executables[name] = executable;
      try {
        // 即使版本检查也统一经过 tool_process，且不执行设备操作。
        final result = await runToolExecutable(
          executable,
          [name == 'adb' ? 'version' : '--version'],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
          timeout: const Duration(seconds: 10),
        );
        if (name == 'scrcpy') {
          scrcpyVersion = RegExp(
            r'scrcpy\s+(\S+)',
          ).firstMatch('${result.stdout}\n${result.stderr}')?.group(1);
        }
      } catch (error, stack) {
        executables.remove(name);
        missing.add(name);
        reportAppError(
          error,
          stackTrace: stack,
          task: '运行环境',
          summary: 'Linux $name 运行检查失败',
        );
      }
    }
    return missing;
  }

  Future<LinuxInstallPlan?> _plan(List<String> missing) async {
    for (final manager in ['apt-get', 'dnf', 'pacman', 'zypper']) {
      final executable = await _find(manager);
      if (executable == null) continue;
      final packages = <String>{};
      for (final tool in missing) {
        packages.add(
          tool == 'scrcpy'
              ? 'scrcpy'
              : manager == 'apt-get'
              ? tool
              : 'android-tools',
        );
      }
      return LinuxInstallPlan(manager, executable, List.unmodifiable(packages));
    }
    return null;
  }

  Future<void> ensure({
    required bool install,
    required void Function(String) onStatus,
  }) async {
    final missing = await _inspect();
    plan = missing.isEmpty ? null : await _plan(missing);
    if (missing.isEmpty) return;
    if (!install)
      throw LinuxToolSetupException(
        '缺少或无法运行 ${missing.join('、')}，请点击“补全环境（需要 root）”安装。',
      );
    final selected = plan;
    if (selected == null)
      throw const LinuxToolSetupException(
        '未找到受支持的包管理器，请手动安装 adb、fastboot 和 scrcpy 后重新检查。',
      );
    final id = await _find('id');
    if (id == null)
      throw const LinuxToolSetupException('无法识别当前用户权限，请在终端手动安装运行环境。');
    final identity = await Process.run(id, ['-u']);
    if (identity.exitCode != 0 ||
        !RegExp(r'^\d+$').hasMatch(identity.stdout.toString().trim())) {
      throw const LinuxToolSetupException('无法识别当前用户权限，请在终端手动安装运行环境。');
    }
    final root = identity.stdout.toString().trim() == '0';
    final pkexec = root ? null : await _find('pkexec');
    if (!root && pkexec == null)
      throw LinuxToolSetupException(
        '缺少 PolicyKit 授权工具 pkexec，请在终端执行以下安装命令后重新检查。',
        selected.displayCommands,
      );
    onStatus(
      root
          ? '正在通过 ${selected.manager} 补全缺失工具…'
          : '请在系统授权框中授予 root 权限，以安装 ${selected.packages.join('、')}…',
    );
    for (final command in selected.commands) {
      appendAppOutput('安装命令：${command.join(' ')}', task: '运行环境');
      final result = await _install(
        root ? command.first : pkexec!,
        root ? command.sublist(1) : ['--disable-internal-agent', ...command],
      );
      if (!root && result.$1 == 126)
        throw const LinuxToolSetupException('已取消 root 授权，尚未补全的工具可稍后重试安装。');
      if (!root && result.$1 == 127)
        throw LinuxToolSetupException(
          '未获得 root 授权。请确认桌面 PolicyKit 授权代理可用，或在终端手动安装后重新检查。',
          result.$2,
        );
      if (result.$1 != 0)
        throw LinuxToolSetupException(
          '${selected.manager} 安装未完成，请检查软件源、网络或软件包锁后重试；详细原因见日志。',
          result.$2,
        );
      onStatus('正在补全 ${missing.join('、')}，请等待系统软件包安装完成…');
    }
    onStatus('正在验证 Linux 运行环境…');
    final remaining = await _inspect();
    if (remaining.isNotEmpty)
      throw LinuxToolSetupException(
        '安装后仍无法运行 ${remaining.join('、')}，请检查发行版软件源是否提供这些软件包，详细原因见日志。',
      );
    plan = null;
  }

  Future<(int, String)> _install(
    String executable,
    List<String> arguments,
  ) async {
    final process = await Process.start(
      executable,
      arguments,
      runInShell: false,
    );
    await process.stdin.close();
    var detail = '';
    void log(String line) {
      if (line.trim().isEmpty) return;
      appendAppOutput(line, task: '运行环境');
      detail = '$detail\n$line';
      if (detail.length > 16000)
        detail = detail.substring(detail.length - 16000);
    }

    final streams = <Completer<void>>[];
    final subscriptions = <StreamSubscription<String>>[];
    for (final stream in [process.stdout, process.stderr]) {
      final done = Completer<void>();
      streams.add(done);
      subscriptions.add(
        stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(
              log,
              onDone: () {
                if (!done.isCompleted) done.complete();
              },
              onError: (Object error) {
                log('$error');
                if (!done.isCompleted) done.complete();
              },
            ),
      );
    }
    try {
      // 不在系统包管理器提交事务时用超时强杀进程，避免中断系统软件包安装。
      final code = await process.exitCode;
      await Future.wait(
        streams.map((done) => done.future),
      ).timeout(const Duration(seconds: 5), onTimeout: () => []);
      return (code, detail);
    } finally {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    }
  }
}
