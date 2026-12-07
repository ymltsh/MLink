import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import '../../tools/services/local_file_access.dart';
import 'package:flutter/services.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../services/app_export_service.dart';

class AppExportDialog extends StatefulWidget {
  final DeviceSession session;
  final String package, name;
  final ToolCancellation? owner;
  final Future<String?> Function()? pickDirectory;
  const AppExportDialog({
    super.key,
    required this.session,
    required this.package,
    required this.name,
    this.owner,
    this.pickDirectory,
  });
  @override
  State<AppExportDialog> createState() => _AppExportDialogState();
}

class _AppExportDialogState extends State<AppExportDialog> {
  final _token = ToolCancellation();
  late final _cancel = _token.cancel;
  String? _destination, _error, _progress;
  AppExportResult? _result;
  bool _busy = false, _picking = false;
  @override
  void initState() {
    super.initState();
    widget.owner?.add(_cancel);
  }

  @override
  void dispose() {
    widget.owner?.remove(_cancel);
    _token.cancel();
    super.dispose();
  }

  Future<void> _export() async {
    if (_busy || _destination == null || _result != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await AppExportService(widget.session).export(
        widget.package,
        _destination!,
        _token,
        onProgress: (current, total, name) {
          if (mounted) setState(() => _progress = '正在提取 $current/$total：$name');
        },
      );
      _token.check();
      await LocalFileAccess.finishSave(_destination!);
      if (mounted) setState(() => _result = result);
    } on ToolCancelled {
      if (mounted) setState(() => _error = '提取已取消');
    } catch (e, stack) {
      if (mounted) {
        setState(
          () => _error = reportAppError(
            e,
            stackTrace: stack,
            task: '安装包提取',
            summary: '提取失败，请查看日志',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('提取安装包'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.name, style: Theme.of(context).textTheme.titleMedium),
            Text(widget.package, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 20),
            if (_result == null) ...[
              Text(
                _destination == null
                    ? '请选择保存目录'
                    : Platform.isAndroid
                    ? '已选择系统保存目录'
                    : _destination!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy || _picking
                    ? null
                    : () async {
                        setState(() => _picking = true);
                        try {
                          final directory =
                              await (widget.pickDirectory?.call() ??
                                  LocalFileAccess.pickDirectory());
                          if (mounted && directory != null) {
                            setState(() => _destination = directory);
                          }
                        } catch (e, stack) {
                          if (mounted) {
                            setState(
                              () => _error = reportAppError(
                                e,
                                stackTrace: stack,
                                task: '安装包提取',
                                summary: '选择目录失败，请查看日志',
                              ),
                            );
                          }
                        } finally {
                          if (mounted) setState(() => _picking = false);
                        }
                      },
                icon: const Icon(Icons.folder_open),
                label: const Text('选择保存目录'),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(_progress ?? '正在读取安装包…'),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (_result != null) ...[
              Text('已提取 ${_result!.files.length} 个 APK'),
              const SizedBox(height: 12),
              SelectableText(_result!.directory),
              if (_result!.files.length > 1)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('包含拆分 APK，重新安装时需一并安装。'),
                ),
              TextButton(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: _result!.directory)),
                child: const Text('复制保存路径'),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      if (_error != null) const ViewLogsButton(),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_busy ? '取消并关闭' : '关闭'),
      ),
      if (_result == null)
        FilledButton(
          onPressed:
              _busy || _picking || _destination == null || _token.isCancelled
              ? null
              : _export,
          child: const Text('开始提取'),
        ),
    ],
  );
}
