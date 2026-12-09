import 'dart:async';
import 'dart:io';

import '../../../../utils/app_output.dart';

class OperationErrorInfo {
  final String summary;
  final String? guidance;
  const OperationErrorInfo(this.summary, {this.guidance});

  factory OperationErrorInfo.describe(
    Object error, {
    required String fallback,
  }) {
    final detail =
        (error is ProcessException ? error.message : error.toString())
            .toLowerCase();
    if (detail.contains('inject_events') ||
        detail.contains('injecting input events requires')) {
      return const OperationErrorInfo(
        '手机未允许模拟点击和按键，操作已停止。',
        guidance:
            '请在手机“设置 → 开发者选项”中开启“USB 调试（安全设置）”，重启手机并重新连接后再试。'
            '这是普通“USB 调试”之外的额外开关，部分小米设备需要开启。',
      );
    }
    if (error is TimeoutException) {
      return OperationErrorInfo('$fallback：设备响应超时，请检查连接后重试。');
    }
    if (error is ProcessException) {
      if (detail.contains('unauthorized')) {
        return OperationErrorInfo(
          '$fallback：设备尚未授权。',
          guidance: '请解锁手机，确认“允许 USB 调试”提示后重新连接。',
        );
      }
      if (detail.contains('device offline') ||
          detail.contains('device not found') ||
          detail.contains('no devices')) {
        return OperationErrorInfo('$fallback：设备已离线或断开，请重新连接。');
      }
      return OperationErrorInfo('$fallback：设备命令执行失败，请查看日志。');
    }
    final message = switch (error) {
      FormatException e => e.message,
      StateError e => e.message,
      _ => '',
    };
    final short = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    return OperationErrorInfo(
      short.isEmpty
          ? '$fallback，请查看日志。'
          : '$fallback：${short.length > 180 ? '${short.substring(0, 180)}…' : short}',
    );
  }
}

OperationErrorInfo reportOperationError(
  Object error,
  StackTrace stackTrace, {
  required String fallback,
  required String task,
  String? serial,
}) {
  final info = OperationErrorInfo.describe(error, fallback: fallback);
  reportAppError(
    error,
    summary: info.summary,
    task: task,
    stackTrace: stackTrace,
    redact: [if (serial != null) serial],
  );
  return info;
}
