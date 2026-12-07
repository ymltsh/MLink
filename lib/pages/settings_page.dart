import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter/material.dart';
import '../core/config/app_config.dart';
import '../app/modules/settings/widgets/update_check_tile.dart';
import '../app/modules/tools/widgets/tool_environment_card.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../utils/settings_manager.dart';
import '../app/widgets/workspace_components.dart';
import '../app/widgets/app_logo.dart';
import 'package:adb_tool/app/modules/settings/bloc/theme_cubit.dart';

class SettingsPage extends StatelessWidget {
  final TextEditingController defaultBitrateController;
  final TextEditingController defaultResolutionController;
  final TextEditingController defaultDpiController;
  final Future<bool> Function(List<String>) onRunCommand;
  final bool canControlDevice;
  final bool keepScreenOn;
  final bool showTouches;
  final bool autoScanAndConnect;
  final bool turnScreenOff; // 添加新属性
  final bool enableH265;
  final bool enablePhysicalKeyboard;
  final bool disableAudio;
  final bool enableRecording;
  final bool autoCleanAdbProcess;
  final ValueChanged<bool> onKeepScreenOnChanged;
  final ValueChanged<bool> onShowTouchesChanged;
  final ValueChanged<bool> onAutoScanAndConnectChanged;
  final ValueChanged<bool> onTurnScreenOffChanged; // 添加新属性
  final ValueChanged<bool> onEnableH265Changed;
  final ValueChanged<bool> onEnablePhysicalKeyboardChanged;
  final ValueChanged<bool> onDisableAudioChanged;
  final ValueChanged<bool> onEnableRecordingChanged;
  final ValueChanged<bool> onAutoCleanAdbProcessChanged;
  final VoidCallback onManualCleanAdbProcess;

