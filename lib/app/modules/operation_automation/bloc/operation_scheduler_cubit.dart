import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../operation_schedule.dart';
import '../operation_workflow.dart';
import '../services/operation_error.dart';
import '../services/operation_schedule_store.dart';

class OperationSchedulerState {
  final List<OperationSchedule> tasks;
  final bool ready;
  final String? activeId;
  final OperationErrorInfo? error;
  const OperationSchedulerState({
    this.tasks = const [],
    this.ready = false,
    this.activeId,
    this.error,
  });
}

class OperationSchedulerCubit extends Cubit<OperationSchedulerState> {
  final OperationScheduleStore store;
  final bool Function() canRun;
  final Future<ScheduleRunResult> Function(OperationWorkflow, String) run;
  final void Function() stop;
  Timer? _timer;
  Future<void> _queue = Future.value();
  bool _checking = false;
  bool _foreground = true;
  DateTime? _foregroundSince;
  OperationSchedulerCubit({
    required this.canRun,
    required this.run,
    required this.stop,
    this.store = const OperationScheduleStore(),
  }) : super(const OperationSchedulerState());

  bool get hasEnabledTasks => state.tasks.any((task) => task.enabled);

  /// 手机端回到前台时，不补跑系统暂停调度期间已经到时的任务。
  void setForeground(bool foreground) {
    if (_foreground == foreground || isClosed) return;
    _foreground = foreground;
    if (foreground) _foregroundSince = DateTime.now();
    unawaited(_checkDue());
  }

  Future<bool> _transaction(Future<void> Function() action) {
    final result = Completer<bool>();
    _queue = _queue.then((_) async {
      if (isClosed) {
        result.complete(false);
        return;
      }
      try {
        await action();
        result.complete(true);
      } catch (e, stack) {
        if (!isClosed)
          emit(
            OperationSchedulerState(
              tasks: state.tasks,
              ready: state.ready,
              activeId: state.activeId,
              error: reportOperationError(
                e,
                stack,
                fallback: '定时任务操作失败',
                task: '自动化定时',
              ),
            ),
          );
        result.complete(false);
      }
    });
    return result.future;
  }

