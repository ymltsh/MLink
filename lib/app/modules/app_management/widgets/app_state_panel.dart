import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter/material.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../services/app_state_service.dart';

class AppStatePanel extends StatefulWidget {
  final DeviceSession session;
  const AppStatePanel({super.key, required this.session});
  @override
  State<AppStatePanel> createState() => _AppStatePanelState();
}

class _AppStatePanelState extends State<AppStatePanel> {
  final _cancellation = ToolCancellation();
  final _search = TextEditingController();
  late final _service = AppStateService(widget.session);
  List<ManagedApp> _apps = [];
  String? _user;
  String? _selected;
  String? _message;
  bool _busy = false;
  bool _root = false;
  String _filter = '全部';
  static const labels = {
    AppAction.disable: '禁用',
    AppAction.enable: '启用',
    AppAction.hide: '隐藏',
    AppAction.restore: '恢复显示',
  };

  @override
  void dispose() {
    _cancellation.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final user = await _service.currentUser(_cancellation);
      final apps = await _service.load(user, _cancellation);
      if (!mounted) return;
      setState(() {
        _user = user;
        _apps = apps;
        _selected = null;
      });
    } on ToolCancelled {
      // 页面已关闭
    } catch (error, stack) {
      if (mounted) {
        setState(() {
          _apps = [];
          _user = null;
          _selected = null;
          _message = reportAppError(
            error,
            stackTrace: stack,
            task: '应用状态',
            summary: '读取失败，请查看日志',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply(AppAction action) async {
    final package = _selected;
    final user = _user;
    if (package == null || user == null || _busy) return;
    final root = _root;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${labels[action]}应用'),
        content: Text(
          '设备：${widget.session.serial}\nAndroid 用户：$user\n包名：$package\n\n'
          '${action == AppAction.disable || action == AppAction.hide ? '该应用将无法正常使用，系统组件可能影响设备功能。可在此处启用或恢复显示。' : '将恢复该应用对应的启用或显示状态。'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await _service.apply(package, user, action, _cancellation, root: root);
      final apps = await _service.load(user, _cancellation);
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _message = '${labels[action]}成功：$package';
      });
    } on ToolCancelled {
      // 页面已关闭
    } catch (error, stack) {
      if (mounted) {
        setState(
          () => _message = reportAppError(
            error,
            stackTrace: stack,
            task: '应用状态',
            summary: '操作未完成，请查看日志',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps
        .where(
          (app) =>
              app.package.contains(_search.text.trim()) &&
              (_filter == '全部' ||
                  _filter == '已禁用' && app.disabled ||
                  _filter == '已隐藏' && app.hidden),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: _busy ? null : _load,
              child: const Text('读取应用状态'),
            ),
            if (_user != null) Text('Android 用户：$_user'),
            for (final filter in ['全部', '已禁用', '已隐藏'])
              ChoiceChip(
                label: Text(filter),
                selected: _filter == filter,
                onSelected: _busy
                    ? null
                    : (_) => setState(() => _filter = filter),
              ),
          ],
        ),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: '按包名筛选（包含已隐藏应用）'),
        ),
        if (_apps.isNotEmpty)
          SizedBox(
            height: 240,
            child: ListView.builder(
              itemCount: apps.length,
              itemBuilder: (_, index) {
                final app = apps[index];
                return ListTile(
                  selected: _selected == app.package,
                  leading: Icon(
                    _selected == app.package
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  onTap: _busy
                      ? null
                      : () => setState(() => _selected = app.package),
                  title: Text(app.package),
                  subtitle: Text(
                    '${app.disabled ? '已禁用' : '未禁用'} · ${app.hidden ? '已隐藏' : '未隐藏'}',
                  ),
                );
              },
            ),
          ),
        if (_apps.isNotEmpty && apps.isEmpty) const Text('没有符合筛选条件的应用'),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('使用 Root（设备需已 Root 并授权）'),
          subtitle: const Text('部分系统限制 ADB 隐藏/恢复权限，失败时可选择 Root 重试。'),
          value: _root,
          onChanged: _busy
              ? null
              : (value) => setState(() => _root = value ?? false),
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final action in AppAction.values)
              OutlinedButton(
                onPressed: _busy || _selected == null
                    ? null
                    : () => _apply(action),
                child: Text(labels[action]!),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null) SelectableText(_message!),
        if (_message?.contains('失败') == true ||
            _message?.contains('未完成') == true)
          const ViewLogsButton(),
      ],
    );
  }
}
