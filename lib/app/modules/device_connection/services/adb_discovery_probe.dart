import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../../tools/services/tool_cancellation.dart';

/// 仅识别 ADB 服务；不发送签名、公钥或设备命令，不改变授权和配对状态。
/// 协议依据：https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/protocol.md
class AdbDiscoveryProbe {
  static const _cnxn = 0x4e584e43;
  static const _auth = 0x48545541;
  static const _stls = 0x534c5453;
  static const _version = 0x01000000;
  static const _versionSkipChecksum = 0x01000001;
  static const _maxPayload = 4096;
  final Duration timeout;
  const AdbDiscoveryProbe({this.timeout = const Duration(milliseconds: 1200)});

  static Uint8List _hello() {
    final payload = utf8.encode('host::\x00');
    final header = ByteData(24)
      ..setUint32(0, _cnxn, Endian.little)
      ..setUint32(4, _version, Endian.little)
      ..setUint32(8, _maxPayload, Endian.little)
      ..setUint32(12, payload.length, Endian.little)
      ..setUint32(
        16,
        payload.fold<int>(0, (sum, byte) => sum + byte),
        Endian.little,
      )
      ..setUint32(20, _cnxn ^ 0xffffffff, Endian.little);
    return Uint8List.fromList([...header.buffer.asUint8List(), ...payload]);
  }

  // null 表示报文尚未接收完整；只接受设备的首个握手响应。
  static bool? _response(Uint8List bytes) {
    if (bytes.length < 24) return null;
    final header = ByteData.sublistView(bytes, 0, 24);
    final command = header.getUint32(0, Endian.little);
    final arg0 = header.getUint32(4, Endian.little);
    final arg1 = header.getUint32(8, Endian.little);
    final length = header.getUint32(12, Endian.little);
    final checksum = header.getUint32(16, Endian.little);
    final magic = header.getUint32(20, Endian.little);
    if (magic != (command ^ 0xffffffff) || length > _maxPayload) return false;
    if (command == _auth) {
      if (arg0 != 1 || arg1 != 0 || length != 20) return false;
    } else if (command == _stls) {
      if (arg0 != _version || arg1 != 0 || length != 0) return false;
    } else if (command == _cnxn) {
      if (arg0 < _version ||
          arg0 > _versionSkipChecksum ||
          arg1 < _maxPayload ||
          length == 0) {
        return false;
      }
    } else {
      return false;
    }
    if (bytes.length < 24 + length) return null;
    final payload = Uint8List.sublistView(bytes, 24, 24 + length);
    final sum = payload.fold<int>(0, (sum, byte) => sum + byte);
    // 旧协议始终校验；新 CNXN 允许协商后的零校验和。
    if (checksum != sum &&
        !(command == _cnxn && arg0 == _versionSkipChecksum && checksum == 0)) {
      return false;
    }
    if (command != _cnxn) return true;
    try {
      return RegExp(
        r'^(device|recovery|sideload|bootloader|rescue):[^:]*:',
      ).hasMatch(utf8.decode(payload));
    } on FormatException {
      return false;
    }
  }

  Future<bool> probe(
    String host,
    int port,
    ToolCancellation cancellation,
  ) async {
    if (cancellation.isCancelled) return false;
    if (timeout <= Duration.zero) throw ArgumentError('探测超时必须大于 0');
    ConnectionTask<Socket>? pending;
    Socket? socket;
    StreamSubscription<Uint8List>? subscription;
    final result = Completer<bool>();
    final received = BytesBuilder(copy: false);
    var stopped = false;
    void stop() {
      stopped = true;
      pending?.cancel();
      socket?.destroy();
    }

    void finish(bool found) {
      if (!result.isCompleted) result.complete(found);
      stop();
    }

    void cancel() => finish(false);
    cancellation.add(cancel);
    final timer = Timer(timeout, cancel);
    Future<void> exchange() async {
      try {
        if (stopped) return;
        pending = await Socket.startConnect(host, port);
        if (stopped) pending!.cancel();
        socket = await pending!.socket;
        if (stopped) {
          socket!.destroy();
          return;
        }
        subscription = socket!.listen(
          (chunk) {
            if (stopped) return;
            if (received.length + chunk.length > 24 + _maxPayload) {
              finish(false);
              return;
            }
            received.add(chunk);
            final found = _response(received.toBytes());
            if (found != null) finish(found);
          },
          onError: (Object _, StackTrace __) => finish(false),
          onDone: () => finish(false),
        );
        socket!.add(_hello());
        await socket!.flush();
      } catch (_) {
        finish(false);
      }
    }

    unawaited(exchange());
    try {
      return await result.future;
    } finally {
      timer.cancel();
      cancellation.remove(cancel);
      stop();
      await subscription?.cancel();
    }
  }
}
