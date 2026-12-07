import 'package:adb_tool/app/widgets/view_logs_button.dart';
import 'package:adb_tool/utils/app_output.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../services/app_state_service.dart';

class AppInstallerDialog extends StatefulWidget {
  final DeviceSession session;
  const AppInstallerDialog({super.key, required this.session});
  @override
  State<AppInstallerDialog> createState() => _AppInstallerDialogState();
}

class _AppInstallerDialogState extends State<AppInstallerDialog> {
  final _token = ToolCancellation();
  String? _path, _message;
  bool _busy = false, _legacy = false, _failed = false;
  @override
  void dispose() {
    _token.cancel();
    super.dispose();
  }

  Future<void> _install() async {
    if (_busy || _path == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final user = await AppStateService(widget.session).currentUser(_token);
      final result = await widget.session.run([
        'adb',
        'install',
        '--user',
        user,
        if (_legacy) '--bypass-low-target-sdk-block',
        _path!,
      ], cancellation: _token);
      if (!result.stdout.toString().contains('Success')) {
        throw StateError(result.stdout.toString());
      }
      if (mounted) {
        setState(() {
          _failed = false;
          _message = '安装成功';
        });
      }
    } on ToolCancelled {
      /* Closed. */
    } catch (e, stack) {
      if (mounted) {
        setState(() {
          _failed = true;
          _message = reportAppError(
            e,
            stackTrace: stack,
            task: '安装',
            summary: '安装失败，请查看日志',
          );
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('安装 APK'),
    content: SizedBox(
      width: 480,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _path ?? '未选择安装包',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      final result = await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: ['apk'],
                      );
                      if (mounted && result?.files.single.path != null) {
                        setState(() {
                          _path = result!.files.single.path;
                          _message = null;
                        });
                      }
                    },
              icon: const Icon(Icons.folder_open),
              label: const Text('选择 APK'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _legacy,
              onChanged: _busy ? null : (v) => setState(() => _legacy = v!),
              title: const Text('允许低 SDK 应用（Android 14+）'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_message != null)
              Text(
                _message!,
                style: TextStyle(
                  color: _failed ? Theme.of(context).colorScheme.error : null,
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (_failed) const ViewLogsButton(),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_busy ? '取消并关闭' : '关闭'),
      ),
      FilledButton(
        onPressed: _busy || _path == null ? null : _install,
        child: const Text('安装'),
      ),
    ],
  );
}
