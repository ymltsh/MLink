import 'package:flutter_bloc/flutter_bloc.dart';

import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../operation_workflow.dart';
import '../services/operation_runner.dart';
import '../services/operation_error.dart';
import '../operation_schedule.dart';

class OperationAutomationState {
  final OperationWorkflow workflow;
  final String? selectedId, runningSerial;
  final String? runningWorkflowName;
  final bool running, dirty, error;
  final String status;
  final OperationErrorInfo? failure;
  final Map<String, OperationNodeStatus> results;
  const OperationAutomationState({
    this.workflow = const OperationWorkflow(),
    this.selectedId,
    this.runningSerial,
    this.runningWorkflowName,
    this.running = false,
    this.dirty = false,
    this.error = false,
    this.status = '从节点库点击或拖入操作，也可点击节点之间的 ＋ 插入',
    this.failure,
    this.results = const {},
  });

  OperationAutomationState copyWith({
    OperationWorkflow? workflow,
    String? selectedId,
    bool clearSelection = false,
    String? runningSerial,
    String? runningWorkflowName,
    bool? running,
    bool? dirty,
    bool? error,
    String? status,
    OperationErrorInfo? failure,
    bool clearFailure = false,
    Map<String, OperationNodeStatus>? results,
  }) => OperationAutomationState(
    workflow: workflow ?? this.workflow,
    selectedId: clearSelection ? null : selectedId ?? this.selectedId,
    runningSerial: runningSerial ?? this.runningSerial,
    runningWorkflowName: runningWorkflowName ?? this.runningWorkflowName,
    running: running ?? this.running,
    dirty: dirty ?? this.dirty,
    error: error ?? this.error,
    status: status ?? this.status,
    failure: clearFailure || error == false ? null : failure ?? this.failure,
    results: Map.unmodifiable(results ?? this.results),
  );
}

class OperationNodeLocation {
  final String? parentId;
  final bool otherwise;
  final int index;
  const OperationNodeLocation(this.parentId, this.otherwise, this.index);
}

class OperationAutomationCubit extends Cubit<OperationAutomationState> {
  ToolCancellation? _job;
  bool _blocked = false;
  int _recordingWindows = 0;
  bool get recordingActive => _recordingWindows > 0;
  bool get canRunScheduled =>
      !isClosed && !_blocked && !state.running && _recordingWindows == 0;
  void holdRecording() {
    if (isClosed) return;
    _recordingWindows++;
    emit(state.copyWith());
  }

  void releaseRecording() {
    if (_recordingWindows == 0) return;
    _recordingWindows--;
    if (!isClosed) emit(state.copyWith());
  }

  OperationAutomationCubit() : super(const OperationAutomationState());

  void select(String id) => emit(state.copyWith(selectedId: id));
  void message(String status, {bool error = false}) {
    if (!isClosed)
      emit(state.copyWith(status: status, error: error, clearFailure: true));
  }

  void _edit(
    OperationWorkflow workflow, {
    String? selectedId,
    bool clearSelection = false,
  }) {
    if (state.running || isClosed) return;
    if (workflow.nodeCount > 500) {
      message('最多支持500个节点', error: true);
      return;
    }
    // 与文件导入使用同样的层级约束，但允许保存尚未配置完成的节点。
    try {
      OperationWorkflow.decode(workflow.encode());
    } catch (e) {
      message('$e', error: true);
      return;
    }
    emit(
      state.copyWith(
        workflow: workflow,
        selectedId: selectedId,
        clearSelection: clearSelection,
        dirty: true,
        results: {},
        status: '工作流已修改',
        error: false,
      ),
    );
  }

  List<OperationNode> _changeList(
    List<OperationNode> nodes,
    String? parentId,
    bool otherwise,
    List<OperationNode> Function(List<OperationNode>) change,
  ) {
    if (parentId == null) return List.unmodifiable(change(List.of(nodes)));
    return List.unmodifiable(
      nodes.map((node) {
        if (node.id == parentId) {
          return otherwise
              ? node.copyWith(otherwise: change(List.of(node.otherwise)))
              : node.copyWith(children: change(List.of(node.children)));
        }
        return node.copyWith(
          children: _changeList(node.children, parentId, otherwise, change),
          otherwise: _changeList(node.otherwise, parentId, otherwise, change),
        );
      }),
    );
  }

