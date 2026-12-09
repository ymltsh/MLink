import 'dart:convert';

import 'operation_program.dart';
import 'operation_key_presets.dart';
import 'operation_adb_command.dart';

enum OperationNodeType {
  tap,
  swipe,
  key,
  text,
  wait,
  recording,
  loop,
  condition,
  openApp,
  stopApp,
  adbCommand,
}

extension OperationNodeTypeLabel on OperationNodeType {
  String get label => switch (this) {
    OperationNodeType.tap => '点击',
    OperationNodeType.swipe => '滑动 / 长按',
    OperationNodeType.key => '设备按键',
    OperationNodeType.openApp => '打开应用',
    OperationNodeType.stopApp => '结束应用',
    OperationNodeType.adbCommand => '自定义 ADB 命令',
    OperationNodeType.text => '输入文本',
    OperationNodeType.wait => '等待',
    OperationNodeType.recording => '录制片段',
    OperationNodeType.loop => '循环',
    OperationNodeType.condition => '当前应用判断',
  };

  String get description => switch (this) {
    OperationNodeType.tap => '点击指定的屏幕坐标',
    OperationNodeType.swipe => '设置起点、终点和持续时间；同点表示长按',
    OperationNodeType.key => '电源、锁屏、唤醒、音量和导航按键',
    OperationNodeType.openApp => '按包名打开应用，或从设备应用列表中选择',
    OperationNodeType.stopApp => '按包名强行停止应用，或从设备应用列表中选择',
    OperationNodeType.adbCommand => '向固定目标设备发送自定义 ADB 命令',
    OperationNodeType.text => '输入英文、数字和常用 ASCII 字符',
    OperationNodeType.wait => '等待指定时长后继续',
    OperationNodeType.recording => '录制一组设备操作，作为一个节点重放',
    OperationNodeType.loop => '重复执行内部节点',
    OperationNodeType.condition => '按前台应用包名选择满足 / 不满足分支',
  };
}

int _nodeSequence = 0;
String newOperationNodeId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_nodeSequence++}';

/// 工作流是有序、可嵌套的节点树，循环和条件拥有自己的节点序列。
class OperationNode {
  final String id;
  final OperationNodeType type;
  final String title;
  final bool enabled;
  final int x, y, endX, endY, durationMs, keyCode, repeat;
  final String text, packageName, recordingSource;
  final String adbCommand;
  final int timeoutSeconds;
  final List<OperationNode> children, otherwise;

  const OperationNode({
    required this.id,
    required this.type,
    this.title = '',
    this.enabled = true,
    this.x = 0,
    this.y = 0,
    this.endX = 0,
    this.endY = 0,
    this.durationMs = 500,
    this.keyCode = 4,
    this.repeat = 2,
    this.text = '',
    this.packageName = 'com.android.settings',
    this.recordingSource = '',
    this.adbCommand = '',
    this.timeoutSeconds = 30,
    this.children = const [],
    this.otherwise = const [],
  });

  String get label => title.trim().isEmpty ? type.label : title;
  bool get isGroup =>
      type == OperationNodeType.loop || type == OperationNodeType.condition;

  OperationNode copyWith({
    String? id,
    String? title,
    bool? enabled,
    int? x,
    int? y,
    int? endX,
    int? endY,
    int? durationMs,
    int? keyCode,
    int? repeat,
    String? text,
    String? packageName,
    String? recordingSource,
    String? adbCommand,
    int? timeoutSeconds,
    List<OperationNode>? children,
    List<OperationNode>? otherwise,
  }) => OperationNode(
    id: id ?? this.id,
    type: type,
    title: title ?? this.title,
    enabled: enabled ?? this.enabled,
    x: x ?? this.x,
    y: y ?? this.y,
    endX: endX ?? this.endX,
    endY: endY ?? this.endY,
    durationMs: durationMs ?? this.durationMs,
    keyCode: keyCode ?? this.keyCode,
    repeat: repeat ?? this.repeat,
    text: text ?? this.text,
    packageName: packageName ?? this.packageName,
    recordingSource: recordingSource ?? this.recordingSource,
    adbCommand: adbCommand ?? this.adbCommand,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    children: List.unmodifiable(children ?? this.children),
    otherwise: List.unmodifiable(otherwise ?? this.otherwise),
  );

  OperationNode duplicate() => copyWith(
    id: newOperationNodeId(),
    children: children.map((node) => node.duplicate()).toList(),
    otherwise: otherwise.map((node) => node.duplicate()).toList(),
  );

