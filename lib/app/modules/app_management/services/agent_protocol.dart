import 'dart:convert';

class AgentException implements Exception {
  final String code, message;
  final bool retryable;
  const AgentException(this.code, this.message, {this.retryable = false});
  @override
  String toString() => 'Agent $code：$message';
}

/// 按行解码前就限制单帧大小，防止断流/损坏输出无限占用内存。
class AgentProtocol {
  static const version = 1;
  final String id, digest, agentVersion;
  final void Function(String, Map<String, dynamic>) onFrame;
  final _line = <int>[];
  int _sequence = 0, _count = 0;
  bool _hello = false, _done = false;
  AgentProtocol(this.id, this.digest, this.agentVersion, this.onFrame);

  void add(List<int> bytes) {
    for (final byte in bytes) {
      if (byte == 10) {
        if (_line.isEmpty) throw const FormatException('Agent 空帧');
        final text = utf8.decode(_line);
        _line.clear();
        _frame(jsonDecode(text) as Map<String, dynamic>);
      } else {
        if (_line.length >= 1024 * 1024) {
          throw const FormatException('Agent 帧超过 1 MiB');
        }
        _line.add(byte);
      }
    }
  }

  void _frame(Map<String, dynamic> frame) {
    if (_done ||
        frame['protocol'] != version ||
        frame['id'] != id ||
        frame['seq'] != _sequence++) {
      throw const FormatException('Agent 协议版本、请求或帧序号不匹配');
    }
    final data = frame['data'] as Map<String, dynamic>;
    final type = frame['type'] as String;
    if (type == 'error') {
      throw AgentException(
        data['code'] as String,
        data['message'] as String,
        retryable: data['retryable'] == true,
      );
    }
    if (!_hello) {
      if (type != 'hello' ||
          data['version'] != agentVersion ||
          data['sha256'] != digest ||
          data['uid'] != 2000) {
        throw const AgentException('HANDSHAKE', 'Agent 身份、版本或完整性校验失败');
      }
      _hello = true;
    } else if (type == 'apps') {
      final items = data['items'] as List;
      if (items.isEmpty || items.length > 32) {
        throw const FormatException('Agent 列表批次无效');
      }
      _count += items.length;
    } else if (type == 'icon') {
      _count++;
    } else if (type == 'done') {
      if (data['count'] != _count) throw const FormatException('Agent 返回数量不匹配');
      _done = true;
    } else {
      throw const FormatException('Agent 未知帧');
    }
    onFrame(type, data);
  }

  void finish() {
    if (!_hello || !_done || _line.isNotEmpty) {
      throw const FormatException('Agent 响应未完成，请检查设备连接');
    }
  }
}