  OperationNodeLocation? locate(String id) {
    OperationNodeLocation? search(
      List<OperationNode> nodes,
      String? parent,
      bool otherwise,
    ) {
      for (var i = 0; i < nodes.length; i++) {
        final node = nodes[i];
        if (node.id == id) return OperationNodeLocation(parent, otherwise, i);
        final child =
            search(node.children, node.id, false) ??
            search(node.otherwise, node.id, true);
        if (child != null) return child;
      }
      return null;
    }

    return search(state.workflow.nodes, null, false);
  }

  void insert(
    OperationNodeType type, {
    String? parentId,
    bool otherwise = false,
    int? index,
  }) {
    final workflow = state.workflow;
    final node = OperationNode(
      id: newOperationNodeId(),
      type: type,
      x: workflow.width ~/ 2,
      y: workflow.height ~/ 2,
      endX: workflow.width ~/ 2,
      endY: workflow.height ~/ 3,
      packageName:
          {OperationNodeType.openApp, OperationNodeType.stopApp}.contains(type)
          ? ''
          : 'com.android.settings',
      durationMs: type == OperationNodeType.openApp
          ? 1000
          : type == OperationNodeType.stopApp
          ? 0
          : 500,
    );
    final nodes = _changeList(workflow.nodes, parentId, otherwise, (list) {
      list.insert((index ?? list.length).clamp(0, list.length), node);
      return list;
    });
    _edit(workflow.copyWith(nodes: nodes), selectedId: node.id);
  }

  void insertAfterSelection(OperationNodeType type) {
    final location = locate(state.selectedId ?? '');
    insert(
      type,
      parentId: location?.parentId,
      otherwise: location?.otherwise ?? false,
      index: location == null ? null : location.index + 1,
    );
  }

  void updateNode(OperationNode node) {
    final location = locate(node.id);
    if (location == null) return;
    final nodes = _changeList(
      state.workflow.nodes,
      location.parentId,
      location.otherwise,
      (list) {
        list[location.index] = node;
        return list;
      },
    );
    _edit(state.workflow.copyWith(nodes: nodes));
  }

  void remove(String id) {
    final location = locate(id);
    if (location == null) return;
    final nodes = _changeList(
      state.workflow.nodes,
      location.parentId,
      location.otherwise,
      (list) {
        list.removeAt(location.index);
        return list;
      },
    );
    final workflow = state.workflow.copyWith(nodes: nodes);
    _edit(workflow, clearSelection: workflow.find(state.selectedId) == null);
  }

  void duplicate(String id) {
    final location = locate(id), node = state.workflow.find(id);
    if (location == null || node == null) return;
    final copy = node.duplicate();
    final nodes = _changeList(
      state.workflow.nodes,
      location.parentId,
      location.otherwise,
      (list) {
        list.insert(location.index + 1, copy);
        return list;
      },
    );
    _edit(state.workflow.copyWith(nodes: nodes), selectedId: copy.id);
  }

  bool canMove(String id, String? parentId) {
    if (state.running || state.workflow.find(id) == null) return false;
    if (parentId == null) return true;
    final node = state.workflow.find(id)!;
    return OperationWorkflow(nodes: [node]).find(parentId) == null;
  }

  void move(
    String id, {
    String? parentId,
    bool otherwise = false,
    required int index,
  }) {
    if (!canMove(id, parentId)) return;
    final location = locate(id)!, node = state.workflow.find(id)!;
    if (location.parentId == parentId &&
        location.otherwise == otherwise &&
        location.index < index)
      index--;
    var nodes = _changeList(
      state.workflow.nodes,
      location.parentId,
      location.otherwise,
      (list) {
        list.removeAt(location.index);
        return list;
      },
    );
    nodes = _changeList(nodes, parentId, otherwise, (list) {
      list.insert(index.clamp(0, list.length), node);
      return list;
    });
    _edit(state.workflow.copyWith(nodes: nodes), selectedId: id);
  }

