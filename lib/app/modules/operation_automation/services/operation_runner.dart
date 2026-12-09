import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';

import '../../tools/services/device_session.dart';
import '../../tools/services/tool_cancellation.dart';
import '../../tools/services/tool_process.dart';
import '../../app_management/services/app_catalog_service.dart';
import '../../app_management/services/app_state_service.dart';
import '../operation_program.dart';
import '../operation_workflow.dart';
import '../operation_adb_command.dart';
import '../../../../utils/app_output.dart';

enum OperationNodeStatus { running, completed, skipped, failed, cancelled }

class OperationFrame {
  final Uint8List bytes;
  final int width, height;
  const OperationFrame(this.bytes, this.width, this.height);
}

/// 所有命令都通过设备会话及 tool_process 执行，运行期间保持目标和节点快照。
class OperationRunner {
  final DeviceSession session;
  const OperationRunner(this.session);

  Future<void> _customAdb(OperationNode node, ToolCancellation token) async {
    final command = session.bind([
      'adb',
      ...OperationAdbCommand.parse(node.adbCommand).arguments,
    ]);
    final result = await runToolExecutable(
      command.first,
      command.sublist(1),
      cancellation: token,
      timeout: Duration(seconds: node.timeoutSeconds),
      stdoutEncoding: null,
      stderrEncoding: null,
      checkExitCode: false,
    );
    String output(dynamic value) {
      final bytes = value as List<int>;
      try {
        return utf8.decode(bytes);
      } on FormatException {
        return '二进制输出（${bytes.length} 字节），请使用文件下载或截图功能保存';
      }
    }

    final stdout = output(result.stdout), stderr = output(result.stderr);
    appendAppOutput(
      '${node.label} · 退出码 ${result.exitCode}\n标准输出：\n$stdout\n标准错误：\n$stderr',
      task: '自动化 ADB',
    );
    if (result.exitCode != 0) {
      throw ProcessException(
        'adb',
        const [],
        '命令失败（退出码 ${result.exitCode}）\n标准输出：$stdout\n标准错误：$stderr',
        result.exitCode,
      );
    }
    token.check();
  }

