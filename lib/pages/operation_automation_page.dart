import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../app/modules/operation_automation/bloc/operation_automation_cubit.dart';
import '../app/modules/operation_automation/bloc/operation_scheduler_cubit.dart';
import '../app/modules/operation_automation/widgets/operation_schedule_dialog.dart';
import '../app/modules/operation_automation/operation_workflow.dart';
import '../app/modules/operation_automation/services/operation_runner.dart';
import '../app/modules/operation_automation/services/operation_workflow_export.dart';
import '../app/modules/operation_automation/services/operation_workflow_files.dart';
import '../app/modules/operation_automation/widgets/operation_node_inspector.dart';
import '../app/modules/operation_automation/widgets/operation_recording_dialog.dart';
import '../app/modules/operation_automation/widgets/operation_error_notice.dart';
import '../app/modules/operation_automation/widgets/operation_app_picker.dart';
import '../app/modules/operation_automation/widgets/operation_action_bar.dart';
import '../app/modules/tools/services/device_session.dart';

class _WorkflowDrag {
  final String? nodeId;
  final OperationNodeType? type;
  const _WorkflowDrag.node(this.nodeId) : type = null;
  const _WorkflowDrag.library(this.type) : nodeId = null;
}

class OperationAutomationPage extends StatefulWidget {
  final OperationAutomationCubit controller;
  final OperationSchedulerCubit scheduler;
  final DeviceSession session;
  final bool blocked;
  const OperationAutomationPage({
    super.key,
    required this.controller,
    required this.scheduler,
    required this.session,
    this.blocked = false,
  });
  @override
  State<OperationAutomationPage> createState() =>
      _OperationAutomationPageState();
}

class _OperationAutomationPageState extends State<OperationAutomationPage> {
  final _collapsed = <String>{};
  bool _valid = true;
  OperationAutomationCubit get _controller => widget.controller;
  bool get _editable => !_controller.state.running;
  bool get _canRun =>
      _editable && _valid && !widget.blocked && widget.session.serial != null;

  void _select(String id) {
    if (!_valid) {
      _controller.message('请先修正当前节点的参数，或删除此节点', error: true);
      return;
    }
    _controller.select(id);
  }

