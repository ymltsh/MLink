import 'package:flutter/material.dart';

import '../operation_program.dart';
import '../operation_workflow.dart';
import '../operation_key_presets.dart';
import '../operation_adb_command.dart';
import '../../../../utils/app_output.dart';

IconData operationNodeIcon(OperationNodeType type) => switch (type) {
  OperationNodeType.tap => Icons.touch_app_outlined,
  OperationNodeType.swipe => Icons.swipe_outlined,
  OperationNodeType.key => Icons.keyboard_outlined,
  OperationNodeType.text => Icons.text_fields,
  OperationNodeType.wait => Icons.hourglass_bottom,
  OperationNodeType.recording => Icons.fiber_manual_record_outlined,
  OperationNodeType.loop => Icons.repeat,
  OperationNodeType.condition => Icons.call_split,
  OperationNodeType.openApp => Icons.open_in_new,
  OperationNodeType.stopApp => Icons.stop_circle_outlined,
  OperationNodeType.adbCommand => Icons.terminal,
};

class OperationNodeInspector extends StatefulWidget {
  final OperationNode node;
  final OperationWorkflow workflow;
  final bool locked;
  final ValueChanged<OperationNode> onChanged;
  final ValueChanged<bool> onValidityChanged;
  final VoidCallback? onRecord, onRun;
  final Future<String?> Function()? onPickApp;
  const OperationNodeInspector({
    super.key,
    required this.node,
    required this.workflow,
    required this.locked,
    required this.onChanged,
    required this.onValidityChanged,
    this.onRecord,
    this.onRun,
    this.onPickApp,
  });

  @override
  State<OperationNodeInspector> createState() => _OperationNodeInspectorState();
}

class _OperationNodeInspectorState extends State<OperationNodeInspector> {
  final _form = GlobalKey<FormState>();
  final _fields = <String, TextEditingController>{};
  @override
  void initState() {
    super.initState();
    final n = widget.node;
    for (final entry in <String, String>{
      'title': n.title,
      'x': '${n.x}',
      'y': '${n.y}',
      'endX': '${n.endX}',
      'endY': '${n.endY}',
      'duration': '${n.durationMs}',
      'key': '${n.keyCode}',
      'repeat': '${n.repeat}',
      'text': n.text,
      'package': n.packageName,
      'adbCommand': n.adbCommand,
      'timeout': '${n.timeoutSeconds}',
    }.entries) {
      _fields[entry.key] = TextEditingController(text: entry.value);
    }
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _changed(String _) {
    final valid = _form.currentState?.validate() ?? false;
    widget.onValidityChanged(valid);
    if (!valid) return;
    int number(String key, int fallback) =>
        int.tryParse(_fields[key]!.text) ?? fallback;
    widget.onChanged(
      widget.node.copyWith(
        title: _fields['title']!.text,
        x: number('x', widget.node.x),
        y: number('y', widget.node.y),
        endX: number('endX', widget.node.endX),
        endY: number('endY', widget.node.endY),
        durationMs: number('duration', widget.node.durationMs),
        keyCode: number('key', widget.node.keyCode),
        repeat: number('repeat', widget.node.repeat),
        text: _fields['text']!.text,
        packageName: _fields['package']!.text.trim(),
        adbCommand: _fields['adbCommand']!.text,
        timeoutSeconds: number('timeout', widget.node.timeoutSeconds),
      ),
    );
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    int maxLines = 1,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: _fields[key],
      enabled: !widget.locked,
      minLines: maxLines > 1 ? 3 : 1,
      maxLines: maxLines,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 3,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      validator: validator,
      onChanged: _changed,
    ),
  );

  Widget _number(String key, String label, int min, int max) => _field(
    key,
    label,
    validator: (value) {
      final n = int.tryParse(value ?? '');
      return n == null || n < min || n > max ? '请输入 $min 至 $max 的整数' : null;
    },
  );

