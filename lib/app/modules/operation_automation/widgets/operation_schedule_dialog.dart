import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/operation_scheduler_cubit.dart';
import '../operation_schedule.dart';
import '../operation_workflow.dart';
import '../services/operation_error.dart';
import 'operation_error_notice.dart';

class OperationScheduleDialog extends StatelessWidget {
  final OperationSchedulerCubit controller;
  final OperationWorkflow? currentWorkflow;
  final String? serial;
  const OperationScheduleDialog({
    super.key,
    required this.controller,
    required this.currentWorkflow,
    this.serial,
  });

  Future<void> _edit(
    BuildContext context, {
    OperationSchedule? task,
    OperationWorkflow? workflow,
  }) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ScheduleEditor(
      controller: controller,
      initial: task,
      workflow: workflow,
      serial: serial,
    ),
  );

  Future<void> _remove(BuildContext context, OperationSchedule task) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除定时任务？'),
        content: Text('将删除“${task.name}”及其工作流快照。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes == true) await controller.remove(task.id);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('工作流定时任务'),
    content: SizedBox(
      width: 800,
      height: math.min(600, MediaQuery.sizeOf(context).height * .7),
      child: BlocBuilder<OperationSchedulerCubit, OperationSchedulerState>(
        bloc: controller,
        builder: (context, state) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '使用本机时间，需保持妙联打开、电脑唤醒和设备连接。任务固定使用创建时的工作流快照及目标设备；错过时间不补跑，忙时跳过。',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: state.ready && currentWorkflow != null
                      ? () => _edit(context, workflow: currentWorkflow)
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('当前工作流定时执行'),
                ),
                OutlinedButton.icon(
                  onPressed: state.ready ? () => _edit(context) : null,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('从工作流文件创建'),
                ),
                if (!state.ready && state.error != null)
                  TextButton(
                    onPressed: controller.initialize,
                    child: const Text('重新读取'),
                  ),
              ],
            ),
            if (state.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OperationErrorNotice(error: state.error!),
              ),
            const SizedBox(height: 10),
            Expanded(
              child: !state.ready && state.error == null
                  ? const Center(child: CircularProgressIndicator())
                  : state.tasks.isEmpty
                  ? const Center(child: Text('暂无定时任务，可使用当前工作流或选择已保存的工作流文件创建。'))
                  : ListView.builder(
                      itemCount: state.tasks.length,
                      itemBuilder: (context, index) {
                        final task = state.tasks[index];
                        final active = state.activeId == task.id;
                        final ended =
                            task.repeat == OperationScheduleRepeat.once &&
                            task.outcome != OperationScheduleOutcome.none;
                        final next = task.enabled
                            ? '下次：${operationScheduleTime(task.nextRun)}'
                            : ended
                            ? '单次计划已结束'
                            : '已暂停';
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      active
                                          ? Icons.play_circle_outline
                                          : Icons.schedule,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        task.name,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleSmall,
                                      ),
                                    ),
                                    Switch(
                                      value: task.enabled,
                                      onChanged: active
                                          ? null
                                          : (v) =>
                                                controller.enable(task.id, v),
                                    ),
                                    PopupMenuButton<String>(
                                      enabled: !active,
                                      onSelected: (value) {
                                        if (value == 'edit') {
                                          _edit(context, task: task);
                                        } else {
                                          _remove(context, task);
                                        }
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text('编辑任务'),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text('删除任务'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                Text(
                                  '工作流：${task.workflow.name} · ${task.workflow.nodeCount} 个节点\n设备：${task.serial}\n${task.repeat.label} · $next',
                                ),
                                if (task.lastMessage.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      '${task.lastRun == null ? '' : '${operationScheduleTime(task.lastRun!)} · '}${task.lastMessage}',
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color:
                                            task.outcome ==
                                                OperationScheduleOutcome.failed
                                            ? Theme.of(
                                                context,
                                              ).colorScheme.error
                                            : null,
                                      ),
                                    ),
                                  ),
                                if (active)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: controller.stop,
                                      icon: const Icon(Icons.stop),
                                      label: const Text('停止当前执行'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}

class _ScheduleEditor extends StatefulWidget {
  final OperationSchedulerCubit controller;
  final OperationSchedule? initial;
  final OperationWorkflow? workflow;
  final String? serial;
  const _ScheduleEditor({
    required this.controller,
    this.initial,
    this.workflow,
    this.serial,
  });
  @override
  State<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<_ScheduleEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _serial;
  OperationWorkflow? _workflow;
  late DateTime _date;
  late TimeOfDay _time;
  OperationScheduleRepeat _repeat = OperationScheduleRepeat.once;
  final _days = <int>{};
  bool _saving = false, _enabled = true;
  OperationErrorInfo? _error;

  @override
  void initState() {
    super.initState();
    final task = widget.initial;
    _workflow = task?.workflow ?? widget.workflow;
    _name = TextEditingController(text: task?.name ?? _workflow?.name ?? '');
    _serial = TextEditingController(text: task?.serial ?? widget.serial ?? '');
    final next =
        task?.nextRun ?? DateTime.now().add(const Duration(minutes: 5));
    _date = next;
    _time = TimeOfDay.fromDateTime(next);
    _repeat = task?.repeat ?? OperationScheduleRepeat.once;
    _days.addAll(
      task?.weekdays.isNotEmpty == true ? task!.weekdays : [next.weekday],
    );
    _enabled = task?.enabled ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _serial.dispose();
    super.dispose();
  }

  Future<void> _chooseWorkflow() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mlink', 'json'],
      );
      if (result == null || !mounted || result.files.single.path == null)
        return;
      final file = File(result.files.single.path!);
      if (await file.length() > 2000000) throw const FormatException('工作流文件过大');
      final workflow = OperationWorkflow.decode(await file.readAsString());
      workflow.validate();
      if (mounted)
        setState(() {
          if (_name.text.isEmpty || _name.text == _workflow?.name)
            _name.text = workflow.name;
          _workflow = workflow;
          _error = null;
        });
    } catch (e, stack) {
      if (mounted)
        setState(
          () => _error = reportOperationError(
            e,
            stack,
            fallback: '选择工作流失败',
            task: '自动化定时',
          ),
        );
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    try {
      final workflow = _workflow;
      if (workflow == null) throw const FormatException('请先选择工作流');
      workflow.validate();
      final now = DateTime.now();
      var next = DateTime(
        _repeat == OperationScheduleRepeat.once ? _date.year : now.year,
        _repeat == OperationScheduleRepeat.once ? _date.month : now.month,
        _repeat == OperationScheduleRepeat.once ? _date.day : now.day,
        _time.hour,
        _time.minute,
      );
      var task = OperationSchedule(
        id: widget.initial?.id ?? newOperationNodeId(),
        name: _name.text.trim(),
        serial: _serial.text.trim(),
        workflow: OperationWorkflow.decode(workflow.encode()),
        nextRun: next,
        repeat: _repeat,
        weekdays: List.unmodifiable(_days.toList()..sort()),
        enabled: _enabled,
      );
      task.validate();
      if (_repeat != OperationScheduleRepeat.once) {
        next = task.occurrenceAfter(now)!;
        task = task.copyWith(nextRun: next);
      }
      if (_enabled && !next.isAfter(now))
        throw const FormatException('执行时间必须晚于当前时间');
      setState(() {
        _saving = true;
        _error = null;
      });
      final saved = await widget.controller.upsert(task);
      if (saved && mounted)
        Navigator.pop(context);
      else if (mounted)
        setState(() => _error = widget.controller.state.error);
    } catch (e, stack) {
      if (mounted)
        setState(
          () => _error = reportOperationError(
            e,
            stack,
            fallback: '无法保存定时任务',
            task: '自动化定时',
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? '创建定时任务' : '编辑定时任务'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '工作流：${_workflow?.name ?? '未选择'}${_workflow == null ? '' : ' · ${_workflow!.nodeCount} 个节点'}',
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _saving ? null : _chooseWorkflow,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('选择工作流文件'),
                ),
              ),
              TextFormField(
                controller: _name,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: '任务名称'),
                validator: (v) => v == null || v.trim().isEmpty || v.length > 80
                    ? '请输入任务名称（最多80字符）'
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _serial,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: '目标设备序列号或地址',
                  helperText: '到时固定使用此设备，与侧栏当前选择无关',
                ),
                validator: (v) =>
                    v == null ||
                        v.trim().isEmpty ||
                        v.length > 256 ||
                        v.contains(RegExp(r'[\r\n]'))
                    ? '请先选择设备或填写有效目标'
                    : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<OperationScheduleRepeat>(
                initialValue: _repeat,
                decoration: const InputDecoration(labelText: '执行频率'),
                items: [
                  for (final value in OperationScheduleRepeat.values)
                    DropdownMenuItem(value: value, child: Text(value.label)),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _repeat = value!),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_repeat == OperationScheduleRepeat.once)
                    OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () async {
                              final now = DateTime.now();
                              final today = DateTime(
                                now.year,
                                now.month,
                                now.day,
                              );
                              final value = await showDatePicker(
                                context: context,
                                initialDate: _date.isBefore(today)
                                    ? today
                                    : _date,
                                firstDate: today,
                                lastDate: DateTime(now.year + 5, 12, 31),
                              );
                              if (value != null && mounted)
                                setState(() => _date = value);
                            },
                      icon: const Icon(Icons.calendar_today, size: 18),
                      label: Text(
                        operationScheduleTime(_date).split(' ').first,
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _saving
                        ? null
                        : () async {
                            final value = await showTimePicker(
                              context: context,
                              initialTime: _time,
                            );
                            if (value != null && mounted)
                              setState(() => _time = value);
                          },
                    icon: const Icon(Icons.access_time),
                    label: Text(
                      '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}',
                    ),
                  ),
                ],
              ),
              if (_repeat == OperationScheduleRepeat.weekly)
                Wrap(
                  spacing: 6,
                  children: [
                    for (var day = 1; day <= 7; day++)
                      FilterChip(
                        label: Text(
                          ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][day - 1],
                        ),
                        selected: _days.contains(day),
                        onSelected: _saving
                            ? null
                            : (v) => setState(() {
                                if (v) {
                                  _days.add(day);
                                } else {
                                  _days.remove(day);
                                }
                              }),
                      ),
                  ],
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用任务'),
                value: _enabled,
                onChanged: _saving ? null : (v) => setState(() => _enabled = v),
              ),
              const Text(
                '任务保存工作流快照；后续修改编辑器或原文件不会改变此任务。保持妙联运行，到时不重叠执行，失败不自动重试。',
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OperationErrorNotice(error: _error!),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? '正在保存…' : '保存任务'),
      ),
    ],
  );
}