  Future<bool> _confirmReplace() async {
    if (!_controller.state.dirty && _valid) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('放弃当前工作流的修改？'),
            content: const Text('当前工作流尚有未保存的修改。请先保存，或放弃修改后继续。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('放弃并继续'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _new() async {
    if (!await _confirmReplace() || !mounted || !_editable) return;
    setState(() {
      _valid = true;
      _collapsed.clear();
    });
    _controller.newWorkflow();
  }

  Future<void> _open() async {
    try {
      final workflow = await OperationWorkflowFiles.open();
      if (workflow == null || !mounted || !_editable) return;
      if (!mounted ||
          !_editable ||
          !await _confirmReplace() ||
          !mounted ||
          !_editable)
        return;
      setState(() {
        _valid = true;
        _collapsed.clear();
      });
      _controller.replace(workflow);
    } catch (e) {
      if (mounted) _controller.message('打开失败：$e', error: true);
    }
  }

  Future<void> _save() async {
    if (!_valid) return;
    final snapshot = _controller.state.workflow;
    try {
      final saved = await OperationWorkflowFiles.saveText(
        title: '保存工作流',
        fileName: 'workflow.mlink',
        extension: 'mlink',
        content: snapshot.encode(),
      );
      if (saved && mounted) _controller.markSaved(snapshot);
    } catch (e) {
      if (mounted) _controller.message('保存失败：$e', error: true);
    }
  }

  Future<void> _export(String extension) async {
    if (!_valid) return;
    try {
      final workflow = _controller.state.workflow;
      final content = extension == 'bat'
          ? OperationWorkflowExport.batch(workflow)
          : OperationWorkflowExport.shell(workflow);
      final saved = await OperationWorkflowFiles.saveText(
        title: '导出独立脚本',
        fileName: 'workflow.$extension',
        extension: extension,
        content: content,
      );
      if (!saved || !mounted) return;
      if (mounted)
        _controller.message('脚本已导出；运行前请确认设备方向与尺寸。工作流结构请另存为 .mlink 文件');
    } catch (e) {
      if (mounted) _controller.message('导出失败：$e', error: true);
    }
  }

  Future<void> _configure() async {
    final workflow = _controller.state.workflow;
    final name = TextEditingController(text: workflow.name);
    final width = TextEditingController(text: '${workflow.width}');
    final height = TextEditingController(text: '${workflow.height}');
    final form = GlobalKey<FormState>();
    try {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('工作流设置'),
          content: SizedBox(
            width: 400,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: name,
                    decoration: const InputDecoration(labelText: '工作流名称'),
                    validator: (v) =>
                        v == null || v.trim().isEmpty || v.length > 80
                        ? '请输入名称（最多80字符）'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  for (final entry in {
                    '坐标基准宽度': width,
                    '坐标基准高度': height,
                  }.entries)
                    TextFormField(
                      controller: entry.value,
                      decoration: InputDecoration(labelText: entry.key),
                      validator: (v) {
                        final n = int.tryParse(v ?? '');
                        return n == null || n < 1 || n > 16384
                            ? '请输入1至16384的整数'
                            : null;
                      },
                    ),
                  const SizedBox(height: 12),
                  const Text('点击和滑动节点使用此坐标基准，运行时校验设备尺寸。录制片段保留自己的尺寸，不会自动缩放。'),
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
              onPressed: () {
                if (form.currentState!.validate()) Navigator.pop(context, true);
              },
              child: const Text('应用'),
            ),
          ],
        ),
      );
      if (yes == true && mounted && _editable) {
        _controller.configure(
          name: name.text.trim(),
          width: int.parse(width.text),
          height: int.parse(height.text),
        );
      }
    } finally {
      name.dispose();
      width.dispose();
      height.dispose();
    }
  }

  Future<void> _record(OperationNode node) async {
    if (!_canRun) return;
    String? source;
    _controller.holdRecording();
    try {
      source = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => OperationRecordingDialog(
          session: widget.session,
          source: node.recordingSource,
        ),
      );
    } finally {
      _controller.releaseRecording();
    }
    if (source != null && mounted && _editable) {
      final current = _controller.state.workflow.find(node.id);
      if (current != null)
        _controller.updateNode(current.copyWith(recordingSource: source));
    }
  }

  Future<void> _remove(OperationNode node) async {
    if (node.isGroup &&
        (node.children.isNotEmpty || node.otherwise.isNotEmpty)) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除节点及其内容？'),
          content: Text('“${node.label}”中的所有子节点也会删除。'),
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
      if (yes != true || !mounted || !_editable) return;
    }
    if (OperationWorkflow(nodes: [node]).find(_controller.state.selectedId) !=
        null) {
      setState(() => _valid = true);
    }
    _controller.remove(node.id);
  }

  PopupMenuButton<OperationNodeType> _addMenu({
    String? parentId,
    bool otherwise = false,
    int? index,
    Widget? child,
  }) => PopupMenuButton<OperationNodeType>(
    enabled: _editable && _valid,
    tooltip: '在此插入节点',
    onSelected: (type) => _controller.insert(
      type,
      parentId: parentId,
      otherwise: otherwise,
      index: index,
    ),
    itemBuilder: (_) => [
      for (final type in OperationNodeType.values)
        PopupMenuItem(
          value: type,
          child: Row(
            children: [
              Icon(operationNodeIcon(type), size: 18),
              const SizedBox(width: 10),
              Text(type.label),
            ],
          ),
        ),
    ],
    child:
        child ??
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Icon(Icons.add_circle_outline, size: 22),
        ),
  );

  bool _acceptDrop(_WorkflowDrag data, String? parentId) =>
      _editable &&
      _valid &&
      (data.type != null ||
          data.nodeId != null && _controller.canMove(data.nodeId!, parentId));

  void _drop(_WorkflowDrag data, String? parentId, bool otherwise, int index) {
    if (!_acceptDrop(data, parentId)) return;
    if (data.type != null) {
      _controller.insert(
        data.type!,
        parentId: parentId,
        otherwise: otherwise,
        index: index,
      );
    } else {
      _controller.move(
        data.nodeId!,
        parentId: parentId,
        otherwise: otherwise,
        index: index,
      );
    }
  }

  Widget _slot(String? parentId, bool otherwise, int index) =>
      DragTarget<_WorkflowDrag>(
        onWillAcceptWithDetails: (details) =>
            _acceptDrop(details.data, parentId),
        onAcceptWithDetails: (details) =>
            _drop(details.data, parentId, otherwise, index),
        builder: (context, candidates, _) => Container(
          height: 58,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: candidates.isEmpty
                ? null
                : Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            children: [
              Expanded(
                child: VerticalDivider(
                  width: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              _addMenu(parentId: parentId, otherwise: otherwise, index: index),
              Expanded(
                child: VerticalDivider(
                  width: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ],
          ),
        ),
      );

  Color _nodeColor(OperationNode node, OperationAutomationState state) =>
      switch (state.results[node.id]) {
        OperationNodeStatus.running => Theme.of(context).colorScheme.primary,
        OperationNodeStatus.completed => Colors.green,
        OperationNodeStatus.failed => Theme.of(context).colorScheme.error,
        OperationNodeStatus.cancelled => Colors.orange,
        _ =>
          state.selectedId == node.id
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.outlineVariant,
      };

  Widget _draggable({
    required _WorkflowDrag data,
    required Widget feedback,
    required Widget child,
    Widget? childWhenDragging,
    bool enabled = true,
  }) {
    if (Theme.of(context).platform == TargetPlatform.android) {
      return LongPressDraggable<_WorkflowDrag>(
        data: data,
        maxSimultaneousDrags: enabled ? 1 : 0,
        feedback: feedback,
        childWhenDragging: childWhenDragging,
        child: child,
      );
    }
    return Draggable<_WorkflowDrag>(
      data: data,
      maxSimultaneousDrags: enabled ? 1 : 0,
      feedback: feedback,
      childWhenDragging: childWhenDragging,
      child: child,
    );
  }

  Widget _node(OperationNode node, OperationAutomationState state) {
    final colors = Theme.of(context).colorScheme;
    final status = state.results[node.id];
    final color = _nodeColor(node, state);
    final collapsed = _collapsed.contains(node.id);
    Widget handle = const Padding(
      padding: EdgeInsets.all(8),
      child: Icon(Icons.drag_indicator, size: 20),
    );
    if (_editable && _valid)
      handle = _draggable(
        data: _WorkflowDrag.node(node.id),
        feedback: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(operationNodeIcon(node.type)),
                const SizedBox(width: 8),
                Text(node.label),
              ],
            ),
          ),
        ),
        childWhenDragging: const Icon(Icons.drag_indicator, color: Colors.grey),
        child: handle,
      );
    return Container(
      decoration: BoxDecoration(
        color: state.selectedId == node.id
            ? colors.primaryContainer.withValues(alpha: .25)
            : colors.surfaceContainerLowest,
        border: Border.all(
          color: color,
          width:
              state.selectedId == node.id ||
                  status == OperationNodeStatus.running
              ? 2
              : 1,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => _select(node.id),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Row(
                children: [
                  Tooltip(message: '拖动到节点间的 ＋ 调整位置', child: handle),
                  Icon(
                    operationNodeIcon(node.type),
                    color: node.enabled ? color : colors.outline,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          node.label,
                          style: Theme.of(context).textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          node.enabled ? node.summary : '已停用 · ${node.summary}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (status == OperationNodeStatus.running)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  if (status == OperationNodeStatus.completed)
                    const Icon(
                      Icons.check_circle_outline,
                      color: Colors.green,
                      size: 20,
                    ),
                  if (status == OperationNodeStatus.failed)
                    Icon(Icons.error_outline, color: colors.error, size: 20),
                  if (status == OperationNodeStatus.skipped)
                    const Tooltip(
                      message: '已跳过',
                      child: Icon(Icons.skip_next, size: 20),
                    ),
                  if (status == OperationNodeStatus.cancelled)
                    const Icon(
                      Icons.stop_circle_outlined,
                      color: Colors.orange,
                      size: 20,
                    ),
                  if (node.isGroup)
                    IconButton(
                      tooltip: collapsed ? '展开子节点' : '折叠子节点',
                      onPressed: () => setState(() {
                        if (!_collapsed.remove(node.id))
                          _collapsed.add(node.id);
                      }),
                      icon: Icon(
                        collapsed ? Icons.expand_more : Icons.expand_less,
                      ),
                    ),
                  PopupMenuButton<String>(
                    enabled: _editable,
                    tooltip: '节点操作',
                    onSelected: (action) {
                      switch (action) {
                        case 'copy':
                          if (_valid) _controller.duplicate(node.id);
                        case 'toggle':
                          _controller.updateNode(
                            node.copyWith(enabled: !node.enabled),
                          );
                        case 'delete':
                          unawaited(_remove(node));
                        case 'up':
                        case 'down':
                          if (!_valid) return;
                          final location = _controller.locate(node.id)!;
                          _controller.move(
                            node.id,
                            parentId: location.parentId,
                            otherwise: location.otherwise,
                            index: action == 'up'
                                ? math.max(0, location.index - 1)
                                : location.index + 2,
                          );
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'up', child: Text('上移')),
                      const PopupMenuItem(value: 'down', child: Text('下移')),
                      const PopupMenuItem(value: 'copy', child: Text('复制节点')),
                      PopupMenuItem(
                        value: 'toggle',
                        child: Text(node.enabled ? '停用' : '启用'),
                      ),
                      const PopupMenuItem(value: 'delete', child: Text('删除节点')),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (node.isGroup && !collapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
              child: node.type == OperationNodeType.loop
                  ? _branch('循环体', node.children, node.id, false, state)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _branch(
                            '满足 · 是',
                            node.children,
                            node.id,
                            false,
                            state,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _branch(
                            '不满足 · 否',
                            node.otherwise,
                            node.id,
                            true,
                            state,
                          ),
                        ),
                      ],
                    ),
            ),
          if (node.type == OperationNodeType.condition && !collapsed)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.merge, size: 16),
                  SizedBox(width: 6),
                  Text('分支结束后汇合'),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _branch(
    String label,
    List<OperationNode> nodes,
    String parentId,
    bool otherwise,
    OperationAutomationState state,
  ) => Container(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
    ),
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelLarge,
        ),
        _sequence(nodes, state, parentId: parentId, otherwise: otherwise),
      ],
    ),
  );

  Widget _sequence(
    List<OperationNode> nodes,
    OperationAutomationState state, {
    String? parentId,
    bool otherwise = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _slot(parentId, otherwise, 0),
      for (var i = 0; i < nodes.length; i++) ...[
        _node(nodes[i], state),
        _slot(parentId, otherwise, i + 1),
      ],
      if (nodes.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            parentId == null ? '点击 ＋ 插入节点，或从节点库拖入' : '点击 ＋ 插入，或拖入节点',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ],
  );

  double _flowWidth(List<OperationNode> nodes) {
    double width = 350;
    for (final node in nodes) {
      if (_collapsed.contains(node.id)) continue;
      if (node.type == OperationNodeType.loop)
        width = math.max(width, _flowWidth(node.children) + 60);
      if (node.type == OperationNodeType.condition)
        width = math.max(
          width,
          2 * math.max(_flowWidth(node.children), _flowWidth(node.otherwise)) +
              100,
        );
    }
    return width;
  }

  Widget _terminal(String label, IconData icon) => Center(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Icon(icon, size: 18), const SizedBox(width: 8), Text(label)],
      ),
    ),
  );

  Widget _emptyCanvas() => DragTarget<_WorkflowDrag>(
    onWillAcceptWithDetails: (details) => _acceptDrop(details.data, null),
    onAcceptWithDetails: (details) => _drop(details.data, null, false, 0),
    builder: (context, candidates, _) => Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: candidates.isEmpty
                    ? Theme.of(context).colorScheme.outlineVariant
                    : Theme.of(context).colorScheme.primary,
                width: candidates.isEmpty ? 1 : 2,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.account_tree_outlined,
                  size: 40,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  candidates.isEmpty ? '创建第一个工作流' : '松开以插入节点',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                const Text(
                  '从节点库点击或拖入操作，\n也可以先录制一个可重复使用的片段。',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _editable && _valid
                          ? () =>
                                _controller.insert(OperationNodeType.recording)
                          : null,
                      icon: const Icon(Icons.fiber_manual_record_outlined),
                      label: const Text('添加录制片段'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _editable && _valid
                          ? () => _controller.insert(OperationNodeType.tap)
                          : null,
                      icon: const Icon(Icons.touch_app_outlined),
                      label: const Text('添加点击'),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                const Text('插入节点 → 配置参数 → 连接设备运行', textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _canvas(OperationAutomationState state) => Column(
    children: [
      Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.account_tree_outlined, size: 18),
            const SizedBox(width: 8),
            Text('流程画布', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                '拖入节点或点击连线上的 ＋',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: ClipRect(
          child: CustomPaint(
            painter: _WorkflowGridPainter(
              Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: .5),
            ),
            child: state.workflow.nodes.isEmpty
                ? _emptyCanvas()
                : LayoutBuilder(
                    builder: (context, constraints) => SingleChildScrollView(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: math.max(
                            constraints.maxWidth,
                            _flowWidth(state.workflow.nodes) + 48,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _terminal('开始', Icons.play_arrow),
                                _sequence(state.workflow.nodes, state),
                                _terminal('结束', Icons.flag_outlined),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    ],
  );

  Widget _libraryNode(OperationNodeType type, {bool compact = false}) {
    final enabled = _editable && _valid;
    final colors = Theme.of(context).colorScheme;
    final child = compact
        ? ActionChip(
            avatar: Icon(operationNodeIcon(type), size: 18),
            label: Text(type.label),
            onPressed: enabled
                ? () => _controller.insertAfterSelection(type)
                : null,
          )
        : Card(
            color: colors.surfaceContainer,
            margin: const EdgeInsets.only(bottom: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 4,
              ),
              dense: true,
              minLeadingWidth: 24,
              leading: Icon(
                operationNodeIcon(type),
                size: 22,
                color: colors.primary,
              ),
              title: Text(type.label),
              subtitle: Text(
                type.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              enabled: enabled,
              onTap: () => _controller.insertAfterSelection(type),
            ),
          );
    return _draggable(
      data: _WorkflowDrag.library(type),
      enabled: enabled,
      feedback: Material(
        elevation: 8,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(operationNodeIcon(type)),
              const SizedBox(width: 8),
              Text(type.label),
            ],
          ),
        ),
      ),
      child: Theme.of(context).platform == TargetPlatform.android
          ? child
          : Tooltip(message: '点击添加到选中节点之后，或拖动到画布中的 ＋', child: child),
    );
  }

  Widget _palette() => Container(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Text('节点库', style: Theme.of(context).textTheme.titleMedium),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 0, 4, 16),
          child: Text('点击添加，或拖到画布中', style: TextStyle(fontSize: 12)),
        ),
        for (final type in OperationNodeType.values) _libraryNode(type),
      ],
    ),
  );

  Widget _compactPalette() => Container(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          Theme.of(context).platform == TargetPlatform.android
              ? '节点库 · 点击添加，长按拖入画布'
              : '节点库 · 点击添加或拖入画布',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 6),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final type in OperationNodeType.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _libraryNode(type, compact: true),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _inspector(OperationAutomationState state) {
    final node = state.workflow.find(state.selectedId);
    if (node == null)
      return const Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune, size: 32),
              SizedBox(height: 12),
              Text(
                '选择一个节点',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 8),
              Text(
                '从节点库添加后，在这里设置操作参数。\n选择“录制片段”即可录制、编辑和重放一组操作。',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    return OperationNodeInspector(
      key: ValueKey(
        '${node.id}-${state.workflow.width}-${state.workflow.height}',
      ),
      node: node,
      workflow: state.workflow,
      locked: state.running,
      onChanged: _controller.updateNode,
      onValidityChanged: (valid) {
        if (_valid != valid) setState(() => _valid = valid);
      },
      onRecord: _canRun ? () => _record(node) : null,
      onPickApp: _editable && !widget.blocked && widget.session.serial != null
          ? () => showDialog<String>(
              context: context,
              builder: (_) => OperationAppPicker(session: widget.session),
            )
          : null,
      onRun: _canRun
          ? () =>
                unawaited(_controller.run(widget.session, onlyNodeId: node.id))
          : null,
    );
  }

  Widget _inspectorPanel(OperationAutomationState state) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        height: 48,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Text('节点属性', style: Theme.of(context).textTheme.titleSmall),
      ),
      Expanded(child: _inspector(state)),
    ],
  );

  String _runHint(OperationAutomationState state) {
    if (state.running) return '工作流正在运行';
    if (!_valid) return '请先修正节点参数';
    if (widget.blocked) return '刷机任务期间不能执行自动化';
    if (widget.session.serial == null)
      return '尚未选择执行设备。请在设备选择器中选择已连接并授权的设备；窄屏可先打开导航菜单。';
    if (!state.workflow.nodes.any((node) => node.enabled)) return '请先添加并启用节点';
    return '从开始节点执行整个工作流';
  }

  Widget _runButton(OperationAutomationState state) {
    final enabled = _canRun && state.workflow.nodes.any((node) => node.enabled);
    return Tooltip(
      message: _runHint(state),
      waitDuration: const Duration(milliseconds: 300),
      showDuration: const Duration(seconds: 6),
      child: MouseRegion(
        opaque: true,
        hitTestBehavior: HitTestBehavior.opaque,
        cursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.forbidden,
        // 禁用的按钮仍有命中区域，Tooltip 能接收到鼠标进入事件。
        child: AbsorbPointer(
          absorbing: !enabled,
          child: FilledButton.icon(
            onPressed: enabled
                ? () => unawaited(_controller.run(widget.session))
                : null,
            icon: const Icon(Icons.play_arrow),
            label: const Text('运行工作流'),
          ),
        ),
      ),
    );
  }

  Widget _scheduleButton(OperationAutomationState state) =>
      BlocBuilder<OperationSchedulerCubit, OperationSchedulerState>(
        bloc: widget.scheduler,
        builder: (context, schedules) => OutlinedButton.icon(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => OperationScheduleDialog(
              controller: widget.scheduler,
              currentWorkflow: _valid ? state.workflow : null,
              serial: widget.session.serial,
            ),
          ),
          icon: const Icon(Icons.schedule),
          label: Text(
            '定时任务（${schedules.tasks.where((task) => task.enabled).length}）',
          ),
        ),
      );

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<OperationAutomationCubit, OperationAutomationState>(
    bloc: _controller,
    builder: (context, state) => OperationViewport(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: OperationActionBar(
              spacing: 8,
              runSpacing: 8,
              children: [
                Text(
                  '${state.workflow.name}${state.dirty ? ' *' : ''}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                TextButton.icon(
                  onPressed: _editable && _valid ? _configure : null,
                  icon: const Icon(Icons.tune, size: 18),
                  label: Text(
                    '${state.workflow.width} × ${state.workflow.height}',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _editable ? _new : null,
                  icon: const Icon(Icons.add),
                  label: const Text('新建'),
                ),
                OutlinedButton.icon(
                  onPressed: _editable ? _open : null,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('打开'),
                ),
                OutlinedButton.icon(
                  onPressed: _valid ? _save : null,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('保存'),
                ),
                PopupMenuButton<String>(
                  enabled:
                      _valid &&
                      state.workflow.nodes.any((node) => node.enabled),
                  tooltip: '导出独立脚本',
                  onSelected: _export,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'bat', child: Text('Windows BAT 批处理')),
                    PopupMenuItem(
                      value: 'sh',
                      child: Text('Linux / macOS Shell'),
                    ),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.file_upload_outlined),
                        SizedBox(width: 6),
                        Text('导出'),
                      ],
                    ),
                  ),
                ),
                _scheduleButton(state),
                _runButton(state),
                OutlinedButton.icon(
                  onPressed: state.running ? _controller.stop : null,
                  icon: const Icon(Icons.stop),
                  label: const Text('停止'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: Text(
              '${state.workflow.nodeCount} 个节点 · ${state.running ? '运行目标：${state.runningSerial}' : '执行设备：${widget.session.serial ?? '未选择（请从导航栏选择设备）'}'}'
              '${widget.blocked ? ' · 刷机任务期间暂停执行，仍可编辑' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 900)
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: constraints.maxWidth >= 1180 ? 210 : 184,
                        child: _palette(),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(child: _canvas(state)),
                      const VerticalDivider(width: 1),
                      SizedBox(
                        width: constraints.maxWidth >= 1180 ? 300 : 270,
                        child: _inspectorPanel(state),
                      ),
                    ],
                  );
                return DefaultTabController(
                  length: 2,
                  child: Column(
                    children: [
                      _compactPalette(),
                      Row(
                        children: [
                          const Expanded(
                            child: TabBar(
                              tabs: [
                                Tab(text: '流程画布'),
                                Tab(text: '节点属性'),
                              ],
                            ),
                          ),
                          _addMenu(
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(Icons.add_circle_outline),
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [_canvas(state), _inspectorPanel(state)],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (state.error && state.failure != null)
            OperationErrorNotice(error: state.failure!)
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              color: state.error
                  ? Theme.of(context).colorScheme.errorContainer
                  : Theme.of(context).colorScheme.surfaceContainer,
              child: Row(
                children: [
                  if (state.running)
                    const Padding(
                      padding: EdgeInsets.only(right: 10),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  Expanded(
                    child: Text(
                      _valid ? state.status : '节点参数尚未填写完整，请修正后继续',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

class _WorkflowGridPainter extends CustomPainter {
  final Color color;
  const _WorkflowGridPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (double x = 12; x < size.width; x += 24) {
      for (double y = 12; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), .8, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WorkflowGridPainter oldDelegate) =>
      oldDelegate.color != color;
}
