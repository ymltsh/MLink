import 'package:flutter/material.dart';
import '../app/widgets/workspace_components.dart';
import '../app/modules/device_connection/services/device_reboot_service.dart';
import '../app/modules/tools/services/device_session.dart';
import '../app/modules/tools/services/tool_cancellation.dart';
import '../utils/app_output.dart';

class DeviceOperationsPage extends StatefulWidget {
  final Function(List<String>) onRunCommand;
  final DeviceSession? session;
  const DeviceOperationsPage({
    super.key,
    required this.onRunCommand,
    this.session,
  });

  @override
  State<DeviceOperationsPage> createState() => _DeviceOperationsPageState();
}

class _DeviceOperationsPageState extends State<DeviceOperationsPage> {
  final _token = ToolCancellation();
  bool _busy = false, _error = false;
  String? _message;
  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  Future<void> _reboot(DeviceRebootMode mode) async {
    final session = widget.session;
    if (_busy || session?.serial == null) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(mode.label),
        content: Text(
          '设备：${session!.serial}\n\n${switch (mode) {
            DeviceRebootMode.normal => '设备将重新启动，当前连接和任务会中断。',
            DeviceRebootMode.fastboot => '进入 Bootloader / Fastboot 模式，ADB 将不可用。需要在设备上或通过 Fastboot 返回系统。',
            DeviceRebootMode.recovery => '进入 Recovery 模式，可能需要在设备上操作以返回系统。',
            DeviceRebootMode.hot => '需要设备已 Root 并授权。将重启 Android 框架、结束运行中的应用，未保存内容可能丢失。',
          }}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认重启'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _error = false;
    });
    try {
      await DeviceRebootService(session!).reboot(mode, _token);
      if (mounted) setState(() => _message = '${mode.label}请求已发送');
      appendAppOutput('${mode.label}请求已发送', task: '设备控制');
    } on ToolCancelled {
      /* Page closed. */
    } catch (e, stack) {
      if (mounted) {
        setState(() {
          _error = true;
          _message = reportAppError(
            e,
            stackTrace: stack,
            task: '设备控制',
            summary: '${mode.label}未完成，请查看日志',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
    children: [
      _section('导航按键', [
        ('返回', Icons.arrow_back_rounded, '4'),
        ('主屏幕', Icons.home_outlined, '3'),
        ('最近任务', Icons.view_carousel_outlined, '187'),
      ]),
      const SizedBox(height: 20),
      _section('音量控制', [
        ('降低音量', Icons.volume_down_outlined, '25'),
        ('增加音量', Icons.volume_up_outlined, '24'),
        ('静音', Icons.volume_off_outlined, '164'),
      ]),
      const SizedBox(height: 20),
      _section('屏幕与电源', [('电源键', Icons.power_settings_new_rounded, '26')]),
      const SizedBox(height: 20),
      WorkspaceSection(
        title: '重启菜单',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final mode in DeviceRebootMode.values)
                  OutlinedButton.icon(
                    key: ValueKey('reboot-${mode.name}'),
                    onPressed: _busy || widget.session?.serial == null
                        ? null
                        : () => _reboot(mode),
                    icon: Icon(switch (mode) {
                      DeviceRebootMode.normal => Icons.restart_alt,
                      DeviceRebootMode.fastboot => Icons.memory,
                      DeviceRebootMode.recovery => Icons.build_outlined,
                      DeviceRebootMode.hot => Icons.bolt,
                    }, size: 20),
                    label: Text(
                      mode == DeviceRebootMode.hot ? '热重启（Root）' : mode.label,
                    ),
                  ),
              ],
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: _error
                    ? WorkspaceNotice(_message!, error: true)
                    : Text(_message!),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _section(String title, List<(String, IconData, String)> actions) =>
      WorkspaceSection(
        title: title,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: actions
              .map(
                (action) => OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => widget.onRunCommand([
                          'adb',
                          'shell',
                          'input',
                          'keyevent',
                          action.$3,
                        ]),
                  icon: Icon(action.$2, size: 20),
                  label: Text(action.$1),
                ),
              )
              .toList(),
        ),
      );
}