  Future<void> initialize() async {
    if (state.ready || isClosed) return;
    await _transaction(() async {
      if (state.ready) return;
      final now = DateTime.now();
      final tasks = (await store.load()).map((task) {
        if (task.outcome == OperationScheduleOutcome.running) {
          task = task.copyWith(
            outcome: OperationScheduleOutcome.interrupted,
            lastMessage: '上次执行未正常结束，未自动重试',
          );
        }
        if (task.enabled && !task.nextRun.isAfter(now)) {
          task = task
              .consume(now)
              .copyWith(
                outcome: OperationScheduleOutcome.missed,
                lastMessage: '应用关闭期间错过执行时间，未补跑',
              );
        }
        return task;
      }).toList();
      await store.save(tasks);
      if (isClosed) return;
      emit(
        OperationSchedulerState(tasks: List.unmodifiable(tasks), ready: true),
      );
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_checkDue()),
      );
    });
  }

  Future<void> _save(List<OperationSchedule> tasks, {String? activeId}) async {
    await store.save(tasks);
    if (!isClosed)
      emit(
        OperationSchedulerState(
          tasks: List.unmodifiable(tasks),
          ready: true,
          activeId: activeId ?? state.activeId,
        ),
      );
  }

  Future<bool> upsert(OperationSchedule task) => _transaction(() async {
    if (!state.ready) throw StateError('请等待定时任务读取完成');
    if (task.id == state.activeId) throw StateError('请先停止正在执行的任务');
    task.validate();
    if (task.enabled && !task.nextRun.isAfter(DateTime.now()))
      throw const FormatException('执行时间必须晚于当前时间');
    final tasks = List<OperationSchedule>.of(state.tasks);
    final index = tasks.indexWhere((value) => value.id == task.id);
    if (index == -1) {
      tasks.add(task);
    } else {
      tasks[index] = task;
    }
    await _save(tasks);
  });

  Future<bool> remove(String id) => _transaction(() async {
    if (state.activeId == id) throw StateError('请先停止正在执行的任务');
    await _save(state.tasks.where((task) => task.id != id).toList());
  });

  Future<bool> enable(String id, bool enabled) => _transaction(() async {
    final tasks = List<OperationSchedule>.of(state.tasks);
    final index = tasks.indexWhere((task) => task.id == id);
    if (index == -1) return;
    var task = tasks[index];
    if (enabled && !task.nextRun.isAfter(DateTime.now())) {
      final next = task.occurrenceAfter(DateTime.now());
      if (next == null) throw StateError('单次任务时间已过，请编辑执行时间');
      task = task.copyWith(nextRun: next);
    }
    tasks[index] = task.copyWith(enabled: enabled);
    await _save(tasks);
  });

  Future<void> _checkDue() async {
    if (_checking || !state.ready || isClosed) return;
    _checking = true;
    try {
      await _transaction(() async {
        final now = DateTime.now();
        final due =
            state.tasks
                .where((task) => task.enabled && !task.nextRun.isAfter(now))
                .toList()
              ..sort((a, b) => a.nextRun.compareTo(b.nextRun));
        if (due.isEmpty) return;
        final tasks = List<OperationSchedule>.of(state.tasks);
        OperationSchedule? start;
        for (final task in due) {
          final background =
              !_foreground ||
              (_foregroundSince != null &&
                  task.nextRun.isBefore(_foregroundSince!));
          final late =
              now.difference(task.nextRun) > const Duration(minutes: 1);
          final busy = start != null || state.activeId != null || !canRun();
          final updated = task
              .consume(now)
              .copyWith(
                outcome: late
                    ? OperationScheduleOutcome.missed
                    : background || busy
                    ? OperationScheduleOutcome.skipped
                    : OperationScheduleOutcome.running,
                lastMessage: late
                    ? '错过执行时间，未补跑'
                    : background
                    ? '应用不在前台时到达执行时间，已跳过'
                    : busy
                    ? '到时有自动化、录制或刷机任务，已跳过'
                    : '正在执行',
              );
          tasks[tasks.indexWhere((value) => value.id == task.id)] = updated;
          if (!late && !background && !busy) start = updated;
        }
        // 先记录本次触发并推进下一时间，异常退出后不会重复发送设备操作。
        await _save(tasks, activeId: start?.id);
        if (start != null && !isClosed) unawaited(_execute(start!));
      });
    } finally {
      _checking = false;
    }
  }

  Future<void> _execute(OperationSchedule task) async {
    // 保存触发记录期间可能切入系统文件选择器或退到后台，执行前再检查一次。
    final background =
        !_foreground ||
        (_foregroundSince != null && task.lastRun!.isBefore(_foregroundSince!));
    ScheduleRunResult result;
    try {
      result = background
          ? const ScheduleRunResult(false, '应用已退到后台，已跳过本次执行')
          : await run(task.workflow, task.serial);
    } catch (e, stack) {
      final error = reportOperationError(
        e,
        stack,
        fallback: '定时工作流执行失败',
        task: '自动化定时',
        serial: task.serial,
      );
      result = ScheduleRunResult(false, error.summary);
    }
    await _transaction(() async {
      final tasks = state.tasks
          .map(
            (value) => value.id == task.id
                ? value.copyWith(
                    outcome: background
                        ? OperationScheduleOutcome.skipped
                        : result.success
                        ? OperationScheduleOutcome.completed
                        : OperationScheduleOutcome.failed,
                    lastMessage: result.message,
                  )
                : value,
          )
          .toList();
      try {
        await store.save(tasks);
      } finally {
        if (!isClosed)
          emit(
            OperationSchedulerState(
              tasks: List.unmodifiable(tasks),
              ready: true,
            ),
          );
      }
    });
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    if (state.activeId != null) stop();
    return super.close();
  }
}
