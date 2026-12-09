import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'operation_action_bar.dart';

import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../operation_program.dart';
import '../operation_key_presets.dart';
import '../services/operation_runner.dart';
import '../services/operation_error.dart';
import 'operation_error_notice.dart';

class OperationRecordingDialog extends StatefulWidget {
  final DeviceSession session;
  final String source;
  const OperationRecordingDialog({
    super.key,
    required this.session,
    required this.source,
  });
  @override
  State<OperationRecordingDialog> createState() =>
      _OperationRecordingDialogState();
}

class _OperationRecordingDialogState extends State<OperationRecordingDialog> {
  late final OperationRunner _runner;
  final _life = ToolCancellation();
  final _clock = Stopwatch()..start();
  ToolCancellation? _job;
  Timer? _timer;
  OperationFrame? _frame;
  List<OperationStep> _steps = [];
  int _width = 0, _height = 0, _lastEnd = 0, _revision = 0;
  bool _recording = false,
      _busy = false,
      _playing = false,
      _capturing = false,
      _fresh = false;
  bool _closing = false;
  String _status = '正在获取设备画面';
  OperationErrorInfo? _failure;
  String? _lastCaptureError;
  int? _pointer;
  Offset? _start;
  int _pressed = 0, _gestureWidth = 0, _gestureHeight = 0;
  bool get _idle => !_busy && !_playing && !_recording;
  bool get _canOperate => !_busy && !_playing && _frame != null && _fresh;
  bool get _canSendKey => !_busy && !_playing;
  String get _source =>
      'screen $_width $_height\n${_steps.map((s) => s.source).join('\n')}\n';
  bool get _dirty => _steps.isNotEmpty
      ? _source.trim() != widget.source.trim()
      : widget.source.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _runner = OperationRunner(widget.session);
    if (widget.source.isNotEmpty) {
      final program = OperationProgram.parse(widget.source);
      _width = program.width;
      _height = program.height;
      _steps = List.of(program.steps);
    }
    unawaited(_refresh());
    _schedule();
  }

  void _schedule() {
    _timer = Timer(const Duration(milliseconds: 1200), () async {
      if (!_busy && _pointer == null) await _refresh(quiet: true);
      if (mounted) _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life.cancel();
    _job?.cancel();
    _clock.stop();
    super.dispose();
  }

  void _message(String message) {
    if (mounted)
      setState(() {
        _status = message;
        _failure = null;
      });
  }

  void _showFailure(
    Object error,
    StackTrace stackTrace,
    String fallback, {
    bool capture = false,
  }) {
    if (!mounted) return;
    final info = OperationErrorInfo.describe(error, fallback: fallback);
    if (!capture || _lastCaptureError != info.summary) {
      reportOperationError(
        error,
        stackTrace,
        fallback: fallback,
        task: '自动化录制',
        serial: widget.session.serial,
      );
    }
    if (capture) _lastCaptureError = info.summary;
    setState(() {
      _recording = false;
      _failure = info;
      _status = info.summary;
    });
  }

  Future<void> _refresh({bool quiet = false}) async {
    if (_capturing || !mounted) return;
    final revision = _revision;
    setState(() => _capturing = true);
    try {
      final frame = await _runner.capture(_life);
      if (!mounted || revision != _revision) return;
      setState(() {
        _frame = frame;
        _fresh = true;
        if (_lastCaptureError != null &&
            _failure?.summary == _lastCaptureError) {
          _failure = null;
          _status = '画面连接已恢复';
        }
        _lastCaptureError = null;
        if (_recording && (frame.width != _width || frame.height != _height)) {
          _recording = false;
          _status = '屏幕尺寸发生变化，已停止录制并保留片段';
        } else if (!quiet && _failure == null) {
          _status = '画面 ${frame.width} × ${frame.height}';
        }
      });
    } catch (e, stack) {
      if (mounted && revision == _revision) {
        _fresh = false;
        _showFailure(e, stack, '获取设备画面失败', capture: true);
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _startRecording() {
    if (!_canOperate || _recording) return;
    final frame = _frame!;
    if (_steps.isNotEmpty &&
        (frame.width != _width || frame.height != _height)) {
      _message('当前画面与已有片段尺寸不符，请恢复屏幕方向，或清空后重新录制');
      return;
    }
    setState(() {
      _width = frame.width;
      _height = frame.height;
      _lastEnd = _clock.elapsedMilliseconds;
      _recording = true;
      _failure = null;
      _status = '正在追加录制 · 仅记录本窗口中的操作';
    });
  }

  Future<void> _manual(OperationStep step, {int? startedAt}) async {
    final isKey = step.args.isNotEmpty && step.args.first == 'keyevent';
    if (isKey ? !_canSendKey : !_canOperate) return;
    final token = ToolCancellation();
    _job = token;
    final recording = _recording;
    final delay = math.max(
      0,
      (startedAt ?? _clock.elapsedMilliseconds) - _lastEnd,
    );
    final next = [
      ..._steps,
      if (recording && delay > 0) OperationStep.wait(delay),
      step,
    ];
    if (recording) {
      try {
        OperationProgram.parse(
          'screen $_width $_height\n${next.map((s) => s.source).join('\n')}',
        );
      } catch (e) {
        setState(() => _recording = false);
        _message('已停止录制：$e');
        return;
      }
    }
    _revision++;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await _runner.executeStep(step, token);
      if (!mounted) return;
      setState(() {
        if (recording) _steps = next;
        _lastEnd = _clock.elapsedMilliseconds;
        _status = recording ? '已录制 ${_steps.length} 个操作 / 等待步骤' : '操作完成（未录制）';
      });
    } on ToolCancelled {
      if (mounted) {
        _recording = false;
        _message('操作已取消，录制已停止');
      }
    } catch (e, stack) {
      _showFailure(e, stack, '操作未完成');
    } finally {
      if (mounted) {
        _revision++;
        setState(() {
          _busy = false;
          _job = null;
        });
        await _refresh(quiet: true);
      }
    }
  }

  Future<void> _play() async {
    if (!_idle || _steps.isEmpty) return;
    final token = ToolCancellation();
    _job = token;
    setState(() {
      _playing = true;
      _failure = null;
    });
    try {
      await _runner.playProgram(
        OperationProgram.parse(_source),
        token,
        onFrame: (frame) {
          if (mounted)
            setState(() {
              _frame = frame;
              _fresh = true;
            });
        },
        onStep: (i, total) => _message('片段试运行 $i/$total'),
      );
      _message('片段试运行完成');
    } on ToolCancelled {
      _message('已停止后续操作');
    } catch (e, stack) {
      _showFailure(e, stack, '片段试运行失败');
    } finally {
      if (mounted) {
        setState(() {
          _playing = false;
          _job = null;
        });
        await _refresh(quiet: true);
      }
    }
  }

  Future<String?> _input(
    String title,
    String value,
    String label,
    String? Function(String?) validator,
  ) async {
    final controller = TextEditingController(text: value);
    final form = GlobalKey<FormState>();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Form(
            key: form,
            child: SizedBox(
              width: 360,
              child: TextFormField(
                controller: controller,
                autofocus: true,
                validator: validator,
                decoration: InputDecoration(
                  labelText: label,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate())
                  Navigator.pop(context, controller.text);
              },
              child: const Text('确定'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _text() async {
    final value = await _input(
      '输入并录制文本',
      '',
      '英文、数字和常用 ASCII 字符',
      (v) =>
          v == null ||
              v.trim().isEmpty ||
              v.length > 200 ||
              !RegExp(r'^[A-Za-z0-9 ._@,-]+$').hasMatch(v)
          ? '请输入支持的文本（最多200字符）'
          : null,
    );
    if (value != null && mounted)
      await _manual(
        OperationStep(['text', value.trim().replaceAll(' ', '%s')]),
      );
  }

  Future<void> _editStep(int index) async {
    if (!_idle) return;
    final step = _steps[index];
    final controllers = step.args.isEmpty
        ? [TextEditingController(text: '${step.waitMs}')]
        : step.args
              .skip(1)
              .map((v) => TextEditingController(text: v.replaceAll('%s', ' ')))
              .toList();
    final labels = step.args.isEmpty
        ? ['等待时间（毫秒）']
        : switch (step.args.first) {
            'tap' => ['X', 'Y'],
            'swipe' => ['起点 X', '起点 Y', '终点 X', '终点 Y', '持续时间（毫秒）'],
            'keyevent' => ['Android 键码'],
            _ => ['输入内容'],
          };
    String? error;
    try {
      final updated = await showDialog<OperationStep>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('编辑片段步骤'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < controllers.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                          controller: controllers[i],
                          decoration: InputDecoration(
                            labelText: labels[i],
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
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
              FilledButton(
                onPressed: () {
                  try {
                    final op = step.args.isEmpty
                        ? 'wait'
                        : step.args.first == 'keyevent'
                        ? 'key'
                        : step.args.first;
                    final parsed = OperationProgram.parse(
                      'screen $_width $_height\n$op ${controllers.map((c) => c.text).join(' ')}',
                    );
                    if (parsed.steps.length != 1)
                      throw const FormatException('一次只能编辑一个步骤');
                    final next = List<OperationStep>.of(_steps)
                      ..[index] = parsed.steps.single;
                    OperationProgram.parse(
                      'screen $_width $_height\n${next.map((s) => s.source).join('\n')}',
                    );
                    Navigator.pop(context, parsed.steps.single);
                  } catch (e) {
                    setDialogState(() => error = '$e');
                  }
                },
                child: const Text('应用'),
              ),
            ],
          ),
        ),
      );
      if (updated != null && mounted) setState(() => _steps[index] = updated);
    } finally {
      for (final controller in controllers) {
        controller.dispose();
      }
    }
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空片段？'),
        content: const Text('清空当前窗口中的全部步骤。保存到节点后才会替换原片段。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (yes == true && mounted)
      setState(() {
        _steps = [];
        _status = '片段已清空，可以重新录制';
      });
  }

  Future<void> _close() async {
    if (_closing) return;
    if (!_idle) {
      _message('请先停止录制或试运行，再关闭窗口');
      return;
    }
    _closing = true;
    try {
      if (_dirty) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('放弃片段修改？'),
            content: const Text('尚未保存到节点的修改将丢失。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('继续编辑'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('放弃修改'),
              ),
            ],
          ),
        );
        if (discard != true || !mounted) return;
      }
      if (mounted) Navigator.pop(context);
    } finally {
      _closing = false;
    }
  }

  Offset _map(Offset position, Size size, OperationFrame frame) => Offset(
    (position.dx / size.width * frame.width)
        .floor()
        .clamp(0, frame.width - 1)
        .toDouble(),
    (position.dy / size.height * frame.height)
        .floor()
        .clamp(0, frame.height - 1)
        .toDouble(),
  );

  Widget _preview() {
    final frame = _frame;
    return Column(
      children: [
        Expanded(
          child: frame == null
              ? const Center(child: Text('等待有效设备画面'))
              : Center(
                  child: AspectRatio(
                    aspectRatio: frame.width / frame.height,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final size = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        return Listener(
                          onPointerDown: (event) {
                            if (!_canOperate ||
                                _pointer != null ||
                                event.buttons != 1)
                              return;
                            _pointer = event.pointer;
                            _start = _map(event.localPosition, size, frame);
                            _pressed = _clock.elapsedMilliseconds;
                            _gestureWidth = frame.width;
                            _gestureHeight = frame.height;
                          },
                          onPointerCancel: (event) {
                            if (_pointer == event.pointer) {
                              _pointer = null;
                              _start = null;
                            }
                          },
                          onPointerUp: (event) {
                            if (_pointer != event.pointer) return;
                            final from = _start;
                            _pointer = null;
                            _start = null;
                            if (from == null ||
                                !_canOperate ||
                                _gestureWidth != _frame!.width ||
                                _gestureHeight != _frame!.height)
                              return;
                            final to = _map(event.localPosition, size, frame);
                            final duration =
                                (_clock.elapsedMilliseconds - _pressed).clamp(
                                  1,
                                  5000,
                                );
                            final tap =
                                (from - to).distance < 8 && duration < 500;
                            unawaited(
                              _manual(
                                OperationStep(
                                  tap
                                      ? [
                                          'tap',
                                          '${from.dx.toInt()}',
                                          '${from.dy.toInt()}',
                                        ]
                                      : [
                                          'swipe',
                                          '${from.dx.toInt()}',
                                          '${from.dy.toInt()}',
                                          '${to.dx.toInt()}',
                                          '${to.dy.toInt()}',
                                          '$duration',
                                        ],
                                ),
                                startedAt: _pressed,
                              ),
                            );
                          },
                          child: GestureDetector(
                            // 预览内拖动操作目标设备，避免同时滚动外层窗口或切换标签。
                            onPanUpdate: (_) {},
                            child: Image.memory(
                              frame.bytes,
                              fit: BoxFit.fill,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.low,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
        ),
        OperationActionBar(
          spacing: 6,
          children: [
            for (final entry in const {'返回': 4, '主页': 3, '最近任务': 187}.entries)
              OutlinedButton(
                onPressed: _canSendKey
                    ? () =>
                          _manual(OperationStep(['keyevent', '${entry.value}']))
                    : null,
                child: Text(entry.key),
              ),
            PopupMenuButton<int>(
              enabled: _canSendKey,
              tooltip: '电源、唤醒和音量等设备按键',
              onSelected: (code) =>
                  unawaited(_manual(OperationStep(['keyevent', '$code']))),
              itemBuilder: (_) => [
                for (final group in operationKeyPresets.entries) ...[
                  PopupMenuItem<int>(enabled: false, child: Text(group.key)),
                  for (final entry in group.value.entries)
                    PopupMenuItem(value: entry.value, child: Text(entry.key)),
                ],
              ],
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.power_settings_new, size: 18),
                    SizedBox(width: 6),
                    Text('更多设备按键'),
                    Icon(Icons.arrow_drop_down, size: 18),
                  ],
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _canOperate ? _text : null,
              child: const Text('输入文本'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _stepList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          '片段步骤 · ${_steps.length}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      Expanded(
        child: _steps.isEmpty
            ? const Center(child: Text('开始录制后，操作和等待会出现在这里'))
            : ListView.builder(
                itemCount: _steps.length,
                itemBuilder: (context, index) => ListTile(
                  dense: true,
                  leading: Text('${index + 1}'),
                  title: Text(
                    _steps[index].source,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Consolas',
                      fontSize: 12,
                    ),
                  ),
                  onTap: _idle ? () => _editStep(index) : null,
                  trailing: IconButton(
                    tooltip: '删除步骤',
                    onPressed: _idle
                        ? () => setState(() => _steps.removeAt(index))
                        : null,
                    icon: const Icon(Icons.delete_outline, size: 18),
                  ),
                ),
              ),
      ),
      if (_steps.isNotEmpty)
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text('点击步骤编辑参数；试运行会实际操作设备。'),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_close());
    },
    child: Dialog(
      insetPadding: EdgeInsets.all(
        MediaQuery.sizeOf(context).width < 600 ? 8 : 24,
      ),
      child: SizedBox(
        width: 1120,
        height: math.min(760, MediaQuery.sizeOf(context).height - 48),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: OperationViewport(
            minHeight: 540,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '录制片段 · ${widget.session.serial}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text('预览为定时 ADB 截图。仅记录本窗口内的操作；外部投屏和手机上的操作不会被录入。'),
                const SizedBox(height: 12),
                OperationActionBar(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.icon(
                      onPressed: _canOperate && !_recording
                          ? _startRecording
                          : null,
                      icon: const Icon(Icons.fiber_manual_record, size: 16),
                      label: Text(_steps.isEmpty ? '开始录制' : '追加录制'),
                    ),
                    OutlinedButton(
                      onPressed: _recording && !_busy
                          ? () => setState(() {
                              _recording = false;
                              _status = '录制已停止';
                            })
                          : null,
                      child: const Text('停止录制'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _idle && _steps.isNotEmpty ? _play : null,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('试运行片段'),
                    ),
                    OutlinedButton(
                      onPressed: _busy || _playing
                          ? () => _job?.cancel()
                          : null,
                      child: const Text('停止操作'),
                    ),
                    IconButton(
                      tooltip: '刷新画面',
                      onPressed: !_capturing ? () => _refresh() : null,
                      icon: const Icon(Icons.refresh),
                    ),
                    IconButton(
                      tooltip: '清空并重录',
                      onPressed: _idle && _steps.isNotEmpty ? _clear : null,
                      icon: const Icon(Icons.delete_sweep_outlined),
                    ),
                  ],
                ),
                if (_failure != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: OperationErrorNotice(error: _failure!),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      _status,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= 720
                        ? Row(
                            children: [
                              Expanded(child: _preview()),
                              const VerticalDivider(width: 24),
                              SizedBox(width: 340, child: _stepList()),
                            ],
                          )
                        : DefaultTabController(
                            length: 2,
                            child: Column(
                              children: [
                                const TabBar(
                                  tabs: [
                                    Tab(text: '设备预览'),
                                    Tab(text: '片段步骤'),
                                  ],
                                ),
                                Expanded(
                                  child: TabBarView(
                                    children: [_preview(), _stepList()],
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: _idle ? _close : null,
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _idle && _steps.isNotEmpty
                          ? () {
                              try {
                                OperationProgram.parse(_source);
                                Navigator.pop(context, _source);
                              } catch (e) {
                                _message('$e');
                              }
                            }
                          : null,
                      child: const Text('保存到节点'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
