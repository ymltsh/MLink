import 'package:equatable/equatable.dart';
import 'package:flutter/services.dart';
import 'network_scanner.dart';

class LocalNetwork extends Equatable {
  final int index;
  final String name;
  final String description;
  final String address;
  final int prefixLength;
  final int type;
  final bool up;
  final bool hardware;
  final bool hasGateway;
  final int metric;
  const LocalNetwork({
    required this.index,
    required this.name,
    required this.address,
    required this.prefixLength,
    required this.type,
    required this.up,
    required this.hardware,
    this.description = '',
    this.hasGateway = false,
    this.metric = 0,
  });

  factory LocalNetwork.fromMap(Map<Object?, Object?> map) => LocalNetwork(
    index: map['index'] as int,
    name: map['name'] as String,
    description: map['description'] as String? ?? '',
    address: map['address'] as String,
    prefixLength: map['prefixLength'] as int,
    type: map['type'] as int,
    up: map['up'] == true,
    hardware: map['hardware'] == true,
    hasGateway: map['hasGateway'] == true,
    metric: map['metric'] as int? ?? 0,
  );

  String get id => '$index:$address/$prefixLength';
  int get _number => Ipv4Range.parse(address).first;
  int get _mask => 0xffffffff ^ ((1 << (32 - prefixLength)) - 1);
  int get _network => _number & _mask;
  int get _broadcast => _network | (0xffffffff ^ _mask);
  static String _ip(int number) =>
      [24, 16, 8, 0].map((shift) => (number >> shift) & 255).join('.');
  String get cidr => '${_ip(_network)}/$prefixLength';
  int get _first => prefixLength >= 31 ? _network : _network + 1;
  int get _last => prefixLength >= 31 ? _broadcast : _broadcast - 1;
  String get range => '${_ip(_first)}-${_ip(_last)}';
  String? get rangeError => prefixLength == 32
      ? '该网卡没有可扫描的同网段主机，请手动指定范围。'
      : _last - _first >= 4096
      ? '网段 $cidr 超过 4096 个地址，请切换到手动范围并缩小扫描范围。'
      : null;

  static final _virtualName = RegExp(
    r'clash|mihomo|wintun|wireguard|openvpn|tailscale|zerotier|sing[- _]?box|vmware|virtualbox|virtual|hyper[- _]?v|vethernet|loopback|npcap|docker|wsl|虚拟|隧道|回环|(^|[^a-z0-9])(tun|tap|utun|vpn)\d*([^a-z0-9]|$)',
    caseSensitive: false,
  );
  bool get eligible {
    if (!up ||
        !hardware ||
        ![6, 71].contains(type) ||
        prefixLength < 1 ||
        prefixLength > 32 ||
        _virtualName.hasMatch('$name $description')) {
      return false;
    }
    try {
      final ip = _number;
      final first = ip >> 24;
      return first != 0 &&
          first != 127 &&
          first < 224 &&
          (ip >> 16) != 0xa9fe && // 无 DHCP 地址的 APIPA 接口。
          (ip >> 17) !=
              (0xc6120000 >> 17); // Clash 等常用的 198.18.0.0/15 Fake-IP 网段。
    } on FormatException {
      return false;
    }
  }

  @override
  List<Object?> get props => [
    index,
    name,
    description,
    address,
    prefixLength,
    type,
    up,
    hardware,
    hasGateway,
    metric,
  ];
}

class LocalNetworkService {
  static const channel = MethodChannel('mlink/network_interfaces');
  const LocalNetworkService();

  static List<LocalNetwork> usable(Iterable<LocalNetwork> entries) {
    final unique = <String, LocalNetwork>{};
    for (final entry in entries) {
      if (entry.eligible) unique[entry.id] = entry;
    }
    final networks = unique.values.toList()
      ..sort((a, b) {
        if (a.hasGateway != b.hasGateway) return a.hasGateway ? -1 : 1;
        final metric = a.metric.compareTo(b.metric);
        if (metric != 0) return metric;
        final index = a.index.compareTo(b.index);
        return index != 0 ? index : a.address.compareTo(b.address);
      });
    return List.unmodifiable(networks);
  }

  Future<List<LocalNetwork>> read() async {
    try {
      final records = await channel.invokeListMethod<Object?>('list');
      if (records == null) throw StateError('网卡读取未返回数据');
      return usable(
        records.map(
          (record) =>
              LocalNetwork.fromMap(Map<Object?, Object?>.from(record as Map)),
        ),
      );
    } on MissingPluginException {
      throw UnsupportedError('当前程序无法读取网卡，请使用最新 Android / Windows 构建，或手动指定范围。');
    }
  }
}
