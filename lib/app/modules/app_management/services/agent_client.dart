import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import 'agent_protocol.dart';

class AgentBundle {
  final Uint8List apk;
  final String digest, version;
  AgentBundle(this.apk, this.digest, this.version) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        sha256.convert(apk).toString() != digest) {
      throw const AgentException('INTEGRITY', '内置 Agent 摘要无效');
    }
  }
  static Future<AgentBundle> load() async {
    final meta =
        jsonDecode(
              await rootBundle.loadString('assets/generated/mlink-agent.json'),
            )
            as Map<String, dynamic>;
    if (meta['protocol'] != AgentProtocol.version) {
      throw const AgentException('VERSION', '内置 Agent 协议不兼容');
    }
    final data = await rootBundle.load('assets/generated/mlink-agent.apk');
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    if (bytes.length != meta['size']) {
      throw const AgentException('INTEGRITY', '内置 Agent 长度不匹配');
    }
    return AgentBundle(
      bytes,
      meta['sha256'] as String,
      meta['version'] as String,
    );
  }
}

/// Windows 工具进程和 Android 原生 ADB 都通过 DeviceSession 使用相同字节协议。
class AgentClient {
  static const remote = '/data/local/tmp/mlink-agent.apk';
  static final _deployments = <String, Future<void>>{};
  final DeviceSession session;
  final Future<AgentBundle> Function() _load;
  Future<AgentBundle>? _bundle;
  AgentClient(this.session, {Future<AgentBundle> Function()? loadBundle})
    : _load = loadBundle ?? AgentBundle.load;

  String _id() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<String?> _remoteHash(String path, ToolCancellation token) async {
    try {
      final result = await session.run([
        'adb',
        'shell',
        'sha256sum',
        path,
      ], cancellation: token);
      final hash = result.stdout.toString().trim().split(RegExp(r'\s+')).first;
      return RegExp(r'^[a-f0-9]{64}$').hasMatch(hash) ? hash : null;
    } on ProcessException {
      token.check();
      return null;
    }
  }

  Future<void> _deploy(AgentBundle bundle, ToolCancellation token) async {
    if (await _remoteHash(remote, token) == bundle.digest) return;
    final temp = await Directory.systemTemp.createTemp('mlink-agent-');
    final staging = '$remote.${_id()}.partial';
    try {
      final file = File('${temp.path}/mlink-agent.apk');
      await file.writeAsBytes(bundle.apk, flush: true);
      await session.run([
        'adb',
        'push',
        file.path,
        staging,
      ], cancellation: token);
      if (await _remoteHash(staging, token) != bundle.digest) {
        throw const AgentException('INTEGRITY', '设备侧 Agent 上传校验失败');
      }
      await session.run([
        'adb',
        'shell',
        'chmod',
        '644',
        staging,
      ], cancellation: token);
      await session.run([
        'adb',
        'shell',
        'mv',
        '-f',
        staging,
        remote,
      ], cancellation: token);
    } finally {
      try {
        await session.run([
          'adb',
          'shell',
          'rm',
          '-f',
          staging,
        ], timeout: const Duration(seconds: 5));
      } catch (_) {
        /* 连接丢失时不能掩盖原始错误；不删除旧的可用 Agent。 */
      }
      await temp.delete(recursive: true);
    }
  }

  Future<void> _ensure(AgentBundle bundle, ToolCancellation token) async {
    final key = session.serial;
    if (key == null || key.isEmpty) throw StateError('请先选择设备');
    // 同一设备的多个页面不能同时替换部署文件。
    while (_deployments.containsKey(key)) {
      try {
        await _deployments[key];
      } catch (_) {
        token.check();
      }
      token.check();
    }
    final pending = _deploy(bundle, token);
    _deployments[key] = pending;
    try {
      await pending;
    } finally {
      if (identical(_deployments[key], pending)) _deployments.remove(key);
    }
  }

  Future<void> request(
    String operation,
    Map<String, dynamic> arguments,
    ToolCancellation token,
    void Function(String, Map<String, dynamic>) onFrame, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    token.check();
    if (!['info', 'list', 'icons'].contains(operation) ||
        timeout.inMilliseconds < 1000 ||
        timeout.inMilliseconds > 120000) {
      throw ArgumentError('无效的 Agent 请求');
    }
    final bundle = await (_bundle ??= _load());
    await _ensure(bundle, token);
    token.check();
    final id = _id();
    final request = {
      ...arguments,
      'protocol': AgentProtocol.version,
      'id': id,
      'op': operation,
      'sha256': bundle.digest,
      'timeoutMs': timeout.inMilliseconds,
    };
    // 仅传递 base64url 字母表；不把包名/语言/其他用户输入插入远端命令。
    final encoded = base64Url
        .encode(utf8.encode(jsonEncode(request)))
        .replaceAll('=', '');
    if (encoded.length > 24000) throw ArgumentError('Agent 请求过大');
    final process = await session.start([
      'adb',
      'shell',
      '-T',
      'env',
      'CLASSPATH=$remote',
      'app_process',
      '/',
      'top.wgen.mlink.agent.Main',
      encoded,
    ], cancellation: token);
    final protocol = AgentProtocol(id, bundle.digest, bundle.version, onFrame);
    final completed = Completer<void>();
    var stderrBytes = 0;
    var failed = false;
    void fail(Object error, [StackTrace? stack]) {
      if (!completed.isCompleted) {
        failed = true;
        completed.completeError(error, stack);
      }
    }

    void cancel() => fail(ToolCancelled());
    final outDone = Completer<void>();
    final errDone = Completer<void>();
    final out = process.stdout.listen(
      (bytes) {
        if (completed.isCompleted) return;
        try {
          protocol.add(bytes);
        } catch (e, stack) {
          fail(e, stack);
        }
      },
      onError: fail,
      onDone: outDone.complete,
    );
    final err = process.stderr.listen(
      (bytes) {
        stderrBytes += bytes.length;
        if (stderrBytes > 65536) {
          fail(const AgentException('STDERR_LIMIT', 'Agent 诊断输出过多'));
        }
      },
      onError: fail,
      onDone: errDone.complete,
    );
    final timer = Timer(
      timeout + const Duration(seconds: 2),
      () => fail(TimeoutException('Agent 请求超时', timeout)),
    );
    token.add(cancel);
    unawaited(() async {
      try {
        final exit = await process.exitCode;
        await Future.wait([outDone.future, errDone.future]);
        if (completed.isCompleted) return;
        token.check();
        protocol.finish();
        if (exit != 0) throw const AgentException('EXIT', 'Agent 异常退出');
        completed.complete();
      } catch (e, stack) {
        fail(e, stack);
      }
    }());
    try {
      await completed.future;
    } finally {
      timer.cancel();
      token.remove(cancel);
      if (failed) {
        try {
          process.stdin.writeln('cancel:$id');
          await process.stdin.flush().timeout(
            const Duration(milliseconds: 300),
          );
        } catch (_) {
          /* 已断开的流由关闭和设备侧 deadline 兜底。 */
        }
      }
      try {
        await process.stdin.close().timeout(const Duration(milliseconds: 300));
      } catch (_) {
        /* 进程可能已经退出。 */
      }
      process.kill();
      await out.cancel();
      await err.cancel();
      if (!outDone.isCompleted) outDone.complete();
      if (!errDone.isCompleted) errDone.complete();
    }
  }
}
