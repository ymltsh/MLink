import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../tools/services/tool_process.dart';
import '../../tools/services/tool_cancellation.dart';
import '../../../../utils/app_output.dart';
import '../models/flash_command.dart';

const _keep = Object();

class FlashingState {
  final List<FlashDevice> devices;
  final Map<FlashTool, String> targets;
  final FlashTool tool;
  final String output, error, label, draft;
  final bool refreshing, running, interactive;
  final int? exitCode;
  final double? progress;
  final List<String> history;
  const FlashingState({
    this.devices = const [],
    this.targets = const {},
    this.tool = FlashTool.adb,
    this.output = '',
    this.error = '',
    this.label = '',
    this.draft = 'adb shell getprop',
    this.refreshing = false,
    this.running = false,
    this.interactive = false,
    this.exitCode,
    this.progress,
    this.history = const [],
  });
  FlashingState copyWith({
    List<FlashDevice>? devices,
    Map<FlashTool, String>? targets,
    FlashTool? tool,
    String? output,
    String? error,
    String? label,
    String? draft,
    bool? refreshing,
    bool? running,
    bool? interactive,
    Object? exitCode = _keep,
    Object? progress = _keep,
    List<String>? history,
  }) => FlashingState(
    devices: devices ?? this.devices,
    targets: targets ?? this.targets,
    tool: tool ?? this.tool,
    output: output ?? this.output,
    error: error ?? this.error,
    label: label ?? this.label,
    draft: draft ?? this.draft,
    refreshing: refreshing ?? this.refreshing,
    running: running ?? this.running,
    interactive: interactive ?? this.interactive,
    exitCode: identical(exitCode, _keep) ? this.exitCode : exitCode as int?,
    progress: identical(progress, _keep) ? this.progress : progress as double?,
    history: history ?? this.history,
  );
}

/// 刷写任务由工作台持有，切换页面不改变目标、不重启或取消任务。
class FlashingCubit extends Cubit<FlashingState> {
  ToolCancellation? _scan, _task;
  Process? _process;
  Completer<void>? _done;
  Timer? _outputTimer;
  String _output = '';
  double? _progress;
  bool _closing = false;
  List<String> _redact = const [];
  FlashingCubit() : super(const FlashingState());
  bool get _alive => !_closing && !isClosed;
  void setDraft(String value) {
    if (_alive) emit(state.copyWith(draft: value));
  }

  void setTool(FlashTool value) {
    if (_alive && !state.running) emit(state.copyWith(tool: value, error: ''));
  }

  void select(String? serial) {
    if (!_alive || state.running) return;
    final targets = Map<FlashTool, String>.of(state.targets);
    if (serial == null)
      targets.remove(state.tool);
    else {
      if (!state.devices.any(
        (device) =>
            device.tool == state.tool &&
            device.serial == serial &&
            device.available,
      ))
        return;
      targets[state.tool] = serial;
    }
    emit(state.copyWith(targets: Map.unmodifiable(targets), error: ''));
  }

  Future<void> refresh() async {
    if (!_alive || state.running || state.refreshing) return;
    _scan?.cancel();
    final token = _scan = ToolCancellation();
    emit(state.copyWith(refreshing: true, error: ''));
    final errors = <String>[];
    final groups = await Future.wait(
      FlashTool.values.map((tool) async {
        try {
          final result = await runToolExecutable(
            tool.name,
            tool == FlashTool.adb ? ['devices', '-l'] : ['devices'],
            stdoutEncoding: utf8,
            stderrEncoding: utf8,
            cancellation: token,
          );
          return FlashDevice.parse(tool, result.stdout.toString());
        } catch (error, stack) {
          if (!token.isCancelled)
            errors.add(
              reportAppError(
                error,
                stackTrace: stack,
                task: '刷机设备',
                summary: '读取 ${tool.label} 设备失败',
              ),
            );
          return <FlashDevice>[];
        }
      }),
    );
    if (!_alive || token.isCancelled) return;
    final devices = groups.expand((group) => group).toList();
    final targets = Map<FlashTool, String>.of(state.targets)
      ..removeWhere(
        (tool, serial) => !devices.any(
          (device) =>
              device.tool == tool &&
              device.serial == serial &&
              device.available,
        ),
      );
    emit(
      state.copyWith(
        devices: List.unmodifiable(devices),
        targets: Map.unmodifiable(targets),
        refreshing: false,
        error: errors.join('\n'),
      ),
    );
  }