  String get summary => switch (type) {
    OperationNodeType.tap => '($x, $y)',
    OperationNodeType.swipe => '($x, $y) → ($endX, $endY) · $durationMs ms',
    OperationNodeType.key => operationKeyLabel(keyCode),
    OperationNodeType.openApp =>
      packageName.isEmpty
          ? '请选择应用或填写包名'
          : '$packageName · 打开后等待 $durationMs ms',
    OperationNodeType.stopApp =>
      packageName.isEmpty ? '请选择要结束的应用' : '$packageName · 结束后等待 $durationMs ms',
    OperationNodeType.text => text.isEmpty ? '尚未设置文本' : text,
    OperationNodeType.adbCommand =>
      adbCommand.trim().isEmpty
          ? '请填写设备命令'
          : '${adbCommand.replaceAll(RegExp(r'\s+'), ' ').trim()} · 超时 $timeoutSeconds 秒',
    OperationNodeType.wait => '$durationMs ms',
    OperationNodeType.recording =>
      recordingSource.isEmpty
          ? '选择节点后录制操作'
          : '${OperationProgram.parse(recordingSource).steps.length} 个操作 / 等待步骤',
    OperationNodeType.loop => '重复 $repeat 次',
    OperationNodeType.condition => '前台应用 = $packageName',
  };

  String primitiveSource() => switch (type) {
    OperationNodeType.tap => 'tap $x $y',
    OperationNodeType.swipe => 'swipe $x $y $endX $endY $durationMs',
    OperationNodeType.key => 'key $keyCode',
    OperationNodeType.text => 'text $text',
    OperationNodeType.wait => 'wait $durationMs',
    _ => throw StateError('该节点不是单步操作'),
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'title': title,
    'enabled': enabled,
    'x': x,
    'y': y,
    'endX': endX,
    'endY': endY,
    'durationMs': durationMs,
    'keyCode': keyCode,
    'repeat': repeat,
    'text': text,
    'packageName': packageName,
    'recordingSource': recordingSource,
    if (type == OperationNodeType.adbCommand) ...{
      'adbCommand': adbCommand,
      'timeoutSeconds': timeoutSeconds,
    },
    'children': children.map((node) => node.toJson()).toList(),
    'otherwise': otherwise.map((node) => node.toJson()).toList(),
  };
}

class OperationWorkflow {
  final String name;
  final int width, height;
  final List<OperationNode> nodes;
  const OperationWorkflow({
    this.name = '未命名工作流',
    this.width = 1080,
    this.height = 2400,
    this.nodes = const [],
  });

  OperationWorkflow copyWith({
    String? name,
    int? width,
    int? height,
    List<OperationNode>? nodes,
  }) => OperationWorkflow(
    name: name ?? this.name,
    width: width ?? this.width,
    height: height ?? this.height,
    nodes: List.unmodifiable(nodes ?? this.nodes),
  );

  OperationNode? find(String? id) {
    OperationNode? search(List<OperationNode> list) {
      for (final node in list) {
        if (node.id == id) return node;
        final nested = search(node.children) ?? search(node.otherwise);
        if (nested != null) return nested;
      }
      return null;
    }

    return search(nodes);
  }

  int get nodeCount {
    int count(List<OperationNode> list) => list.fold(
      0,
      (total, node) => total + 1 + count(node.children) + count(node.otherwise),
    );
    return count(nodes);
  }

  String encode() => const JsonEncoder.withIndent('  ').convert({
    'format': 'mlink-workflow',
    'version': 1,
    'name': name,
    'width': width,
    'height': height,
    'nodes': nodes.map((node) => node.toJson()).toList(),
  });

  factory OperationWorkflow.decode(String source) {
    if (source.length > 2000000) throw const FormatException('工作流文件过大');
    if (!source.trimLeft().startsWith('{')) {
      final program = OperationProgram.parse(source);
      return OperationWorkflow(
        name: '导入的操作脚本',
        width: program.width,
        height: program.height,
        nodes: [
          OperationNode(
            id: newOperationNodeId(),
            type: OperationNodeType.recording,
            title: '导入的操作片段',
            recordingSource: source,
          ),
        ],
      );
    }
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic> ||
        value['format'] != 'mlink-workflow' ||
        value['version'] != 1) {
      throw const FormatException('不支持的工作流格式或版本');
    }
    int integer(Map<String, dynamic> map, String key, int fallback) {
      final v = map[key] ?? fallback;
      if (v is! int) throw FormatException('$key 必须是整数');
      return v;
    }

    String string(Map<String, dynamic> map, String key, String fallback) {
      final v = map[key] ?? fallback;
      if (v is! String || v.length > 1000000) throw FormatException('$key 无效');
      return v;
    }