  const SettingsPage({
    super.key,
    required this.defaultBitrateController,
    required this.defaultResolutionController,
    required this.defaultDpiController,
    required this.onRunCommand,
    this.canControlDevice = true,
    required this.keepScreenOn,
    required this.showTouches,
    required this.autoScanAndConnect,
    required this.onKeepScreenOnChanged,
    required this.onShowTouchesChanged,
    required this.onAutoScanAndConnectChanged,
    required this.turnScreenOff, // 添加新参数
    required this.onTurnScreenOffChanged, // 添加新参数
    required this.enableH265,
    required this.enablePhysicalKeyboard,
    required this.onEnableH265Changed,
    required this.onEnablePhysicalKeyboardChanged,
    required this.disableAudio,
    required this.enableRecording,
    required this.onDisableAudioChanged,
    required this.onEnableRecordingChanged,
    required this.autoCleanAdbProcess,
    required this.onAutoCleanAdbProcessChanged,
    required this.onManualCleanAdbProcess,
  });

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
    children: [
      WorkspaceColumns(
        primary: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _appearance(context),
            const SizedBox(height: 20),
            WorkspaceSection(
              title: '投屏默认值',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _number(
                    defaultBitrateController,
                    '默认码率（Mbps）',
                    1000,
                    (value) =>
                        SettingsManager.saveSettings(defaultBitrate: value),
                  ),
                  const SizedBox(height: 16),
                  _number(
                    defaultResolutionController,
                    '默认最大边长（px）',
                    32768,
                    (value) =>
                        SettingsManager.saveSettings(defaultResolution: value),
                  ),
                  const SizedBox(height: 16),
                  _number(
                    defaultDpiController,
                    '虚拟显示 DPI',
                    32768,
                    (value) => SettingsManager.saveSettings(defaultDpi: value),
                  ),
                  const SizedBox(height: 12),
                  _switch(
                    '投屏时关闭手机屏幕',
                    '投屏操作时关闭目标设备屏幕',
                    turnScreenOff,
                    onTurnScreenOffChanged,
                  ),
                  _switch(
                    '默认传输音频',
                    '传输目标设备的声音',
                    !disableAudio,
                    (value) => onDisableAudioChanged(!value),
                  ),
                  _switch(
                    '默认录制视频',
                    '投屏启动时同时录制',
                    enableRecording,
                    onEnableRecordingChanged,
                  ),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('高级投屏默认值'),
                    children: [
                      _switch(
                        'H.265 编码',
                        '需要设备编码器支持',
                        enableH265,
                        onEnableH265Changed,
                      ),
                      _switch(
                        '转发物理键盘',
                        '使用 UHID 模式转发键盘输入',
                        enablePhysicalKeyboard,
                        onEnablePhysicalKeyboardChanged,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        secondary: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToolEnvironmentCard(),
            const SizedBox(height: 20),
            WorkspaceSection(
              title: '连接与设备偏好',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _switch(
                    '启动时自动扫描连接',
                    '读取当前物理网卡网段并使用已保存端口',
                    autoScanAndConnect,
                    onAutoScanAndConnectChanged,
                  ),
                  _switch(
                    '保持屏幕常亮',
                    canControlDevice ? '立即应用到当前设备' : '请先选择设备',
                    keepScreenOn,
                    canControlDevice
                        ? (value) => _applyDevice(
                            context,
                            [
                              'adb',
                              'shell',
                              'settings',
                              'put',
                              'system',
                              'screen_off_timeout',
                              value ? '2147483647' : '60000',
                            ],
                            onKeepScreenOnChanged,
                            value,
                          )
                        : null,
                  ),
                  _switch(
                    '显示触摸点',
                    canControlDevice ? '立即应用到当前设备' : '请先选择设备',
                    showTouches,
                    canControlDevice
                        ? (value) => _applyDevice(
                            context,
                            [
                              'adb',
                              'shell',
                              'settings',
                              'put',
                              'system',
                              'show_touches',
                              value ? '1' : '0',
                            ],
                            onShowTouchesChanged,
                            value,
                          )
                        : null,
                  ),
                  const Divider(),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('本应用进程维护'),
                    children: [
                      _switch(
                        '启动时清理本应用 ADB 客户端',
                        '保留共享 ADB 服务与其他应用的进程',
                        autoCleanAdbProcess,
                        onAutoCleanAdbProcessChanged,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: onManualCleanAdbProcess,
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 18,
                          ),
                          label: const Text('立即清理本应用客户端'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            WorkspaceSection(
              title: '关于妙联',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '妙联 MLink',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: AppLogo(size: 64),
                  ),
                  const SizedBox(height: 8),
                  const SizedBox(height: 16),
                  const Text(
                    '版本 ${AppConfig.appVersion}+${AppConfig.appBuild}',
                  ),
                  const SizedBox(height: 4),
                  const Text('开源协议：${AppConfig.appLicense}'),
                  const SizedBox(height: 12),
                  const UpdateCheckTile(),
                  TextButton(
                    onPressed: () => showLicensePage(
                      context: context,
                      applicationName: AppConfig.appName,
                      applicationVersion:
                          '${AppConfig.appVersion}+${AppConfig.appBuild}',
                    ),
                    child: const Text('开源许可'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _number(
    TextEditingController controller,
    String label,
    int max,
    ValueChanged<String> onValid,
  ) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    autovalidateMode: AutovalidateMode.onUserInteraction,
    decoration: InputDecoration(labelText: label),
    validator: (text) {
      final value = int.tryParse(text?.trim() ?? '');
      return value == null || value < 1 || value > max
          ? '请输入 1–$max 的整数'
          : null;
    },
    onChanged: (text) {
      final value = int.tryParse(text.trim());
      if (value != null && value >= 1 && value <= max) {
        onValid(value.toString());
      }
    },
  );

  Widget _switch(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool>? onChanged,
  ) => Tooltip(
    message: subtitle,
    child: SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: onChanged == null ? Text(subtitle) : null,
      value: value,
      onChanged: onChanged,
    ),
  );

  Future<void> _applyDevice(
    BuildContext context,
    List<String> command,
    ValueChanged<bool> onSuccess,
    bool value,
  ) async {
    try {
      final success = await onRunCommand(command);
      if (!context.mounted) return;
      if (success) {
        onSuccess(value);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('未能应用设置，请检查设备连接后重试'),
            action: SnackBarAction(
              label: '查看日志',
              onPressed: () => showLogPanel(context),
            ),
          ),
        );
      }
    } catch (error, stack) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              reportAppError(
                error,
                stackTrace: stack,
                task: '设置',
                summary: '应用设置失败，请查看日志',
              ),
            ),
            action: SnackBarAction(
              label: '查看日志',
              onPressed: () => showLogPanel(context),
            ),
          ),
        );
      }
    }
  }

  Widget _appearance(BuildContext context) => WorkspaceSection(
    title: '外观',
    child: BlocBuilder<ThemeCubit, ThemeState>(
      builder: (context, state) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in [
                (ThemeMode.system, '跟随系统', Icons.brightness_auto_outlined),
                (ThemeMode.light, '浅色', Icons.light_mode_outlined),
                (ThemeMode.dark, '深色', Icons.dark_mode_outlined),
              ])
                ChoiceChip(
                  label: Text(mode.$2),
                  avatar: Icon(mode.$3, size: 18),
                  selected: state.themeMode == mode.$1,
                  onSelected: (_) =>
                      context.read<ThemeCubit>().setThemeMode(mode.$1),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('强调色', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in [
                (const Color(0xFF0ABAB5), '青绿'),
                (Colors.blue, '蓝色'),
                (Colors.purple, '紫色'),
                (Colors.green, '绿色'),
                (Colors.orange, '橙色'),
                (Colors.red, '红色'),
                (Colors.pink, '粉色'),
                (Colors.teal, '深青'),
              ])
                Tooltip(
                  message: color.$2,
                  child: ChoiceChip(
                    label: Text(color.$2),
                    avatar: CircleAvatar(backgroundColor: color.$1, radius: 8),
                    selected: state.seedColor.toARGB32() == color.$1.toARGB32(),
                    onSelected: (_) =>
                        context.read<ThemeCubit>().setSeedColor(color.$1),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _customColor(context, state.seedColor),
              icon: const Icon(Icons.palette_outlined, size: 18),
              label: const Text('自定义强调色'),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _customColor(BuildContext context, Color current) async {
    var hex = current
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .toUpperCase();
    final form = GlobalKey<FormState>();
    final result = await showDialog<Color>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('自定义强调色'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: hex,
            decoration: const InputDecoration(
              labelText: '十六进制颜色',
              prefixText: '#',
              helperText: '输入 6 位 RGB 或 8 位 ARGB',
            ),
            onChanged: (value) => hex = value.trim().replaceFirst('#', ''),
            validator: (_) =>
                RegExp(r'^(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').hasMatch(hex)
                ? null
                : '请输入有效的颜色代码',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(
                  dialogContext,
                  Color(int.parse(hex.length == 6 ? 'FF$hex' : hex, radix: 16)),
                );
              }
            },
            child: const Text('应用'),
          ),
        ],
      ),
    );
    if (context.mounted && result != null) {
      await context.read<ThemeCubit>().setSeedColor(result);
    }
  }
}
