import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';

/// Android 直接通过 ADB 协议工作，维持与桌面命令入口一致的流和取消语义。
class AndroidToolProcess implements Process {
  static const channel = MethodChannel('mlink/adb');
  static const _events = EventChannel('mlink/adb_events');
  static final _processes = <int, AndroidToolProcess>{};
  static StreamSubscription<dynamic>? _subscription;
  final int _id;
  final _out = StreamController<List<int>>();
  final _err = StreamController<List<int>>();
  final _exit = Completer<int>();
  AndroidToolProcess._(this._id);

  static Future<Process> start(
    String executable,
    List<String> arguments,
  ) async {
    _subscription ??= _events.receiveBroadcastStream().listen(
      (event) {
        final data = Map<Object?, Object?>.from(event as Map);
        final process = _processes[data['id']];
        if (process == null) return;
        switch (data['kind']) {
          case 'stdout':
            process._out.add((data['data'] as List).cast<int>());
          case 'stderr':
            process._err.add((data['data'] as List).cast<int>());
          case 'exit':
            process._finish(data['code'] as int);
        }
      },
      onError: (Object error, StackTrace stack) {
        for (final process in _processes.values.toList()) {
          process._err.add(utf8.encode('Android ADB 通道已断开'));
          process._finish(1);
        }
      },
      onDone: () {
        for (final process in _processes.values.toList()) {
          process._finish(1);
        }
        _subscription = null;
      },
    );
    final id = await channel.invokeMethod<int>('start', {
      'executable': executable,
      'arguments': arguments,
    });
    if (id == null) throw StateError('Android ADB 未返回任务编号');
    final process = AndroidToolProcess._(id);
    _processes[id] = process;
    try {
      await channel.invokeMethod<void>('resume', {'id': id});
    } catch (_) {
      process.kill();
      process._finish(1);
      rethrow;
    }
    return process;
  }

  void _finish(int code) {
    if (_exit.isCompleted) return;
    _processes.remove(_id);
    unawaited(_out.close());
    unawaited(_err.close());
    _exit.complete(code);
  }

  @override
  int get pid => _id;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<List<int>> get stdout => _out.stream;
  @override
  Stream<List<int>> get stderr => _err.stream;
  @override
  IOSink get stdin => throw UnsupportedError('请使用独立参数执行 ADB 操作');
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (_exit.isCompleted) return false;
    unawaited(
      channel.invokeMethod<void>('cancel', {'id': _id}).catchError((Object _) {
        _finish(1);
      }),
    );
    return true;
  }
}