    var count = 0;
    final ids = <String>{};
    List<OperationNode> parseList(dynamic raw, int depth) {
      if (raw is! List) throw const FormatException('节点列表无效');
      if (raw.isEmpty) return const [];
      if (depth > 6) throw const FormatException('节点列表无效或嵌套超过6层');
      return List.unmodifiable(
        raw.map((item) {
          if (++count > 500 || item is! Map<String, dynamic>)
            throw const FormatException('最多支持500个节点');
          final types = OperationNodeType.values.where(
            (type) => type.name == item['type'],
          );
          if (types.isEmpty) throw const FormatException('未知的节点类型');
          final id = string(item, 'id', newOperationNodeId());
          if (id.isEmpty || id.length > 100 || !ids.add(id))
            throw const FormatException('节点编号无效或重复');
          if (item['enabled'] != null && item['enabled'] is! bool)
            throw const FormatException('节点开关无效');
          final children = parseList(item['children'] ?? [], depth + 1);
          final otherwise = parseList(item['otherwise'] ?? [], depth + 1);
          final type = types.single;
          if ((!{
                    OperationNodeType.loop,
                    OperationNodeType.condition,
                  }.contains(type) &&
                  children.isNotEmpty) ||
              (type != OperationNodeType.condition && otherwise.isNotEmpty)) {
            throw const FormatException('该节点不支持子节点');
          }
          final recording = string(item, 'recordingSource', '');
          if (recording.isNotEmpty) OperationProgram.parse(recording);
          return OperationNode(
            id: id,
            type: type,
            title: string(item, 'title', ''),
            enabled: item['enabled'] as bool? ?? true,
            x: integer(item, 'x', 0),
            y: integer(item, 'y', 0),
            endX: integer(item, 'endX', 0),
            endY: integer(item, 'endY', 0),
            durationMs: integer(item, 'durationMs', 500),
            keyCode: integer(item, 'keyCode', 4),
            repeat: integer(item, 'repeat', 2),
            text: string(item, 'text', ''),
            packageName: string(item, 'packageName', 'com.android.settings'),
            recordingSource: recording,
            adbCommand: string(item, 'adbCommand', ''),
            timeoutSeconds: integer(item, 'timeoutSeconds', 30),
            children: children,
            otherwise: otherwise,
          );
        }),
      );
    }

    final width = integer(value, 'width', 1080),
        height = integer(value, 'height', 2400);
    if (width < 1 || width > 16384 || height < 1 || height > 16384)
      throw const FormatException('屏幕尺寸无效');
    return OperationWorkflow(
      name: string(value, 'name', '未命名工作流'),
      width: width,
      height: height,
      nodes: parseList(value['nodes'], 0),
    );
  }

  /// 对展开后的最大执行路径计数，条件分支取较大值，防止嵌套循环绕过限制。
  void validate() {
    if (nodeCount > 500 ||
        width < 1 ||
        width > 16384 ||
        height < 1 ||
        height > 16384) {
      throw const FormatException('最多500个节点，屏幕宽高必须在1至16384之间');
    }
    (int, int) cost(List<OperationNode> list, int depth) {
      if (list.isEmpty) return (0, 0);
      if (depth > 6) throw const FormatException('最多嵌套6层');
      int steps = 0, time = 0;
      for (final node in list.where((node) => node.enabled)) {
        try {
          if (node.type == OperationNodeType.loop) {
            if (node.repeat < 1 ||
                node.repeat > 100 ||
                !node.children.any((n) => n.enabled))
              throw const FormatException('循环次数应为1至100，且至少有一个启用的子节点');
            final (s, t) = cost(node.children, depth + 1);
            steps += 1 + node.repeat * s;
            time += node.repeat * t;
          } else if ({
            OperationNodeType.openApp,
            OperationNodeType.stopApp,
          }.contains(node.type)) {
            if (!isOperationAppPackage(node.packageName))
              throw const FormatException('请填写有效的应用包名');
            if (node.durationMs < 0 || node.durationMs > 600000)
              throw const FormatException('操作后等待时间应为0至600000毫秒');
            steps += node.durationMs > 0 ? 2 : 1;
            time += node.durationMs;
          } else if (node.type == OperationNodeType.adbCommand) {
            OperationAdbCommand.parse(node.adbCommand);
            if (node.timeoutSeconds < 1 || node.timeoutSeconds > 600)
              throw const FormatException('命令超时应为1至600秒');
            steps++;
          } else if (node.type == OperationNodeType.condition) {
            if (!RegExp(
              r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$',
            ).hasMatch(node.packageName))
              throw const FormatException('请填写有效的应用包名');
            final (a, ta) = cost(node.children, depth + 1);
            final (b, tb) = cost(node.otherwise, depth + 1);
            steps += 1 + (a > b ? a : b);
            time += ta > tb ? ta : tb;
          } else {
            if (node.type == OperationNodeType.recording &&
                node.recordingSource.isEmpty)
              throw const FormatException('请先录制操作片段');
            final program = OperationProgram.parse(
              node.type == OperationNodeType.recording
                  ? node.recordingSource
                  : 'screen $width $height\n${node.primitiveSource()}',
            );
            steps += program.steps.length;
            for (final step in program.steps) {
              time +=
                  step.waitMs +
                  (step.args.isNotEmpty && step.args.first == 'swipe'
                      ? int.parse(step.args.last)
                      : 0);
            }
          }
        } on FormatException catch (e) {
          throw FormatException('${node.label}：${e.message}');
        }
        if (steps > 10000 || time > OperationProgram.maxTimeMs)
          throw const FormatException('展开后最多10000步，等待和滑动总时长不超过30分钟');
      }
      return (steps, time);
    }

    if (!nodes.any((node) => node.enabled))
      throw const FormatException('请先添加并启用节点');
    cost(nodes, 0);
  }
}
