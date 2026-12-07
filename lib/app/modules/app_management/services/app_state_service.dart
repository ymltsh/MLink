import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../../tools/services/shell_quote.dart';

enum AppAction { disable, enable, hide, restore }

class ManagedApp {
  final String package;
  final bool disabled;
  final bool hidden;
  final String? firstInstallTime, lastUpdateTime;
  final bool? system;
  const ManagedApp(
    this.package,
    this.disabled,
    this.hidden, {
    this.firstInstallTime,
    this.lastUpdateTime,
    this.system,
  });
}

class AppStateService {
  final DeviceSession session;
  AppStateService(this.session);

  Future<String> currentUser(ToolCancellation cancellation) async {
    final value = (await session.run([
      'adb',
      'shell',
      'am',
      'get-current-user',
    ], cancellation: cancellation)).stdout.toString().trim();
    if (!RegExp(r'^\d+$').hasMatch(value)) {
      throw StateError('无法识别当前 Android 用户');
    }
    return value;
  }

  // dumpsys 同时包含隐藏应用；不能仅依赖默认的 pm list packages。
  static List<ManagedApp> parse(String output, String user) {
    final result = <ManagedApp>[];
    String? package;
    String? firstInstallTime, lastUpdateTime;
    bool? system;
    for (final line in output.split('\n')) {
      final header = RegExp(r'^\s*Package \[([^\]]+)\]').firstMatch(line);
      if (header != null) {
        package = header[1];
        firstInstallTime = null;
        lastUpdateTime = null;
        system = null;
      }
      final flags = RegExp(
        r'\b(?:pkgFlags|flags)=\[([^\]]*)\]',
      ).firstMatch(line);
      if (flags != null) {
        system = RegExp(r'\b(SYSTEM|UPDATED_SYSTEM_APP)\b').hasMatch(flags[1]!);
      }
      final first = RegExp(r'^\s*firstInstallTime=(.+)$').firstMatch(line);
      final last = RegExp(r'^\s*lastUpdateTime=(.+)$').firstMatch(line);
      if (first != null) firstInstallTime = first[1]!.trim();
      if (last != null) lastUpdateTime = last[1]!.trim();
      if (package == null || !RegExp('^\\s*User $user:').hasMatch(line)) {
        continue;
      }
      final installed = RegExp(
        r'\binstalled=(true|false)\b',
      ).firstMatch(line)?[1];
      final hidden = RegExp(r'\bhidden=(true|false)\b').firstMatch(line)?[1];
      final enabled = RegExp(r'\benabled=(\d+)\b').firstMatch(line)?[1];
      if (installed == null || hidden == null || enabled == null) continue;
      if (installed == 'true' || hidden == 'true') {
        result.add(
          ManagedApp(
            package,
            ['2', '3', '4'].contains(enabled),
            hidden == 'true',
            firstInstallTime: firstInstallTime,
            lastUpdateTime: lastUpdateTime,
            system: system,
          ),
        );
      }
      package = null;
    }
    return result..sort((a, b) => a.package.compareTo(b.package));
  }

  Future<List<ManagedApp>> load(
    String user,
    ToolCancellation cancellation,
  ) async {
    final output = (await session.run([
      'adb',
      'shell',
      'dumpsys',
      'package',
      'packages',
    ], cancellation: cancellation)).stdout.toString();
    final apps = parse(output, user);
    if (apps.isEmpty) throw StateError('未读到应用状态，请确认设备授权和系统支持');
    return apps;
  }

  Future<void> apply(
    String package,
    String user,
    AppAction action,
    ToolCancellation cancellation, {
    bool root = false,
  }) async {
    if (!RegExp(
          r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)*$',
        ).hasMatch(package) ||
        !RegExp(r'^\d+$').hasMatch(user)) {
      throw const FormatException('包名或用户无效');
    }
    final verb = switch (action) {
      AppAction.disable => 'disable-user',
      AppAction.enable => 'enable',
      AppAction.hide => 'hide',
      AppAction.restore => 'unhide',
    };
    final args = ['pm', verb, '--user', user, package];
    final command = root
        ? [
            'adb',
            'shell',
            'su',
            '-c',
            quotePosix(args.map(quotePosix).join(' ')),
          ]
        : ['adb', 'shell', ...args];
    final result = await session.run(command, cancellation: cancellation);
    final expected = switch (action) {
      AppAction.disable => 'new state: disabled-user',
      AppAction.enable => 'new state: enabled',
      AppAction.hide => 'new hidden state: true',
      AppAction.restore => 'new hidden state: false',
    };
    if (!result.stdout.toString().contains('Package $package $expected')) {
      throw StateError('系统未确认修改成功：${result.stdout} ${result.stderr}');
    }
  }
}
