import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter/material.dart';
import '../../screen_mirroring/models/mirror_config.dart';

typedef MirrorApp =
    Future<void> Function(String package, String size, String dpi);

class AppMirrorDialog extends StatefulWidget {
  final String package, name;
  final MirrorApp onStart;
  const AppMirrorDialog({
    super.key,
    required this.package,
    required this.name,
    required this.onStart,
  });
  @override
  State<AppMirrorDialog> createState() => _AppMirrorDialogState();
}

class _AppMirrorDialogState extends State<AppMirrorDialog> {
  final _size = TextEditingController(text: '1920x1080');
  final _dpi = TextEditingController();
  bool _busy = false, _started = false;
  String? _error;
  @override
  void dispose() {
    _size.dispose();
    _dpi.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_busy || _started) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      const MirrorConfig().command(
        package: widget.package,
        displaySize: _size.text,
        dpiOverride: _dpi.text,
      );
      await widget.onStart(widget.package, _size.text.trim(), _dpi.text.trim());
      if (mounted) setState(() => _started = true);
    } on FormatException catch (e, stack) {
      if (mounted) {
        setState(
          () => _error = reportAppError(
            e,
            stackTrace: stack,
            task: '投屏',
            summary: e.message.toString(),
          ),
        );
      }
    } catch (e, stack) {
      if (mounted) {
        setState(
          () => _error = reportAppError(
            e,
            stackTrace: stack,
            task: '投屏',
            summary: '启动失败，请查看日志',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('单应用投屏'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.name, style: Theme.of(context).textTheme.titleMedium),
            Text(widget.package, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 24),
            TextField(
              controller: _size,
              enabled: !_busy && !_started,
              decoration: const InputDecoration(
                labelText: '虚拟显示分辨率',
                hintText: '1920x1080',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _dpi,
              enabled: !_busy && !_started,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'DPI',
                hintText: '留空使用默认值',
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_started)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Text('投屏窗口已启动，可通过顶部按钮停止'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (_error != null) const ViewLogsButton(),
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
      FilledButton(
        onPressed: _busy || _started ? null : _start,
        child: Text(_busy ? '正在启动…' : '开始投屏'),
      ),
    ],
  );
}
