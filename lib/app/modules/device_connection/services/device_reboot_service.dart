import '../../tools/services/device_session.dart';
import '../../tools/services/shell_quote.dart';
import '../../tools/services/tool_cancellation.dart';

enum DeviceRebootMode {
  normal('普通重启'),
  fastboot('Fastboot'),
  recovery('Recovery'),
  hot('热重启');

  final String label;
  const DeviceRebootMode(this.label);
}

class DeviceRebootService {
  final DeviceSession session;
  const DeviceRebootService(this.session);

  Future<void> reboot(DeviceRebootMode mode, ToolCancellation token) async {
    if (mode == DeviceRebootMode.hot) {
      final root = await session.run([
        'adb',
        'shell',
        'su',
        '-c',
        quotePosix('id -u'),
      ], cancellation: token);
      if (root.stdout.toString().trim() != '0') {
        throw StateError('热重启需要设备授予 Root 权限');
      }
    }
    final command = switch (mode) {
      DeviceRebootMode.normal => ['adb', 'reboot'],
      DeviceRebootMode.fastboot => ['adb', 'reboot', 'bootloader'],
      DeviceRebootMode.recovery => ['adb', 'reboot', 'recovery'],
      DeviceRebootMode.hot => [
        'adb',
        'shell',
        'su',
        '-c',
        quotePosix('setprop ctl.restart zygote'),
      ],
    };
    final result = await session.run(command, cancellation: token);
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (RegExp(
      r'permission denied|not permitted|failed|failure|error:',
      caseSensitive: false,
    ).hasMatch(output)) {
      throw StateError(output);
    }
  }
}
