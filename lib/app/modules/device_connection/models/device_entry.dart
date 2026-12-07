import 'package:equatable/equatable.dart';

enum DeviceStatus { ready, unauthorized, offline, unavailable }

class DeviceEntry extends Equatable {
  final String serial;
  final DeviceStatus status;
  final String? model;
  const DeviceEntry(this.serial, this.status, {this.model});

  String get label =>
      model == null || model!.isEmpty ? serial : model!.replaceAll('_', ' ');
  String get statusLabel => switch (status) {
    DeviceStatus.ready => '已就绪',
    DeviceStatus.unauthorized => '待授权',
    DeviceStatus.offline => '离线',
    DeviceStatus.unavailable => '不可用',
  };
  String get guidance => switch (status) {
    DeviceStatus.ready => '选择设备后可投屏或管理文件与应用。',
    DeviceStatus.unauthorized => '解锁手机，允许此电脑进行 USB 调试，然后刷新设备。',
    DeviceStatus.offline => '检查数据线或无线连接，重新连接后刷新设备。',
    DeviceStatus.unavailable => '设备暂不可用，请检查连接与调试状态后刷新。',
  };

  static List<DeviceEntry> parse(String output) {
    final entries = <String, DeviceEntry>{};
    for (final line in output.split('\n')) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2 ||
          parts.first == 'List' ||
          parts.first.startsWith('*')) {
        continue;
      }
      final status = switch (parts[1]) {
        'device' => DeviceStatus.ready,
        'unauthorized' => DeviceStatus.unauthorized,
        'offline' => DeviceStatus.offline,
        'recovery' ||
        'sideload' ||
        'bootloader' ||
        'no' => DeviceStatus.unavailable,
        _ => null,
      };
      if (status == null) continue;
      final models = parts.where((part) => part.startsWith('model:'));
      entries[parts.first] = DeviceEntry(
        parts.first,
        status,
        model: models.isEmpty ? null : models.first.substring(6),
      );
    }
    return List.unmodifiable(entries.values);
  }

  @override
  List<Object?> get props => [serial, status, model];
}