  void configure({
    required String name,
    required int width,
    required int height,
  }) =>
      _edit(state.workflow.copyWith(name: name, width: width, height: height));

  void replace(OperationWorkflow workflow) {
    if (state.running) return;
    emit(OperationAutomationState(workflow: workflow, status: '工作流已打开'));
  }

  void newWorkflow() {
    if (!state.running) emit(const OperationAutomationState());
  }

  void markSaved(OperationWorkflow snapshot) {
    if (!isClosed && identical(state.workflow, snapshot)) {
      emit(state.copyWith(dirty: false, status: '工作流已保存', error: false));
    }
  }

  void setBlocked(bool blocked) {
    _blocked = blocked;
    if (blocked && state.running) stop();
  }

  void stop() {
    _job?.cancel();
    if (state.running) message('正在停止后续节点；已发送的设备操作无法撤回');
  }

  Future<void> waitForIdle() async {
    if (state.running) await stream.firstWhere((state) => !state.running);
  }

  Future<void> run(DeviceSession session, {String? onlyNodeId}) async {
    final node = state.workflow.find(onlyNodeId);
    final snapshot = onlyNodeId == null
        ? state.workflow
        : state.workflow.copyWith(nodes: node == null ? [] : [node]);
    await _runSnapshot(session, snapshot, onlyNode: onlyNodeId != null);
  }

  Future<ScheduleRunResult> runScheduled(
    DeviceSession session,
    OperationWorkflow snapshot,
  ) async {
    if (!canRunScheduled)
      return const ScheduleRunResult(false, '当前有自动化、录制或刷机任务，未执行');
    return _runSnapshot(session, snapshot, scheduled: true);
  }

  Future<ScheduleRunResult> _runSnapshot(
    DeviceSession session,
    OperationWorkflow snapshot, {
    bool onlyNode = false,
    bool scheduled = false,
  }) async {
    if (state.running || _blocked || isClosed)
      return const ScheduleRunResult(false, '当前无法运行工作流');
    try {
      if (session.serial == null) throw StateError('请先选择设备');
      snapshot.validate();
    } catch (e) {
      message('$e', error: true);
      return ScheduleRunResult(false, '$e');
    }
    final token = ToolCancellation();
    _job = token;
    emit(
      state.copyWith(
        running: true,
        runningSerial: session.serial,
        runningWorkflowName: snapshot.name,
        results: {},
        status: '准备运行：${session.serial}',
        error: false,
      ),
    );
    try {
      await OperationRunner(session).run(
        snapshot,
        token,
        onNode: (id, status, detail) {
          if (!isClosed)
            emit(
              state.copyWith(
                results: scheduled ? {} : {...state.results, id: status},
                status: detail,
              ),
            );
        },
      );
      final detail = onlyNode ? '节点试运行完成' : '工作流运行完成';
      message(detail);
      return ScheduleRunResult(true, detail);
    } on ToolCancelled {
      message('已停止后续节点；已发送的设备操作无法撤回');
      return const ScheduleRunResult(false, '已停止后续节点；已发送的设备操作无法撤回');
    } catch (e, stack) {
      if (!isClosed) {
        final info = reportOperationError(
          e,
          stack,
          fallback: '工作流执行失败',
          task: '自动化工作流',
          serial: session.serial,
        );
        emit(state.copyWith(status: info.summary, error: true, failure: info));
        return ScheduleRunResult(false, info.summary);
      }
      return const ScheduleRunResult(false, '工作台已关闭');
    } finally {
      _job = null;
      if (!isClosed) emit(state.copyWith(running: false));
    }
  }

  @override
  Future<void> close() {
    _job?.cancel();
    return super.close();
  }
}
