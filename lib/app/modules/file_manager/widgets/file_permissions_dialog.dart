import 'package:flutter/material.dart';
import '../models/file_entry.dart';
import '../models/file_permissions.dart';

class PermissionChange {
  final String mode;
  final bool recursive;
  const PermissionChange(this.mode, this.recursive);
}

class FilePermissionsDialog extends StatefulWidget {
  final List<FileEntry> files;
  final bool useRoot;
  final String? device;
  const FilePermissionsDialog({
    super.key,
    required this.files,
    this.useRoot = false,
    this.device,
  });
  @override
  State<FilePermissionsDialog> createState() => _FilePermissionsDialogState();
}

class _FilePermissionsDialogState extends State<FilePermissionsDialog> {
  final _mode = TextEditingController();
  bool _recursive = false;
  String? _error;
  int? get _value {
    try {
      return FilePermissions.parse(_mode.text);
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final modes = widget.files
        .map((file) => FilePermissions.fromSymbolic(file.permission))
        .toSet();
    if (modes.length == 1 && modes.first != null) {
      _mode.text = FilePermissions.octal(modes.first!);
    }
  }

  @override
  void dispose() {
    _mode.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    int value;
    try {
      value = FilePermissions.parse(_mode.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message.toString());
      return;
    }
    final mode = FilePermissions.octal(value);
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认设置权限'),
        content: SingleChildScrollView(
          child: Text(
            '${widget.device == null ? '' : '设备：${widget.device}\n\n'}${widget.files.map((file) => file.path).join('\n')}\n\n'
            '新权限：$mode（${FilePermissions.symbolic(value)}）\n'
            '${_recursive ? '递归应用到文件夹及全部子文件和子目录，跳过符号链接。\n' : '仅修改所选条目。\n'}'
            '${widget.useRoot ? '使用已开启的 Root 模式。\n' : ''}'
            '权限变更可能影响文件访问和应用运行。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认应用'),
          ),
        ],
      ),
    );
    if (mounted && accepted == true) {
      Navigator.pop(context, PermissionChange(mode, _recursive));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('设置权限'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.files.length == 1
                  ? widget.files.first.name
                  : '已选 ${widget.files.length} 项',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 20),
            TextField(
              key: const ValueKey('permission-octal'),
              controller: _mode,
              decoration: InputDecoration(
                labelText: '八进制权限',
                hintText: '例如 644、755',
                errorText: _error,
              ),
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 12),
            Table(
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(),
                2: FlexColumnWidth(),
                3: FlexColumnWidth(),
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                const TableRow(
                  children: [
                    SizedBox(),
                    Center(child: Text('读')),
                    Center(child: Text('写')),
                    Center(child: Text('执行')),
                  ],
                ),
                for (var row = 0; row < 3; row++)
                  TableRow(
                    children: [
                      Text(['所有者', '用户组', '其他用户'][row]),
                      for (var col = 0; col < 3; col++)
                        Checkbox(
                          key: ValueKey('permission-$row-$col'),
                          value:
                              _value != null &&
                              _value! & (1 << (8 - row * 3 - col)) != 0,
                          onChanged: _value == null
                              ? null
                              : (checked) => setState(() {
                                  final mask = 1 << (8 - row * 3 - col);
                                  _mode.text = FilePermissions.octal(
                                    checked! ? _value! | mask : _value! & ~mask,
                                  );
                                  _error = null;
                                }),
                        ),
                    ],
                  ),
              ],
            ),
            if (_value != null)
              Text(
                FilePermissions.symbolic(_value!),
                style: const TextStyle(fontFamily: 'Consolas'),
              ),
            if (widget.files.any((file) => file.isDirectory))
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _recursive,
                onChanged: (v) => setState(() => _recursive = v!),
                title: const Text('递归应用到子文件和子目录'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _confirm, child: const Text('应用')),
    ],
  );
}
