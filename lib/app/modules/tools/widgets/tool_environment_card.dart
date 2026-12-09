import 'package:adb_tool/utils/app_output.dart';
import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import '../../../../pages/local_files_page.dart';
import '../../../widgets/app_logo.dart';

import '../services/tool_environment.dart';

class ToolEnvironmentCard extends StatelessWidget {
  final ToolEnvironment? environment;
  final VoidCallback? onReady;
  const ToolEnvironmentCard({super.key, this.environment, this.onReady});

  Future<void> _complete(BuildContext context, ToolEnvironment tools) async {
    if (Platform.isLinux && tools.linuxInstallPlan != null) {
      final plan = tools.linuxInstallPlan!;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('补全 Linux 运行环境（需要 root）'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('将通过系统配置的软件源安装缺失的软件包：${plan.packages.join('、')}。'),
                  const SizedBox(height: 12),
                  const Text('系统将弹出 root 授权框。密码由系统处理，妙联不会读取或保存；只有安装命令会提权。'),
                  const SizedBox(height: 12),
                  SelectableText(
                    plan.displayCommands,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('授权并安装'),
            ),
          ],
        ),
      );
      if (yes != true || !context.mounted) return;
    }
    final ready = await tools.ensure(
      force: tools.directory != null,
      installLinux: Platform.isLinux,
    );
    if (context.mounted && ready) onReady?.call();
  }

  Future<void> _configure(BuildContext context, ToolEnvironment tools) async {
    var value = tools.proxyBase;
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('运行环境下载源'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: TextFormField(
              initialValue: value,
              decoration: const InputDecoration(
                labelText: 'GitHub 加速源',
                hintText: 'https://hub.wgen.top/',
                helperText: '留空使用 GitHub 直连',
              ),
              onChanged: (text) => value = text,
              validator: (text) {
                try {
                  ToolEnvironment.normalizeProxy(text ?? '');
                  return null;
                } catch (_) {
                  return '请输入有效的 HTTPS 地址';
                }
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, value);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) {
      try {
        await tools.setProxy(result);
      } catch (error, stack) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                reportAppError(
                  error,
                  stackTrace: stack,
                  task: '运行环境',
                  summary: '配置下载源失败，请查看日志',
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
  }

  @override
  Widget build(BuildContext context) {
    final tools = environment ?? ToolEnvironment.instance;
    return AnimatedBuilder(
      animation: tools,
      builder: (context, _) => Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'ADB / scrcpy / Fastboot 运行环境',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 8),
              const SizedBox(height: 12),
              Text(tools.message),
              if (Platform.isLinux)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    '首次补全缺失工具需要 root 授权。安装完成后以普通用户运行；已就绪时只检查，不自动升级系统软件包。',
                  ),
                ),
              if (tools.phase == ToolPhase.failed) const ViewLogsButton(),
              if (tools.busy) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: tools.progress),
                if (tools.progress != null)
                  Text('${(tools.progress! * 100).toStringAsFixed(0)}%'),
              ],
              if (!Platform.isAndroid)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('详细信息'),
                  children: [
                    if (tools.directory != null)
                      SelectableText('安装位置：${tools.directory}'),
                    if (Platform.isLinux) ...[
                      for (final entry in tools.linuxExecutables.entries)
                        SelectableText('${entry.key}：${entry.value}'),
                      if (tools.linuxInstallPlan != null) ...[
                        const SizedBox(height: 8),
                        SelectableText(
                          '安装命令：\n${tools.linuxInstallPlan!.displayCommands}',
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        '通过系统包管理器下载并验证软件包；需要桌面 PolicyKit 授权代理。没有授权框时可在终端手动安装后重新检查。',
                      ),
                    ] else
                      Text(
                        '下载源：${tools.proxyBase.isEmpty ? 'GitHub 直连' : tools.proxyBase}',
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (Platform.isAndroid)
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const LocalFilesPage(),
                        ),
                      ),
                      icon: const Icon(Icons.folder_open),
                      label: const Text('本机文件'),
                    ),
                  if (!Platform.isAndroid)
                    FilledButton.icon(
                      onPressed: tools.busy
                          ? null
                          : () => _complete(context, tools),
                      icon: const Icon(Icons.download),
                      label: Text(
                        Platform.isLinux
                            ? tools.phase == ToolPhase.ready
                                  ? '检查环境'
                                  : tools.phase == ToolPhase.failed
                                  ? '重试补全（需要 root）'
                                  : '补全环境（需要 root）'
                            : tools.phase == ToolPhase.failed
                            ? '重试补全'
                            : tools.directory != null
                            ? '更新环境'
                            : '补全运行环境',
                      ),
                    ),
                  if (!Platform.isAndroid && !Platform.isLinux)
                    TextButton(
                      onPressed: tools.busy
                          ? null
                          : () => _configure(context, tools),
                      child: const Text('配置下载源'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 完成环境准备后再创建业务页面，避免首次启动 ADB 调用抢先执行。
class ToolBootstrap extends StatefulWidget {
  final Widget child;
  final ToolEnvironment? environment;
  const ToolBootstrap({super.key, required this.child, this.environment});

  @override
  State<ToolBootstrap> createState() => _ToolBootstrapState();
}

class _ToolBootstrapState extends State<ToolBootstrap> {
  bool _ready = false;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  void _showLogs() {
    if (mounted && !_ready) _scaffoldKey.currentState?.openEndDrawer();
  }

  @override
  void dispose() {
    logPanelRequests.removeListener(_showLogs);
    super.dispose();
  }

  ToolEnvironment get _tools => widget.environment ?? ToolEnvironment.instance;

  @override
  void initState() {
    super.initState();
    logPanelRequests.addListener(_showLogs);
    _prepare();
  }

  Future<void> _prepare() async {
    final ready = await _tools.ensure();
    if (mounted && ready) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;
    return Scaffold(
      key: _scaffoldKey,
      endDrawer: Drawer(
        width: 380,
        child: SafeArea(
          child: Column(
            children: [
              ListTile(
                title: const Text('运行日志'),
                trailing: IconButton(
                  tooltip: '关闭日志',
                  onPressed: () => _scaffoldKey.currentState?.closeEndDrawer(),
                  icon: const Icon(Icons.close),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ValueListenableBuilder<String>(
                    valueListenable: appOutputNotifier,
                    builder: (_, value, __) =>
                        SelectableText(value.isEmpty ? '暂无运行日志' : value),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        leading: const Padding(padding: EdgeInsets.all(12), child: AppLogo()),
        title: const Text('欢迎使用妙联'),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ToolEnvironmentCard(
                  environment: _tools,
                  onReady: () {
                    if (mounted) setState(() => _ready = true);
                  },
                ),
                AnimatedBuilder(
                  animation: _tools,
                  builder: (context, _) => TextButton(
                    onPressed: _tools.busy
                        ? null
                        : () => setState(() => _ready = true),
                    child: const Text('稍后配置，继续进入'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