  Future<OperationFrame> capture(ToolCancellation token) async {
    final command = session.bind(['adb', 'exec-out', 'screencap', '-p']);
    final result = await runToolExecutable(
      command.first,
      command.sublist(1),
      stdoutEncoding: null,
      cancellation: token,
      timeout: const Duration(seconds: 10),
    );
    token.check();
    final bytes = Uint8List.fromList(result.stdout as List<int>);
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 24 ||
        !List.generate(8, (i) => bytes[i] == signature[i]).every((v) => v)) {
      throw const FormatException('设备没有返回有效 PNG');
    }
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16), height = data.getUint32(20);
    if (width < 1 ||
        height < 1 ||
        width > 16384 ||
        height > 16384 ||
        width * height > 40000000) {
      throw const FormatException('截图尺寸不受支持');
    }
    return OperationFrame(bytes, width, height);
  }

  Future<void> executeStep(OperationStep step, ToolCancellation token) async {
    token.check();
    if (step.args.isEmpty) {
      final done = Completer<void>();
      final timer = Timer(Duration(milliseconds: step.waitMs), () {
        if (!done.isCompleted) done.complete();
      });
      void cancel() {
        if (!done.isCompleted) done.completeError(ToolCancelled());
      }

      token.add(cancel);
      try {
        await done.future;
      } finally {
        timer.cancel();
        token.remove(cancel);
      }
    } else {
      await session.run(
        ['adb', 'shell', 'input', ...step.args],
        cancellation: token,
        timeout: const Duration(seconds: 15),
      );
    }
    token.check();
  }

  Future<void> playProgram(
    OperationProgram program,
    ToolCancellation token, {
    void Function(OperationFrame)? onFrame,
    void Function(int, int)? onStep,
  }) async {
    for (var i = 0; i < program.steps.length; i++) {
      token.check();
      final step = program.steps[i];
      if (step.args.isNotEmpty && {'tap', 'swipe'}.contains(step.args.first)) {
        final frame = await capture(token);
        onFrame?.call(frame);
        if (frame.width != program.width || frame.height != program.height) {
          throw StateError(
            '设备画面为 ${frame.width}×${frame.height}，操作要求 ${program.width}×${program.height}；请确认屏幕方向和尺寸',
          );
        }
      }
      onStep?.call(i + 1, program.steps.length);
      await executeStep(step, token);
    }
  }

  Future<void> run(
    OperationWorkflow workflow,
    ToolCancellation token, {
    required void Function(String, OperationNodeStatus, String) onNode,
  }) async {
    workflow.validate();
    await session.run(['adb', 'get-state'], cancellation: token);
    void skip(List<OperationNode> nodes) {
      for (final node in nodes) {
        onNode(node.id, OperationNodeStatus.skipped, '${node.label} · 已跳过');
        skip(node.children);
        skip(node.otherwise);
      }
    }

    Future<void> visit(List<OperationNode> nodes) async {
      for (final node in nodes) {
        token.check();
        if (!node.enabled) {
          onNode(node.id, OperationNodeStatus.skipped, '${node.label} · 已停用');
          skip(node.children);
          skip(node.otherwise);
          continue;
        }
        onNode(node.id, OperationNodeStatus.running, '正在执行：${node.label}');
        try {
          switch (node.type) {
            case OperationNodeType.adbCommand:
              await _customAdb(node, token);
            case OperationNodeType.openApp:
              final catalog = AppCatalogService(session);
              try {
                final user = await AppStateService(session).currentUser(token);
                await catalog.launch(node.packageName, user, token);
              } finally {
                catalog.close();
              }
              if (node.durationMs > 0)
                await executeStep(OperationStep.wait(node.durationMs), token);
            case OperationNodeType.stopApp:
              final user = await AppStateService(session).currentUser(token);
              await session.run([
                'adb',
                'shell',
                'am',
                'force-stop',
                '--user',
                user,
                node.packageName,
              ], cancellation: token);
              if (node.durationMs > 0)
                await executeStep(OperationStep.wait(node.durationMs), token);
            case OperationNodeType.loop:
              for (var i = 0; i < node.repeat; i++) {
                token.check();
                onNode(
                  node.id,
                  OperationNodeStatus.running,
                  '${node.label} · 第 ${i + 1}/${node.repeat} 次',
                );
                await visit(node.children);
              }
            case OperationNodeType.condition:
              final result = await session.run([
                'adb',
                'shell',
                'dumpsys',
                'activity',
                'activities',
              ], cancellation: token);
              final output = result.stdout.toString();
              // 优先使用 topResumedActivity，多窗口时避免从历史 Activity 误判。
              final lines = output.split('\n');
              final top = lines.where(
                (line) => line.contains('topResumedActivity'),
              );
              final resumed = top.isNotEmpty
                  ? top
                  : lines.where((line) => line.contains('mResumedActivity'));
              final packages = resumed
                  .map(
                    (line) => RegExp(
                      r'\s([A-Za-z_][A-Za-z0-9_.]*)/',
                    ).firstMatch(line)?.group(1),
                  )
                  .whereType<String>()
                  .toSet();
              if (packages.isEmpty) throw StateError('无法识别前台应用，已停止工作流');
              final matches = packages.contains(node.packageName);
              skip(matches ? node.otherwise : node.children);
              onNode(
                node.id,
                OperationNodeStatus.running,
                '${node.label} · ${matches ? '满足' : '不满足'}',
              );
              await visit(matches ? node.children : node.otherwise);
            default:
              final program = OperationProgram.parse(
                node.type == OperationNodeType.recording
                    ? node.recordingSource
                    : 'screen ${workflow.width} ${workflow.height}\n${node.primitiveSource()}',
              );
              await playProgram(
                program,
                token,
                onStep: (i, total) {
                  if (node.type == OperationNodeType.recording) {
                    onNode(
                      node.id,
                      OperationNodeStatus.running,
                      '${node.label} · 步骤 $i/$total',
                    );
                  }
                },
              );
          }
          onNode(node.id, OperationNodeStatus.completed, '${node.label} · 已完成');
        } on ToolCancelled {
          onNode(node.id, OperationNodeStatus.cancelled, '${node.label} · 已停止');
          rethrow;
        } catch (_) {
          onNode(node.id, OperationNodeStatus.failed, '${node.label} · 执行失败');
          rethrow;
        }
      }
    }

    await visit(workflow.nodes);
  }
}