  Widget _coordinates(String x, String y, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _number(x, 'X', 0, widget.workflow.width - 1)),
          const SizedBox(width: 8),
          Expanded(child: _number(y, 'Y', 0, widget.workflow.height - 1)),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final program =
        node.type == OperationNodeType.recording &&
            node.recordingSource.isNotEmpty
        ? OperationProgram.parse(node.recordingSource)
        : null;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(operationNodeIcon(node.type)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    node.type.label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(node.type.description),
            const SizedBox(height: 20),
            _field(
              'title',
              '节点名称',
              hint: '留空时使用类型名称',
              validator: (v) => (v?.length ?? 0) > 80 ? '最多80个字符' : null,
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用节点'),
              subtitle: const Text('停用后保留节点，执行时跳过'),
              value: node.enabled,
              onChanged: widget.locked
                  ? null
                  : (v) => widget.onChanged(node.copyWith(enabled: v)),
            ),
            const Divider(height: 28),
            if ({
              OperationNodeType.tap,
              OperationNodeType.swipe,
            }.contains(node.type)) ...[
              Text(
                '工作流坐标基准：${widget.workflow.width} × ${widget.workflow.height}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _coordinates(
                'x',
                'y',
                node.type == OperationNodeType.tap ? '点击位置' : '起点',
              ),
            ],
            if (node.type == OperationNodeType.swipe) ...[
              _coordinates('endX', 'endY', '终点'),
              _number('duration', '持续时间（毫秒）', 1, 5000),
              const Text('起点和终点相同表示长按。'),
            ],
            if (node.type == OperationNodeType.key) ...[
              for (final group in operationKeyPresets.entries) ...[
                Text(group.key, style: Theme.of(context).textTheme.labelLarge),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final entry in group.value.entries)
                      ChoiceChip(
                        label: Text(entry.key),
                        selected: node.keyCode == entry.value,
                        onSelected: widget.locked
                            ? null
                            : (_) {
                                _fields['key']!.text = '${entry.value}';
                                _changed('');
                              },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 12),
              _number('key', 'Android 键码', 0, 288),
              const Text('电源键切换亮屏 / 灭屏。需要确定屏幕状态时可选择“唤醒屏幕”或“锁屏 / 休眠”；唤醒不会解除锁屏。'),
            ],
            if ({
              OperationNodeType.openApp,
              OperationNodeType.stopApp,
            }.contains(node.type)) ...[
              _field(
                'package',
                '应用包名',
                hint: '例如 com.android.settings',
                validator: (value) => isOperationAppPackage(value?.trim() ?? '')
                    ? null
                    : '请选择应用或填写有效包名',
              ),
              OutlinedButton.icon(
                onPressed: widget.locked || widget.onPickApp == null
                    ? null
                    : () async {
                        final package = await widget.onPickApp!();
                        if (!mounted || package == null || widget.locked)
                          return;
                        _fields['package']!.text = package;
                        _changed('');
                      },
                icon: const Icon(Icons.apps),
                label: const Text('从设备选择应用'),
              ),
              const SizedBox(height: 14),
              _number(
                'duration',
                node.type == OperationNodeType.openApp
                    ? '打开后等待（毫秒）'
                    : '结束后等待（毫秒）',
                0,
                600000,
              ),
              Text(
                node.type == OperationNodeType.openApp
                    ? '按执行时的当前 Android 用户打开应用。未安装、已停用或没有启动入口的应用会报告失败。'
                    : '强行停止执行时当前 Android 用户下的此应用。未保存的应用内内容可能丢失。',
              ),
            ],
            if (node.type == OperationNodeType.text)
              _field(
                'text',
                '输入内容',
                hint: '支持英文、数字、空格及 . _ @ , -，最多200字符',
                validator: (value) =>
                    value == null ||
                        value.trim().isEmpty ||
                        value.length > 200 ||
                        !RegExp(r'^[A-Za-z0-9 ._@,-]+$').hasMatch(value)
                    ? '请输入支持的 ASCII 文本'
                    : null,
              ),
            if (node.type == OperationNodeType.adbCommand) ...[
              _field(
                'adbCommand',
                'ADB 命令',
                hint: '例如 shell input keyevent 26；可保留 adb 前缀，无需填写 -s',
                maxLines: 8,
                validator: (value) {
                  try {
                    OperationAdbCommand.parse(value ?? '');
                    return null;
                  } on FormatException catch (error) {
                    return error.message;
                  }
                },
              ),
              _number('timeout', '超时时间（秒）', 1, 600),
              const Text(
                '命令绑定工作流的执行设备。shell 后的内容在目标 Android 上执行；其余子命令按独立参数传入 ADB，带空格的参数请加引号。',
              ),
              const SizedBox(height: 8),
              const Text(
                '输出和退出码写入自动化日志；失败或超时会停止工作流。读取日志可用 logcat -d，交互式终端不受支持。Android 仅支持内置 ADB 协议已实现的子命令。',
              ),
              TextButton.icon(
                onPressed: requestLogPanel,
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('查看命令日志'),
              ),
            ],
            if (node.type == OperationNodeType.wait)
              _number('duration', '等待时间（毫秒）', 0, 600000),
            if (node.type == OperationNodeType.loop) ...[
              _number('repeat', '循环次数', 1, 100),
              const Text('在画布的“循环体”内插入节点。循环节点也可以包含录制片段、判断或其他循环。'),
            ],
            if (node.type == OperationNodeType.condition) ...[
              _field(
                'package',
                '前台应用包名',
                hint: '例如 com.android.settings',
                validator: (value) =>
                    RegExp(
                      r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$',
                    ).hasMatch(value?.trim() ?? '')
                    ? null
                    : '请输入有效包名',
              ),
              const Text('执行到此节点时检查前台应用，再进入对应分支。分支结束后继续下一个节点；无法读取前台应用时停止工作流。'),
            ],
            if (node.type == OperationNodeType.recording) ...[
              if (program == null)
                const Text('尚无录制内容。打开录制窗口，在设备预览上操作，再将片段保存到此节点。')
              else ...[
                Text(
                  '${program.width} × ${program.height} · ${program.steps.length} 个步骤',
                ),
                const SizedBox(height: 8),
                for (final step in program.steps.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      step.source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (program.steps.length > 6) const Text('… 可在片段编辑窗口查看全部步骤'),
              ],
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: widget.locked ? null : widget.onRecord,
                icon: const Icon(Icons.fiber_manual_record_outlined),
                label: Text(program == null ? '录制操作片段' : '编辑 / 继续录制'),
              ),
              const SizedBox(height: 8),
              const Text('录制片段保存自己的屏幕尺寸，修改工作流坐标基准不会缩放片段。'),
            ],
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: widget.locked ? null : widget.onRun,
              icon: const Icon(Icons.play_arrow),
              label: const Text('试运行此节点'),
            ),
            const SizedBox(height: 12),
            Text(
              '参数有效时自动应用；运行时固定目标设备和当前工作流。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