  FlashCommand prepare(
    String text, {
    String? label,
    String? notice,
    FlashFile? file,
  }) => FlashCommand.prepare(
    text,
    state.targets,
    label: label,
    notice: notice,
    file: file,
  );
  void _append(String text) {
    var clean = text
        .replaceAll(RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]'), '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    for (final secret in _redact) {
      if (secret.isNotEmpty) clean = clean.replaceAll(secret, '******');
    }
    _output += clean;
    if (_output.length > 262144)
      _output = '…较早的输出已截断…\n${_output.substring(_output.length - 240000)}';
    final matches = RegExp(r'(\d{1,3})%').allMatches(clean);
    if (matches.isNotEmpty) {
      final value = int.parse(matches.last[1]!);
      if (value <= 100) _progress = value / 100;
    }
    _outputTimer ??= Timer(const Duration(milliseconds: 60), () {
      _outputTimer = null;
      if (_alive) emit(state.copyWith(output: _output, progress: _progress));
    });
  }

  void clearOutput() {
    if (!_alive) return;
    _output = '';
    emit(state.copyWith(output: ''));
  }

  Future<void> run(FlashCommand command) async {
    if (!_alive || state.running || state.refreshing) return;
    final token = _task = ToolCancellation();
    _redact = command.sensitive ? [command.arguments.last] : const [];
    _done = Completer<void>();
    _progress = null;
    final history = command.sensitive
        ? state.history
        : [
            command.original,
            ...state.history.where((text) => text != command.original),
          ].take(50).toList();
    emit(
      state.copyWith(
        running: true,
        interactive: command.interactive,
        label: command.label,
        error: '',
        exitCode: null,
        progress: null,
        tool: command.tool,
        history: List.unmodifiable(history),
      ),
    );
    _append('\n> ${command.preview}\n');
    appendAppOutput('开始：${command.label}（${command.tool.label}）', task: '刷机');
    var exit = 1;
    var error = '';
    try {
      await command.file?.check();
      token.check();
      _process = await startToolWithin(
        command.tool.name,
        command.arguments,
        cancellation: token,
      );
      if (command.interactive) _process!.stdin.encoding = utf8;
      if (token.isCancelled) _process!.kill();
      Future<void> read(Stream<List<int>> stream) async {
        try {
          await for (final text in stream.transform(
            const Utf8Decoder(allowMalformed: true),
          )) {
            _append(text);
          }
        } catch (_) {
          _process?.kill();
          rethrow;
        }
      }

      final results = await Future.wait<Object?>([
        _process!.exitCode,
        read(_process!.stdout),
        read(_process!.stderr),
      ], eagerError: true);
      exit = results.first as int;
      if (token.isCancelled) {
        exit = 130;
        _append('\n任务已停止；设备端操作是否结束请查看设备屏幕。\n');
      } else {
        _append(
          '\n[退出码 $exit]${command.sideload ? ' Recovery 安装结果以设备屏幕为准。' : ''}\n',
        );
        if (exit != 0) error = '命令未完成，退出码 $exit，请查看控制台输出';
      }
    } catch (exception, stack) {
      _process?.kill();
      if (token.isCancelled || exception is ToolCancelled) {
        exit = 130;
        _append('\n任务已取消。\n');
      } else {
        error = reportAppError(
          exception,
          stackTrace: stack,
          task: '刷机',
          summary: '命令执行失败',
          redact: _redact,
        );
        _append('\n$error\n$exception\n');
      }
    } finally {
      _process = null;
      _task = null;
      _outputTimer?.cancel();
      _outputTimer = null;
      if (_alive)
        emit(
          state.copyWith(
            running: false,
            interactive: false,
            output: _output,
            error: error,
            exitCode: exit,
            progress: null,
          ),
        );
      appendAppOutput('${command.label}：退出码 $exit', task: '刷机');
      _done?.complete();
    }
  }

  Future<bool> sendInput(String text) async {
    if (!state.running || !state.interactive || _process == null) return false;
    try {
      _process!.stdin.writeln(text);
      await _process!.stdin.flush();
      return true;
    } catch (error) {
      _append('\n发送输入失败：$error\n');
      return false;
    }
  }

  void stop() {
    _task?.cancel();
    _process?.kill();
  }

  Future<void> waitForIdle() => _done?.future ?? Future<void>.value();

  @override
  Future<void> close() async {
    _closing = true;
    _scan?.cancel();
    stop();
    if (_done != null && !_done!.isCompleted) await _done!.future;
    _outputTimer?.cancel();
    return super.close();
  }
}
